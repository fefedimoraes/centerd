import Cocoa
import os

/// An always-on, continuously-updated model of the windows of the CONFIGURED apps (those with a
/// shortcut). This is the AltTab-style fix for two lazy-resolution problems: showing "Untitled" on
/// the first switch, and glitchy cross-Space focus caused by a stale `AXUIElement` resolved at press
/// time. By seeding at launch and keeping the model fresh via per-app `AXObserver`s
/// (`AppWindowObserver`), the switcher reads a ready title and a live, raiseable element the instant
/// a shortcut fires — no scan, no brute-force on the hot path.
///
/// Scoped to configured apps only (per product decision); a not-yet-seeded app returns `nil` so the
/// controller falls back to the on-demand scan. All state is main-actor; the only slow work (element
/// acquisition) runs on `scanQueue` and is written back on main.
@MainActor
final class WindowRegistry {

    static let shared = WindowRegistry()

    /// A single tracked window, with everything the switcher needs pre-resolved.
    struct LiveWindow {
        let id: CGWindowID
        let pid: pid_t
        var title: String?
        var bounds: CGRect?
        var isMinimized: Bool
        var axElement: AXUIElement?
        /// Higher = more recently focused; used only for a stable default order (the controller
        /// applies its own MRU on top).
        var focusOrder: Int
    }

    private final class TrackedApp {
        let pid: pid_t
        let bundleId: String
        let observer: AppWindowObserver?
        var windows: [CGWindowID: LiveWindow] = [:]
        var focusedWindowId: CGWindowID?
        /// Set once the first discovery pass has written results — until then `windows(forPid:)`
        /// returns `nil` so the controller does a one-off scan rather than trusting an empty model.
        var seeded = false

        init(pid: pid_t, bundleId: String, observer: AppWindowObserver?) {
            self.pid = pid
            self.bundleId = bundleId
            self.observer = observer
        }
    }

    private var apps: [pid_t: TrackedApp] = [:]
    private var trackedBundleIds: Set<String> = []
    private var focusCounter = 0
    private var started = false

    /// Per-pid reconcile coalescing: a pending debounced work item, the set of pids whose scan is
    /// currently in flight, and the budget to use for a run requested while one was in flight. This
    /// collapses bursts of create/activate events (Arc/Ghostty open several surfaces at once; macOS
    /// posts multiple activations per switch) into a single authoritative scan instead of piling up
    /// full scans on the serial queue.
    private var reconcileWork: [pid_t: DispatchWorkItem] = [:]
    private var reconcileInFlight: Set<pid_t> = []
    private var reconcilePending: [pid_t: Double] = [:]
    private static let reconcileDebounce: TimeInterval = 0.15

    // Concurrent so a single hung app's scan can't block reconciles for every other app (the
    // per-pid in-flight guard already prevents two scans for the SAME pid running at once).
    private static let scanQueue = DispatchQueue(
        label: "com.bearforge.hither.window-registry", qos: .userInitiated, attributes: .concurrent)

    private init() {}

    // MARK: - Lifecycle

    /// Begins observing app launches/terminations. Call once, after Accessibility is granted.
    /// `setTrackedBundleIds` does the initial seeding of already-running configured apps.
    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(appLaunched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        Log.registry.info("started")
    }

    /// Updates the set of configured bundle ids: seeds newly-configured running apps and drops
    /// observers for de-configured ones. Called at launch and whenever the config changes.
    func setTrackedBundleIds(_ ids: Set<String>) {
        trackedBundleIds = ids
        for (pid, app) in apps where !ids.contains(app.bundleId) {
            untrack(pid)
        }
        guard started else { return }
        for running in NSWorkspace.shared.runningApplications
        where running.activationPolicy == .regular {
            guard let bid = running.bundleIdentifier, ids.contains(bid) else { continue }
            trackIfNeeded(running)
        }
    }

    // MARK: - Read (hot path)

