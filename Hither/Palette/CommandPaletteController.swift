import AppKit
import SwiftUI

/// Owns the command palette: a released-key, searchable list of every window across all apps. Separate
/// state machine from the chord switcher — they share only `WindowActivator` (commit) and the CGS
/// enumeration. Enumerates on open (off-main), filters in-memory per keystroke, commits via
/// `WindowActivator` restoring the pre-open front app for correct cross-Space focus.
@MainActor
final class CommandPaletteController {

    private let model = PaletteViewModel()
    private var panel: PalettePanel?
    /// The full on-open snapshot; filtered/ranked into `model.items` on each keystroke.
    private var snapshot: [PaletteViewModel.Item] = []
    /// Windows captured by `prewarm()` (or the previous open) so a fresh open can render instantly while
    /// a live scan runs in the background — this removes the cold first-open "Loading windows…" flash.
    private var cachedSnapshot: [PaletteViewModel.Item] = []
    private var didPrewarm = false
    /// The palette's own config, captured at open time (its appearance, placement, filters).
    private var config: CommandPaletteConfig = .default
    private var centerMouse: Bool = true
    /// Bumped on every open so a slow enumeration from a PREVIOUS open (closed + reopened before its
    /// scan finished) can't populate the current session's snapshot.
    private var openToken = 0

    private static let scanQueue = DispatchQueue(
        label: "com.bearforge.hither.palette-enumerate", qos: .userInitiated)

    var isOpen: Bool { panel != nil }

    /// Opens the palette if closed, closes it if open (re-press toggles). `config` carries the palette's
    /// OWN appearance/placement/filters; `centerMouse` mirrors the global switching option.
    func toggle(config: CommandPaletteConfig, centerMouse: Bool) {
        if isOpen {
            dismiss()
        } else {
            open(config: config, centerMouse: centerMouse)
        }
    }

    // MARK: - Open / close

    private func open(config: CommandPaletteConfig, centerMouse: Bool) {
        openToken += 1
        self.config = config
        self.centerMouse = centerMouse
        model.appearance = config.appearance  // the palette's OWN look, not the switcher HUD's
        model.query = ""
        model.selection = 0
        // Seed from the prewarmed/previous snapshot so the first open shows windows immediately instead
        // of a cold "Loading windows…" flash. enumerateWindows() below refreshes it in place.
        snapshot = cachedSnapshot
        if cachedSnapshot.isEmpty {
            model.items = []
            model.isLoading = true
        } else {
            model.isLoading = false
        }

        // Build the SwiftUI content with callbacks pointing back here (weak to avoid a cycle).
        let view = PaletteView(
            model: model,
            onMoveUp: { [weak self] in self?.moveSelection(-1) },
            onMoveDown: { [weak self] in self?.moveSelection(1) },
            onCommit: { [weak self] in self?.commit() },
            onCancel: { [weak self] in self?.cancel() },
            onPick: { [weak self] index in self?.pick(index) },
            onQueryChanged: { [weak self] in self?.applyFilter() })
        let hosting = NSHostingView(rootView: view)
        let panel = PalettePanel(model: model, content: hosting)
        panel.onResignKey = { [weak self] in self?.dismiss() }
        self.panel = panel
        panel.present(placement: config.placement)

        // Render the seeded windows right away (if any); the live scan then replaces them in-session.
        if !cachedSnapshot.isEmpty { applyFilter() }
        enumerateWindows()
    }

