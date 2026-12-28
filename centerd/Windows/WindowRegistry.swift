import AppKit
import CoreGraphics
import Foundation
import os

/// Protocol exposing live MRU-ordered windows for `SwitcherController` (enables unit testing).
@MainActor
public protocol WindowRegistryProtocol: AnyObject {
    /// Returns MRU-ordered windows for a seeded app, or `nil` if the app needs an off-main scan.
    func cachedWindows(forPid pid: pid_t, includeMinimized: Bool) -> [AppWindow]?
    /// Performs an asynchronous off-main discovery scan when an app is not yet seeded.
    func discoverWindowsAsync(pid: pid_t, includeMinimized: Bool, completion: @escaping ([AppWindow]) -> Void)
    /// The most recently focused window ID for `pid`, if known.
    func focusedWindowId(forPid pid: pid_t) -> CGWindowID?
    /// Records that `wid` just received user focus (updates MRU recency immediately).
    func recordFocus(pid: pid_t, wid: CGWindowID)
    /// Optimistically removes a window closed from the switcher HUD.
    func optimisticallyRemoveWindow(pid: pid_t, wid: CGWindowID)
    /// Optimistically updates minimized state triggered from the switcher HUD.
    func optimisticallySetMinimized(pid: pid_t, wid: CGWindowID, minimized: Bool)
}

/// Always-on live window model and MRU recency tracker for configured applications.
///
/// Seeds windows off-main via SkyLight, keeps them fresh via per-app `AXObserver`s, harvests
/// current-Space AX elements whenever the active Space changes, and answers switcher queries in
/// O(N) on the hot path with zero IPC.
@MainActor
public final class WindowRegistry: WindowRegistryProtocol, AppWindowObserverDelegate {

    private struct WindowRecord {
        let id: CGWindowID
        let pid: pid_t
        var title: String
        var bounds: CGRect?
        var isMinimized: Bool
        var isFullscreen: Bool
        var axElement: AXUIElement?
        var focusSequence: UInt64
        var discoveryOrder: Int
    }

    private final class TrackedApp {
        let pid: pid_t
        let bundleId: String
        let observer: AppWindowObserver?
        var windows: [CGWindowID: WindowRecord] = [:]
        var focusedWindowId: CGWindowID?
        var seeded = false

        init(pid: pid_t, bundleId: String, observer: AppWindowObserver?) {
            self.pid = pid
            self.bundleId = bundleId
            self.observer = observer
        }
    }

    private var apps: [pid_t: TrackedApp] = [:]
    private var trackedBundleIds = Set<String>()
    private var focusCounter: UInt64 = 0
    private var isStarted = false

    private var reconcileTimers: [pid_t: DispatchWorkItem] = [:]
    private var reconcileInFlight = Set<pid_t>()
    private var pendingReconcileBudget: [pid_t: Double] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []

    private static let reconcileDebounceSeconds: TimeInterval = 0.15