    /// The live windows for a configured, seeded app — ready titles + live elements, no scan. Returns
    /// `nil` when the app isn't tracked or hasn't been seeded yet (the controller then falls back to a
    /// one-off scan). Minimized windows are filtered per `includeMinimized`.
    func windows(forPid pid: pid_t, includeMinimized: Bool) -> [Window]? {
        guard let app = apps[pid], app.seeded else { return nil }
        let live = app.windows.values
            .filter { includeMinimized || !$0.isMinimized }
            // Most-recently-focused first; tiebreak by id so never-focused windows (focusOrder 0)
            // keep a deterministic order instead of reshuffling with Dictionary iteration order.
            .sorted { $0.focusOrder != $1.focusOrder ? $0.focusOrder > $1.focusOrder : $0.id < $1.id }
        return live.map {
            Window(id: $0.id, pid: $0.pid, title: $0.title, bounds: $0.bounds, element: $0.axElement)
        }
    }

    /// The app's currently-focused window id, if known (kept fresh via the focus notification).
    func focusedWindowId(forPid pid: pid_t) -> CGWindowID? {
        apps[pid]?.focusedWindowId
    }

    // MARK: - Tracking

    @objc private func appLaunched(_ note: Notification) {
        guard
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            let bid = app.bundleIdentifier, trackedBundleIds.contains(bid)
        else { return }
        trackIfNeeded(app)
    }