    /// Primes the FIRST-open cost so the Search Switcher opens smoothly the very first time: warms the
    /// CGS/AX/WindowServer enumeration path (and seeds `cachedSnapshot` with real, display-ready items so
    /// the first open shows windows instantly), plus warms the SwiftUI/glass render graph with a
    /// throwaway detached hosting view. Idempotent; called once after Accessibility is granted.
    /// Crash-safe: off-main enumeration + a detached (never-shown, `isPreview`) hosting view — no
    /// GeometryReader/@State/scaleEffect measurement loop, and no focus theft (autoFocus is off).
    func prewarm(config: CommandPaletteConfig) {
        guard !didPrewarm else { return }
        didPrewarm = true
        self.config = config

        // (a) Enumeration warm — off-main; seeds cachedSnapshot with real Items for the first open.
        var appInfo: [pid_t: (name: String, icon: NSImage?, bundleId: String?)] = [:]
        var pids: [pid_t] = []
        let selfPid = ProcessInfo.processInfo.processIdentifier
        let excluded = Set(config.excludedBundleIds)
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != selfPid {
            if let b = app.bundleIdentifier, excluded.contains(b) { continue }
            let pid = app.processIdentifier
            pids.append(pid)
            appInfo[pid] = (app.localizedName ?? "", app.icon, app.bundleIdentifier)
        }
        CommandPaletteController.scanQueue.async { [weak self] in
            let raw = GlobalWindowEnumerator.windows(forPids: pids)
            DispatchQueue.main.async {
                guard let self, !self.isOpen else { return }  // don't stomp a live session
                self.cachedSnapshot = raw.map { w in
                    let info = appInfo[w.pid]
                    return PaletteViewModel.Item(
                        id: w.id, pid: w.pid, windowTitle: w.title ?? "",
                        appName: info?.name ?? "", icon: info?.icon,
                        bounds: w.bounds, bundleId: info?.bundleId)
                }
            }
        }

        // (b) Render warm — one detached layout of the palette tree so the first real open doesn't pay
        // SwiftUI's first-hosting + glass render-path cost synchronously in present(). `isPreview: true`
        // keeps the search field from grabbing first responder; the view is never added to a window.
        let warm = PaletteView(
            model: PaletteViewModel(),
            onMoveUp: {}, onMoveDown: {}, onCommit: {}, onCancel: {}, onPick: { _ in },
            onQueryChanged: {}, isPreview: true)
        let host = NSHostingView(rootView: warm)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
    }

    /// Escape handling, Spotlight/Raycast-style: a first Esc with text in the field clears the query
    /// (back to the full list); Esc on an empty query closes the palette.
    private func cancel() {
        if model.query.isEmpty {
            dismiss()
        } else {
            model.query = ""
            // Filter now rather than waiting for the view's onChange(query) round-trip (which still
            // fires, but its recompute is an idempotent no-op).
            applyFilter()
        }
    }

    private func dismiss() {
        guard let panel else { return }
        // Only restore the pre-open front app when WE dismissed while still holding focus (Escape or
        // hotkey re-press → Hither is frontmost). On a click-away / Cmd-Tab dismissal another app is
        // already frontmost, so re-activating the previous app would yank focus off the app the user
        // just chose.
        let selfPid = ProcessInfo.processInfo.processIdentifier
        let weAreFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == selfPid
        let previousFrontPid = panel.previousFrontPid
        panel.hide()
        self.panel = nil
        if weAreFront, let previousFrontPid,
            let app = NSRunningApplication(processIdentifier: previousFrontPid)
        {
            app.activate()
        }
    }

    // MARK: - Enumeration

    private func enumerateWindows() {
        // Capture app identity (name + icon) on the main actor; enumerate windows off-main.
        var appInfo: [pid_t: (name: String, icon: NSImage?, bundleId: String?)] = [:]
        var pids: [pid_t] = []
        let selfPid = ProcessInfo.processInfo.processIdentifier
        let excluded = Set(config.excludedBundleIds)
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != selfPid {
            // Honor the user's exclusion list: apps here never appear in the Search Switcher.
            if let bundleId = app.bundleIdentifier, excluded.contains(bundleId) { continue }
            let pid = app.processIdentifier
            pids.append(pid)
            appInfo[pid] = (app.localizedName ?? "", app.icon, app.bundleIdentifier)
        }

        let token = openToken
        CommandPaletteController.scanQueue.async { [weak self] in
            let raw = GlobalWindowEnumerator.windows(forPids: pids)
            DispatchQueue.main.async {
                // Ignore a scan that finished after this palette was closed, or after it was closed and
                // reopened (a newer open bumped the token) — it would populate the wrong session.
                guard let self, self.isOpen, self.openToken == token else { return }
                // Preserve the user's current highlight across this authoritative refresh: with the
                // seeded cache the list is navigable immediately, so applyFilter()'s selection=0 reset
                // would otherwise snap back any arrow-key navigation done while the scan was running.
                let keepId: CGWindowID? =
                    self.model.selection < self.model.items.count
                    ? self.model.items[self.model.selection].id : nil
                self.snapshot = raw.map { w in
                    let info = appInfo[w.pid]
                    return PaletteViewModel.Item(
                        id: w.id, pid: w.pid,
                        windowTitle: w.title ?? "",
                        appName: info?.name ?? "",
                        icon: info?.icon,
                        bounds: w.bounds,
                        bundleId: info?.bundleId)
                }
                self.cachedSnapshot = self.snapshot  // keep the warm cache fresh for the next open
                self.model.isLoading = false
                self.applyFilter()
                if let keepId, let idx = self.model.items.firstIndex(where: { $0.id == keepId }) {
                    self.model.selection = idx
                }
            }
        }
    }