    nonisolated private static let scanQueue = DispatchQueue(
        label: "com.fefedimoraes.centerd.window-registry",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init() {}

    // MARK: - Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor [weak self] in
                    guard let self, let app else { return }
                    self.handleAppLaunched(app)
                }
            },
            center.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor [weak self] in
                    guard let self, let app else { return }
                    self.untrack(pid: app.processIdentifier)
                }
            },
            center.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor [weak self] in
                    guard let self, let app else { return }
                    self.handleAppActivated(app)
                }
            },
            center.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.harvestTrackedPidsOnCurrentSpace()
                }
            },
        ]

        syncRunningApps()
        Log.registry.info("WindowRegistry started (\(self.trackedBundleIds.count) configured bundle id(s))")
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        for pid in Array(apps.keys) {
            untrack(pid: pid)
        }
        Log.registry.info("WindowRegistry stopped")
    }

    /// Updates which bundle identifiers are actively tracked and seeds newly-added running apps.
    public func setTrackedBundleIds(_ bundleIds: Set<String>) {
        trackedBundleIds = bundleIds
        for (pid, app) in apps where !bundleIds.contains(app.bundleId) {
            untrack(pid: pid)
        }
        if isStarted {
            syncRunningApps()
        }
    }

    // MARK: - WindowRegistryProtocol

    public func cachedWindows(forPid pid: pid_t, includeMinimized: Bool) -> [AppWindow]? {
        guard let app = apps[pid], app.seeded else { return nil }
        return sortedWindows(from: app, includeMinimized: includeMinimized)
    }

    public func discoverWindowsAsync(
        pid: pid_t,
        includeMinimized: Bool,
        completion: @escaping ([AppWindow]) -> Void
    ) {
        Self.scanQueue.async { [weak self] in
            let scan = WindowDiscovery.scan(pid: pid, resolveBudgetMs: WindowDiscovery.discoveryBruteForceBudgetMs)
            DispatchQueue.main.async {
                if let self, self.apps[pid] != nil {
                    self.applyScan(scan, forPid: pid)
                    if let updated = self.cachedWindows(forPid: pid, includeMinimized: includeMinimized) {
                        completion(updated)
                        return
                    }
                }
                let filtered = scan.windows.filter { includeMinimized || !$0.isMinimized }
                completion(filtered)
            }
        }
    }

    public func focusedWindowId(forPid pid: pid_t) -> CGWindowID? {
        return apps[pid]?.focusedWindowId
    }

    public func recordFocus(pid: pid_t, wid: CGWindowID) {
        guard let app = apps[pid] else { return }
        focusCounter += 1
        app.focusedWindowId = wid
        if var record = app.windows[wid] {
            record.focusSequence = focusCounter
            record.isMinimized = false
            app.windows[wid] = record
        }
    }

    public func optimisticallyRemoveWindow(pid: pid_t, wid: CGWindowID) {
        guard let app = apps[pid] else { return }
        app.windows.removeValue(forKey: wid)
        app.observer?.unobserveWindow(wid: wid)
        AXElementCache.shared.forgetWindow(wid: wid)
        if app.focusedWindowId == wid {
            app.focusedWindowId = sortedWindows(from: app, includeMinimized: false).first?.id
        }
    }

    public func optimisticallySetMinimized(pid: pid_t, wid: CGWindowID, minimized: Bool) {
        guard let app = apps[pid], var record = app.windows[wid] else { return }
        record.isMinimized = minimized
        app.windows[wid] = record
    }

    // MARK: - AppWindowObserverDelegate

    func observerNeedsReconcile(pid: pid_t) {
        scheduleReconcile(pid: pid, budgetMs: WindowDiscovery.discoveryBruteForceBudgetMs)
    }

    func observerFocusChanged(pid: pid_t, wid: CGWindowID) {
        recordFocus(pid: pid, wid: wid)
        if apps[pid]?.windows[wid] == nil {
            scheduleReconcile(pid: pid, budgetMs: WindowDiscovery.discoveryBruteForceBudgetMs)
        }
    }

    func observerWindowDestroyed(pid: pid_t, wid: CGWindowID) {
        optimisticallyRemoveWindow(pid: pid, wid: wid)
    }

    func observerTitleChanged(pid: pid_t, wid: CGWindowID, title: String?) {
        guard let app = apps[pid], var record = app.windows[wid], let title, !title.isEmpty else { return }
        record.title = title
        app.windows[wid] = record
        AXElementCache.shared.store(title: title, for: wid)
    }

    func observerMinimizedChanged(pid: pid_t, wid: CGWindowID, isMinimized: Bool) {
        optimisticallySetMinimized(pid: pid, wid: wid, minimized: isMinimized)
    }

    // MARK: - Private tracking & reconciliation

    private func syncRunningApps() {
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular && !running.isTerminated {
            guard let bid = running.bundleIdentifier, trackedBundleIds.contains(bid) else { continue }
            trackIfNeeded(running)
        }
    }

    private func handleAppLaunched(_ app: NSRunningApplication) {
        guard let bid = app.bundleIdentifier, trackedBundleIds.contains(bid) else { return }
        trackIfNeeded(app)
    }

    private func handleAppActivated(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard apps[pid] != nil else { return }
        // Read focused window off-main and bump MRU immediately.
        Self.scanQueue.async { [weak self] in
            let focused = WindowDiscovery.focusedWindowId(pid: pid)
            let elements = WindowDiscovery.currentSpaceElementsByWindowId(pid: pid)
            AXElementCache.shared.store(elements: elements)
            DispatchQueue.main.async {
                guard let self else { return }
                if let focused {
                    self.recordFocus(pid: pid, wid: focused)
                }
                self.scheduleReconcile(pid: pid, budgetMs: WindowDiscovery.discoveryBruteForceBudgetMs)
            }
        }
    }

    private func harvestTrackedPidsOnCurrentSpace() {
        let pids = Array(apps.keys)
        guard !pids.isEmpty else { return }
        Self.scanQueue.async {
            WindowDiscovery.harvestCurrentSpace(pids: pids)
        }
    }

    private func trackIfNeeded(_ running: NSRunningApplication) {
        let pid = running.processIdentifier
        guard apps[pid] == nil, let bid = running.bundleIdentifier else { return }

        let observer = AppWindowObserver(pid: pid, delegate: self)
        apps[pid] = TrackedApp(pid: pid, bundleId: bid, observer: observer)
        Log.registry.debug("Tracking \(bid, privacy: .private) pid=\(pid) observer=\(observer != nil)")

        // Trigger lazy Electron/Chromium AX tree build immediately off-main.
        Self.scanQueue.async {
            AXElementCache.shared.enableManualAccessibility(pid: pid)
        }

        // Initial seed with generous budget, plus a +0.6s follow-up after lazy AX trees settle.
        scheduleReconcile(pid: pid, budgetMs: WindowDiscovery.switchBruteForceBudgetMs)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.apps[pid] != nil else { return }
            self.scheduleReconcile(pid: pid, budgetMs: WindowDiscovery.switchBruteForceBudgetMs)
        }
    }

    private func untrack(pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        app.observer?.invalidate()
        reconcileTimers[pid]?.cancel()
        reconcileTimers[pid] = nil
        reconcileInFlight.remove(pid)
        pendingReconcileBudget[pid] = nil
        AXElementCache.shared.forgetProcess(pid: pid, windowIds: app.windows.keys)
        Log.registry.debug("Untracked \(app.bundleId, privacy: .private) pid=\(pid)")
    }

    private func scheduleReconcile(pid: pid_t, budgetMs: Double) {
        guard apps[pid] != nil else { return }
        reconcileTimers[pid]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.runReconcile(pid: pid, budgetMs: budgetMs)
        }
        reconcileTimers[pid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconcileDebounceSeconds, execute: work)
    }

    private func runReconcile(pid: pid_t, budgetMs: Double) {
        reconcileTimers[pid] = nil
        guard apps[pid] != nil else { return }

        if reconcileInFlight.contains(pid) {
            let existing = pendingReconcileBudget[pid] ?? 0
            pendingReconcileBudget[pid] = max(existing, budgetMs)
            return
        }

        reconcileInFlight.insert(pid)
        Self.scanQueue.async { [weak self] in
            let scan = WindowDiscovery.scan(pid: pid, resolveBudgetMs: budgetMs)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reconcileInFlight.remove(pid)
                self.applyScan(scan, forPid: pid)

                if let nextBudget = self.pendingReconcileBudget.removeValue(forKey: pid), self.apps[pid] != nil {
                    self.runReconcile(pid: pid, budgetMs: nextBudget)
                }
            }
        }
    }

    private func applyScan(_ scan: WindowDiscovery.ScanResult, forPid pid: pid_t) {
        guard let app = apps[pid] else { return }

        // If the window-server query failed and returned nothing, preserve our existing model.
        if !scan.confirmed && scan.windows.isEmpty {
            return
        }

        let previous = app.windows
        var next: [CGWindowID: WindowRecord] = [:]

        for (index, window) in scan.windows.enumerated() {
            let existing = previous[window.id]
            let title = window.title.isEmpty ? (existing?.title ?? "") : window.title
            let element = window.axElement ?? existing?.axElement
            let focusSeq = existing?.focusSequence ?? 0

            next[window.id] = WindowRecord(
                id: window.id,
                pid: pid,
                title: title,
                bounds: window.bounds ?? existing?.bounds,
                isMinimized: window.isMinimized,
                isFullscreen: window.isFullscreen,
                axElement: element,
                focusSequence: focusSeq,
                discoveryOrder: index
            )

            if let element {
                app.observer?.observeWindow(wid: window.id, element: element)
            }
        }

        // Clean up removed windows when the scan was authoritative.
        if scan.confirmed {
            for wid in previous.keys where next[wid] == nil {
                app.observer?.unobserveWindow(wid: wid)
                AXElementCache.shared.forgetWindow(wid: wid)
            }
            app.windows = next
            app.seeded = true
        } else {
            for (wid, record) in next {
                app.windows[wid] = record
            }
            app.seeded = true
        }

        if let focusedId = scan.focusedWindowId, var focused = app.windows[focusedId] {
            if app.focusedWindowId != focusedId || focused.focusSequence == 0 {
                focusCounter += 1
                focused.focusSequence = focusCounter
                app.windows[focusedId] = focused
            }
            app.focusedWindowId = focusedId
        }
    }

    private func sortedWindows(from app: TrackedApp, includeMinimized: Bool) -> [AppWindow] {
        let filtered = app.windows.values.filter { includeMinimized || !$0.isMinimized }
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.isMinimized != rhs.isMinimized {
                return !lhs.isMinimized
            }
            if lhs.focusSequence != rhs.focusSequence {
                return lhs.focusSequence > rhs.focusSequence
            }
            if lhs.discoveryOrder != rhs.discoveryOrder {
                return lhs.discoveryOrder < rhs.discoveryOrder
            }
            return lhs.id < rhs.id
        }
        return sorted.map { record in
            AppWindow(
                id: record.id,
                pid: record.pid,
                title: record.title,
                bounds: record.bounds,
                isMinimized: record.isMinimized,
                isFullscreen: record.isFullscreen,
                axElement: record.axElement
            )
        }
    }
}