    @objc private func appTerminated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        untrack(app.processIdentifier)
    }

    private func trackIfNeeded(_ running: NSRunningApplication) {
        let pid = running.processIdentifier
        guard apps[pid] == nil, let bid = running.bundleIdentifier else { return }
        let observer = AppWindowObserver(pid: pid, registry: self)
        apps[pid] = TrackedApp(pid: pid, bundleId: bid, observer: observer)
        Log.registry.info("track \(bid, privacy: .private) pid=\(pid) observer=\(observer != nil)")
        // Kick off the Chromium/Electron AX-tree build IMMEDIATELY (off-main), rather than waiting for
        // the debounced reconcile. The tree builds asynchronously, so starting it the instant the app is
        // tracked maximizes the chance titles/elements are ready by the first switch — reducing the
        // "Untitled on first press" window for lazy-accessibility apps.
        WindowRegistry.scanQueue.async { SystemWindowFinder.enableManualAccessibility(pid: pid) }
        // Thorough initial seed (generous element-resolve budget so an off-Space/fullscreen element
        // resolves up front), then one follow-up shortly after to capture a Chromium/Electron AX tree
        // that only finishes building after `reconcile` enabled it. Both run off-main.
        scheduleReconcile(pid: pid, budgetMs: SystemWindowFinder.switchResolveBudgetMs)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.apps[pid] != nil else { return }
            self.scheduleReconcile(pid: pid, budgetMs: SystemWindowFinder.switchResolveBudgetMs)
        }
    }

    private func untrack(_ pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        app.observer?.invalidate()
        reconcileWork[pid]?.cancel()
        reconcileWork[pid] = nil
        reconcileInFlight.remove(pid)
        reconcilePending[pid] = nil
        // Evict every tracked window's cached element so a future pid/CGWindowID reuse can't hit a
        // dead element, and to bound the cache over a long session.
        for wid in app.windows.keys { SystemWindowFinder.forgetElement(wid: wid) }
        // Forget the AX-tree-enabled flag so a future app that reuses this pid gets its tree built
        // (the flag is set once per pid and otherwise never cleared).
        SystemWindowFinder.forgetManualAccessibility(pid: pid)
        Log.registry.info("untrack \(app.bundleId, privacy: .private) pid=\(pid)")
    }

    // MARK: - Discovery / reconcile

    /// Re-reads the app's full window set (all Spaces, via the existing window-server discovery),
    /// resolving elements only for windows we don't already have one for, then syncs the model on
    /// main. This is the seed (at track time) and the self-heal (on app-activate) — it covers any
    /// window an AX notification failed to report.
    /// Requests a reconcile, debounced + coalesced per pid. Every window-set change (create, activate,
    /// an unmatched destroy) routes through here rather than mutating the model directly, so all
    /// additions pass the authoritative `WindowServer.windows` filter and event bursts collapse into
    /// one scan. `budgetMs` is the element-resolve budget (small for routine events, generous for the
    /// initial seed).
    func scheduleReconcile(pid: pid_t, budgetMs: Double = SystemWindowFinder.bruteForceBudgetMs) {
        guard apps[pid] != nil else { return }
        reconcileWork[pid]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.runReconcile(pid: pid, budgetMs: budgetMs) }
        reconcileWork[pid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconcileDebounce, execute: work)
    }

    /// Runs one reconcile, guarded so at most one scan per pid is in flight; a request that arrives
    /// mid-scan is remembered and run once afterward (so changes during the scan aren't missed).
    private func runReconcile(pid: pid_t, budgetMs: Double) {
        reconcileWork[pid] = nil
        guard let app = apps[pid] else { return }
        if reconcileInFlight.contains(pid) {
            reconcilePending[pid] = budgetMs
            return
        }
        reconcileInFlight.insert(pid)
        WindowRegistry.scanQueue.async {
            // Off-main so a hung app can't block the main thread; idempotent, and builds a
            // Chromium/Electron AX tree so windows resolve to real (raiseable) elements.
            SystemWindowFinder.enableManualAccessibility(pid: pid)
            let result = SystemWindowFinder.liveWindows(pid: pid, resolveBudgetMs: budgetMs)
            let focusedId = SystemWindowFinder.focusedWindowId(pid: pid)
            // Snapshot the fields we need off-main (each getter may touch AX). Backfill a missing title
            // directly from the resolved element here: `WindowServer` resolves titles BEFORE this pass
            // caches the element, so a window whose element was just brute-forced would otherwise carry
            // a nil title until a later `kAXTitleChanged` — the "Untitled on first press" case.
            let discovered = result.windows.map {
                (win: Window) -> (id: CGWindowID, title: String?, bounds: CGRect?, minimized: Bool, element: AXUIElement?) in
                let element = win.axElement()
                var title = win.title
                if title == nil, let element {
                    var ref: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &ref) == .success,
                        let t = ref as? String, !t.isEmpty
                    {
                        title = t
                    }
                }
                return (
                    id: win.id, title: title, bounds: win.frame(), minimized: win.isMinimized,
                    element: element
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Only apply if the SAME tracked-app session is still current. An untrack→re-track for
                // this pid (shortcut toggled off/on, or pid reused) creates a new TrackedApp; a stale
                // scan must not write onto it or clear its in-flight guard (which would let a second
                // concurrent scan start for the new session).
                guard self.apps[pid] === app else { return }
                self.applyDiscovery(
                    pid: pid, discovered: discovered, focusedId: focusedId, confirmed: result.confirmed)
                self.reconcileInFlight.remove(pid)
                if let pendingBudget = self.reconcilePending.removeValue(forKey: pid) {
                    self.scheduleReconcile(pid: pid, budgetMs: pendingBudget)
                }
            }
        }
    }

    private func applyDiscovery(
        pid: pid_t,
        discovered: [(id: CGWindowID, title: String?, bounds: CGRect?, minimized: Bool, element: AXUIElement?)],
        focusedId: CGWindowID?, confirmed: Bool
    ) {
        guard let app = apps[pid] else { return }

        // Only trust a CONFIRMED scan (the window-server query ran). An unconfirmed result is a loose
        // AX fallback from a transient window-server failure: it skips the parent-0 root filter (so it
        // would admit Chromium child strips) and misses off-Space windows (so it would wrongly evict
        // them). Never mutate the always-on model from it — keep the last-known-good set (real closes
        // still arrive via kAXUIElementDestroyed), and leave `seeded` so a not-yet-seeded app keeps
        // using the controller's on-demand scan fallback until a confirmed scan lands.
        guard confirmed else { return }

        if discovered.isEmpty {
            // Confirmed the app genuinely has no windows — e.g. its last window closed and the destroy
            // notification never matched (rebuilt Electron element). Clear the stale entries.
            for wid in app.windows.keys { app.observer?.unobserveWindow(wid) }
            app.windows.removeAll()
            app.focusedWindowId = nil
            app.seeded = true
            return
        }

        let present = Set(discovered.map(\.id))

        // Remove windows that no longer exist (the discovery list spans all Spaces, so it's authoritative).
        for wid in app.windows.keys where !present.contains(wid) {
            app.windows.removeValue(forKey: wid)
            app.observer?.unobserveWindow(wid)
            if app.focusedWindowId == wid { app.focusedWindowId = nil }
        }

        // Add/update the rest, preserving each survivor's focus order.
        for d in discovered {
            if var existing = app.windows[d.id] {
                existing.title = d.title ?? existing.title  // keep last good title if a scan came back empty
                existing.bounds = d.bounds ?? existing.bounds
                // `isMinimized` is read off the AX element; a nil element reads as `false`, which would
                // wrongly un-minimize an off-Space window. Only trust the flag when an element resolved.
                if d.element != nil { existing.isMinimized = d.minimized }
                // Re-observe when the element was rebuilt (Electron): the old per-window notifications
                // are bound to a now-dead element, so swap them onto the fresh one — otherwise title/
                // minimize stop updating and the destroy notification never matches (CFEqual) to remove it.
                if let element = d.element,
                    existing.axElement == nil || !CFEqual(existing.axElement!, element)
                {
                    app.observer?.unobserveWindow(d.id)
                    existing.axElement = element
                }
                app.windows[d.id] = existing
            } else {
                app.windows[d.id] = LiveWindow(
                    id: d.id, pid: pid, title: d.title, bounds: d.bounds,
                    isMinimized: d.minimized, axElement: d.element, focusOrder: 0)
            }
            if let element = d.element { app.observer?.observeWindow(d.id, element: element) }
        }

        if let focusedId, app.windows[focusedId] != nil { app.focusedWindowId = focusedId }
        app.seeded = true
        Log.registry.debug("seeded \(app.bundleId, privacy: .private) pid=\(pid) windows=\(app.windows.count)")
    }

    // MARK: - Incremental updates (from AppWindowObserver, main thread)

    func windowRemoved(pid: pid_t, wid: CGWindowID) {
        guard let app = apps[pid] else { return }
        app.windows.removeValue(forKey: wid)
        if app.focusedWindowId == wid { app.focusedWindowId = nil }
        // Drop the now-dead cached element so a later CGWindowID reuse can't hand a stale one out.
        SystemWindowFinder.forgetElement(wid: wid)
        // Always reconcile after a matched destroy. A genuine close: the confirmed scan comes back
        // without the window, so applyDiscovery leaves it removed. An Electron/Chromium rebuild that
        // reused the same CGWindowID (old AX element destroyed, a new one built, no kAXWindowCreated
        // fired): the scan re-adds it within ~0.15s — otherwise the still-open window would silently
        // vanish from the switcher with no self-heal. scheduleReconcile is debounced + coalesced, so
        // the cost is at most one scan per close burst.
        scheduleReconcile(pid: pid)
    }

    func titleChanged(pid: pid_t, wid: CGWindowID, title: String?) {
        guard let app = apps[pid], var w = app.windows[wid], let title else { return }
        w.title = title
        app.windows[wid] = w
    }

    func minimizedChanged(pid: pid_t, wid: CGWindowID, minimized: Bool) {
        guard let app = apps[pid], var w = app.windows[wid] else { return }
        w.isMinimized = minimized
        app.windows[wid] = w
    }

    func focusChanged(pid: pid_t, wid: CGWindowID) {
        // Only record focus for a window we actually track — a focus event can name a child/strip
        // surface or a window not yet admitted by a reconcile; pointing `focusedWindowId` at it would
        // give the switcher a "current" marker (and MRU entry) matching no row.
        guard let app = apps[pid], var w = app.windows[wid] else { return }
        app.focusedWindowId = wid
        focusCounter += 1
        w.focusOrder = focusCounter
        app.windows[wid] = w
    }
}