    // MARK: - Filter / rank

    /// Re-filters the snapshot for the current query. Called from the view's `onChange(query)` binding
    /// indirectly — the model's `query` is observed here via `applyFilter()` on each keystroke.
    private func applyFilter() {
        let query = model.query.trimmingCharacters(in: .whitespaces)
        var ranked: [PaletteViewModel.Item]
        if query.isEmpty {
            switch config.sortOrder {
            case .appGrouped:
                ranked = snapshot.sorted {
                    $0.appName != $1.appName ? $0.appName < $1.appName : $0.windowTitle < $1.windowTitle
                }
            case .alphabetical:
                ranked = snapshot.sorted {
                    $0.windowTitle != $1.windowTitle
                        ? $0.windowTitle < $1.windowTitle : $0.appName < $1.appName
                }
            case .mostUsed:
                let counts = SwitchStats.shared.counts
                ranked = snapshot.sorted { a, b in
                    let c0 = a.bundleId.flatMap { counts[$0] } ?? 0
                    let c1 = b.bundleId.flatMap { counts[$0] } ?? 0
                    if c0 != c1 { return c0 > c1 }
                    if a.appName != b.appName { return a.appName < b.appName }
                    return a.windowTitle < b.windowTitle
                }
            }
        } else {
            ranked =
                snapshot
                .compactMap { item -> (PaletteViewModel.Item, Int)? in
                    guard let score = rank(item, query: query) else { return nil }
                    return (item, score)
                }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.appName < $1.0.appName }
                .map { $0.0 }
        }
        // Apply the optional result cap (0 = unlimited). prefix keeps the best-ranked items.
        if config.maxResults > 0 { ranked = Array(ranked.prefix(config.maxResults)) }
        model.items = ranked
        // Re-ranking puts the best match at index 0, so reset the selection there. applyFilter runs
        // only on a query change (or the one-time post-enumeration fill), never during arrow-key
        // navigation, so this can't fight the user's movement — and it prevents a stale navigated
        // index from committing the wrong window after the list re-ranks.
        model.selection = 0
    }

    /// Fuzzy rank, gated by the configured match scope. In the default (title + app) mode the window
    /// title is biased above the app name; the single-field modes match only that field (no cross-source
    /// bias offsets needed).
    private func rank(_ item: PaletteViewModel.Item, query: String) -> Int? {
        switch config.matchScope {
        case .titleOnly:
            return FuzzyMatcher.score(query, in: item.windowTitle).map { $0 + 5 }
        case .appOnly:
            return FuzzyMatcher.score(query, in: item.appName)
        case .titleAndApp:
            let t = FuzzyMatcher.score(query, in: item.windowTitle)
            let a = FuzzyMatcher.score(query, in: item.appName)
            switch (t, a) {
            case (let t?, let a?): return max(t + 5, a)
            case (let t?, nil): return t + 5
            case (nil, let a?): return a - 5
            case (nil, nil): return nil
            }
        }
    }

    // MARK: - Navigation / commit

    private func moveSelection(_ delta: Int) {
        guard !model.items.isEmpty else { return }
        let count = model.items.count
        model.selection = ((model.selection + delta) % count + count) % count
    }

    private func pick(_ index: Int) {
        guard index >= 0, index < model.items.count else { return }
        model.selection = index
        commit()
    }

    private func commit() {
        guard let panel, model.selection < model.items.count else {
            dismiss()
            return
        }
        let item = model.items[model.selection]
        // Record the switch (mirrors the App Switcher) so the "Most used" order and the Home
        // most-switched card reflect Search Switcher usage too. No-op when bundleId is nil.
        SwitchStats.shared.record(bundleId: item.bundleId)
        let previousFrontPid = panel.previousFrontPid
        panel.hide()
        self.panel = nil
        let window = Window(id: item.id, pid: item.pid, title: item.windowTitle, bounds: item.bounds, element: nil)
        WindowActivator.activate(
            window, centerMouse: centerMouse, originFrontPidOverride: previousFrontPid)
    }
}
