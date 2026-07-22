import Cocoa
import CoreGraphics
import SwiftUI
import os

/// Orchestrates the switching interaction: resolves the target app, branches between the fast path
/// (one window) and the switcher HUD (many windows), and — while the chord is held — cycles the
/// selection. Commits on release. (Free-text window search lives in the separate command palette.)
///
/// Window enumeration can be slow (a brute-force scan for windows on other Spaces), so it runs one
/// main-loop tick *after* the trigger rather than inside the event-tap callback. That keeps the tap
/// callback fast, so a slow scan can't trip the tap timeout and drop the shortcut. The HUD only
/// appears after a short display delay, so a quick tap-and-release switches instantly without it.
/// All state lives on the main actor.
@MainActor
public final class SwitcherController: ShortcutTapDelegate {

    /// Hardware key codes we special-case (independent of keyboard layout).
    private enum KeyCode {
        static let escape: Int64 = 53
        static let delete: Int64 = 51
        static let tab: Int64 = 48
        static let upArrow: Int64 = 126
        static let downArrow: Int64 = 125
    }

    private enum State {
        case idle
        /// The chord matched and the app's windows are being resolved asynchronously (off the tap
        /// callback). `keyCode` is the trigger's hardware key (used to detect a re-tap regardless of
        /// Shift/layout). `releasedEarly` records a quick release that arrived before the windows were
        /// known, so the default selection can be committed the moment they are.
        case resolving(binding: ShortcutBinding, keyCode: Int64, releasedEarly: Bool)
        /// The chord is held and a session exists, but the display delay has not elapsed, so the
        /// HUD is not yet visible. A quick release here commits without ever showing the HUD.
        case pending(Session)
        /// The HUD is visible and the user is actively choosing a window.
        case switching(Session)
    }

    private struct Session {
        let binding: ShortcutBinding
        let app: Application
        /// All candidate windows (already filtered by the include-minimized option).
        var windows: [Window]
        /// The window that was frontmost/active when the session opened (for the "current" marker).
        let currentId: CGWindowID?
        /// The trigger's hardware key code, so a re-tap is matched by key (Shift/layout-independent)
        /// rather than by the Shift-mutated character.
        let triggerKeyCode: Int64
        /// A monotonic id unique to this session, so a background window refresh scheduled by a prior
        /// session can't apply onto a superseding same-pid session.
        let generation: Int
        /// The selected index into `windows`.
        var selection: Int
    }

    private let workspace: Workspace
    private let windowFinder: WindowFinder
    private let configStore: ConfigStore

    /// The command palette — an independent released-key modality; shares only `WindowActivator`.
    private let palette = CommandPaletteController()

    private let viewModel = SwitcherViewModel()
    /// Recreated fresh for every session and torn down on commit/cancel. A single long-lived panel
    /// accumulates window-server state (Space membership, surface backing, coalesced order ops) that no
    /// amount of property re-assertion reliably scrubs — the root of the recurring "HUD invisible but
    /// switching works" bug. A brand-new window ordered-in on the current Space is the one path macOS
    /// makes reliable, so each session gets one. The `viewModel` is the retained state SwiftUI observes.
    private var panel: SwitcherPanel?

    private var state: State = .idle
    private var pendingPresentation: DispatchWorkItem?

    /// Invoked on the main actor immediately after a Space switch finishes posting its synthetic
    /// Dock-swipe burst, so the owner can re-arm the event tap (which macOS may have disabled).
    var onSpaceSwitchFinished: (() -> Void)?

    /// Most-recently-used window ids, most-recent first. Windows are ordered by this in the switcher
    /// so cycling reflects recency (like Cmd+Tab): committing to a window moves it to the front.
    private var mru: [CGWindowID] = []
    private static let mruCapacity = 128

    /// Monotonically increasing session id, stamped onto each `Session` so an async window refresh
    /// only applies to the exact session that scheduled it (not a superseding same-pid session).
    private var sessionGeneration = 0

    /// Window discovery (which can brute-force-scan up to 1000 elements) runs here, off the main
    /// thread, so it never blocks the event tap and trip its timeout / drop the shortcut.
    private static let scanQueue = DispatchQueue(
        label: "com.bearforge.hither.window-scan", qos: .userInitiated)

    init(workspace: Workspace, windowFinder: WindowFinder, configStore: ConfigStore) {
        self.workspace = workspace
        self.windowFinder = windowFinder
        self.configStore = configStore
    }

    private var options: Options { configStore.current.options }

    private var currentSession: Session? {
        switch state {
        case .pending(let session), .switching(let session): return session
        case .idle, .resolving: return nil
        }
    }

    // MARK: - ShortcutTapDelegate

    public var isSessionActive: Bool {
        if case .idle = state { return false }
        return true
    }

    public var isPaletteOpen: Bool { palette.isOpen }

    /// Primes the Search Switcher's enumeration + render pipeline once, at launch, after permissions are
    /// granted — so its first open is smooth instead of paying a cold CGS/AX sweep and first-layout cost.
    public func prewarmPalette() { palette.prewarm(config: configStore.current.palette) }

    private var didPrewarmHUD = false

    /// One detached layout of the switcher HUD tree so the first real hotkey doesn't pay SwiftUI's
    /// first-hosting cost (and, on macOS 26, the Liquid Glass shader warmup) inside the input-latency
    /// budget. Mirrors the palette's render warm; the view is never added to a window.
    public func prewarmHUD() {
        guard !didPrewarmHUD else { return }
        didPrewarmHUD = true
        let warmModel = SwitcherViewModel()
        warmModel.appName = "Hither"
        warmModel.appearance = options.appearance
        warmModel.items = (0..<3).map { SwitcherItem(id: CGWindowID($0), title: "Window \($0 + 1)") }
        let host = NSHostingView(rootView: SwitcherView(model: warmModel, isPreview: true))
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
    }

    public func paletteToggleTriggered() {
        palette.toggle(config: configStore.current.palette, centerMouse: options.centerMouseCursor)
    }

    public func spaceShortcutTriggered(_ position: Int) {
        // One-shot (no HUD): swipe the SCREEN to the Nth Space (desktop or fullscreen), confirming
        // each step. Runs off-main because it sleeps between confirmed swipes. macOS restores that
        // Space's own front app automatically, so no window activation / mouse-centering is needed.
        //
        // Capture the origin front app HERE, on the main actor (this delegate call is main-actor
        // isolated), because `directFocus`'s cross-Space origin-front repair needs it and AppKit's
        // `frontmostApplication` is not documented thread-safe to read from the background queue.
        let originFrontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        SwitcherController.scanQueue.async { [weak self] in
            // `skipDirectFocus: true`: a pure Space switch uses only the flash-free swipe and forces
            // NO window to the front, so macOS restores the destination Space's OWN remembered front
            // app (matching this method's contract) instead of us fronting an arbitrary window.
            SpaceManager.switchToPosition(position, originFrontPid: originFrontPid, skipDirectFocus: true)
            // The synthetic Dock-swipe burst just posted to the session tap likely disabled our
            // own .defaultTap; re-arm immediately so the next app shortcut fires.
            DispatchQueue.main.async { self?.onSpaceSwitchFinished?() }
        }
    }

    public func shortcutTriggered(_ binding: ShortcutBinding, keyCode: Int64) {
        // Enter the resolving state and defer the (potentially slow) window enumeration to the next
        // main-loop tick. Returning immediately keeps the event-tap callback fast, so a heavy
        // brute-force discovery can't trip the tap's timeout and drop the keystroke.
        state = .resolving(binding: binding, keyCode: keyCode, releasedEarly: false)
        DispatchQueue.main.async { [weak self] in self?.resolveSession(for: binding) }
    }

    public func sessionKeyDown(character: Character?, keyCode: Int64, flags: CGEventFlags) -> Bool {
        // Escape always cancels, even while still resolving.
        if keyCode == KeyCode.escape {
            cancel()
            return true
        }

        guard let session = currentSession else {
            // Resolving: windows aren't ready. Swallow keys so they don't leak to the focused app.
            return true
        }

        switch keyCode {
        case KeyCode.upArrow:
            cycle(reverse: true)
            return true
        case KeyCode.downArrow, KeyCode.tab:
            cycle(reverse: false)
            return true
        default:
            break
        }

        // Re-tapping the trigger's main key cycles; Shift reverses when it is not part of the chord.
        // Match by the trigger's HARDWARE keyCode, not the character: `charactersIgnoringModifiers`
        // still applies Shift, so a digit/symbol binding (e.g. ⌥1) would report "!" on ⌥⇧1 and the
        // reverse re-tap would silently fail to match. keyCode is Shift- and layout-independent.
        if keyCode == session.triggerKeyCode {
            let reverse = options.reverseCycleWithShift && shiftIsAdditional(flags, to: session)
            cycle(reverse: reverse)
            return true
        }

        // In-HUD window actions (opt-in via config; disabled by default).
        if let character, handleActionKey(character, session: session) {
            return true
        }

        return true  // swallow every other key while a session is active
    }

    public func modifiersReleased() {
        switch state {
        case .idle:
            return
        case .resolving(let binding, let keyCode, _):
            // Windows aren't known yet; record the early release so `resolveSession` commits the
            // default selection as soon as enumeration finishes.
            state = .resolving(binding: binding, keyCode: keyCode, releasedEarly: true)
        case .pending(let session):
            cancelPendingPresentation()
            commitSelection(session)
            state = .idle
        case .switching(let session):
            // Hide the HUD immediately (no fade) before committing: a fading, all-Spaces panel would
            // otherwise ride the Space transition and flash on — or get captured onto — the destination
            // fullscreen desktop. `hideImmediately()` sets alpha 0 BEFORE orderOut (an orderOut alone
            // can lag at the WindowServer) and stops the visibility watchdog.
            panel?.teardown()
            panel = nil
            commitSelection(session)
            state = .idle
        }
    }

    // MARK: - Session lifecycle

    /// Resolves the target app, then scans its windows on a background queue (discovery can be slow),
    /// handing the result back to `finishResolve` on the main actor.
    private func resolveSession(for binding: ShortcutBinding) {
        guard case .resolving = state else { return }

        guard let app = resolveApp(binding) else {
            Log.windows.info("\(binding.displayName, privacy: .private) (\(binding.bundleId, privacy: .private)): no running app resolved")
            state = .idle  // not running, launched (or launchable), or absent — nothing to switch to
            return
        }

        let pid = app.processIdentifier
        Log.windows.debug("\(binding.displayName, privacy: .private) (\(binding.bundleId, privacy: .private)) resolved pid=\(pid) active=\(app.isActive)")
        let includeMinimized = options.includeMinimizedWindows

        // Fast path: the live registry already has this app's windows with ready titles and live,
        // raiseable elements — no scan, no "Untitled", no stale-element brute-force. Only a
        // not-yet-seeded app (e.g. launched a moment ago) returns nil and falls through to the scan.
        if let windows = WindowRegistry.shared.windows(forPid: pid, includeMinimized: includeMinimized) {
            let focusedId = WindowRegistry.shared.focusedWindowId(forPid: pid)
            Log.windows.debug("\(binding.displayName, privacy: .private): registry hit, windows=\(windows.count)")
            // Refresh the model for next time (debounced/coalesced, off-main) — cheaply self-heals any
            // window that closed while the app was frontmost with no AX event to prompt a reconcile.
            WindowRegistry.shared.scheduleReconcile(pid: pid)
            // The registry only returns a non-nil set from a CONFIRMED reconcile, so it's authoritative.
            finishResolve(
                binding: binding, app: app, windows: windows, focusedId: focusedId, confirmed: true)
            return
        }

        SwitcherController.scanQueue.async {
            let result = SystemWindowFinder.liveWindows(pid: pid)
            var windows = result.windows
            if !includeMinimized {
                windows = windows.filter { !$0.isMinimized }
            }
            let focusedId = SystemWindowFinder.focusedWindowId(pid: pid)
            DispatchQueue.main.async { [weak self] in
                self?.finishResolve(
                    binding: binding, app: app, windows: windows, focusedId: focusedId,
                    confirmed: result.confirmed)
            }
        }
    }

    /// Enters the appropriate state once the (background) window scan finishes. Guarded so an
    /// Escape/cancel or a superseding trigger that arrived meanwhile aborts cleanly.
    private func finishResolve(
        binding: ShortcutBinding, app: Application, windows: [Window], focusedId: CGWindowID?,
        confirmed: Bool
    ) {
        guard case .resolving(_, let keyCode, let releasedEarly) = state else {
            Log.windows.debug("\(binding.displayName, privacy: .private): finishResolve dropped (state changed); windows=\(windows.count)")
            return
        }

        // Log only already-available data: the old per-window breakdown probed `axElement()` — an AX
        // call per window, on the main actor — purely to build the message.
        Log.windows.debug("\(binding.displayName, privacy: .private): windows=\(windows.count) confirmed=\(confirmed) ids=\(windows.map(\.id), privacy: .public)")

        switch windows.count {
        case 0:
            // Only front the app on a CONFIRMED-empty result (it genuinely has no windows, so bringing
            // it forward — which may open a fresh window — is what the user wants). An UNCONFIRMED empty
            // is a transient window-server enumeration failure: the app most likely DOES have windows we
            // just couldn't see, so do nothing rather than risk activating into a spurious reopen.
            if confirmed {
                _ = app.activate()
            } else {
                Log.windows.info("\(binding.displayName, privacy: .private): unconfirmed-empty; not activating (avoids spurious reopen)")
            }
            state = .idle
        case 1:
            commit(window: windows[0])
            state = .idle
        default:
            // Only treat the app's focused window as "current" when the app is actually frontmost.
            // Otherwise (we're on a different app, e.g. Ghostty while switching Kiro) no window of the
            // target is current, so we mark none — and don't seed a stale window to the MRU front.
            let currentId = app.isActive ? focusedId : nil
            if let currentId { promoteInMRU(currentId) }
            let ordered = orderByMRU(windows)
            // Mirror Cmd+Tab: default to the "previous" window (index 1) only when the current window
            // is actually shown. If focusedId isn't in `ordered` (a minimized focused window filtered
            // out, or an Electron child/helper surface excluded by the root filter), ordered[0] is
            // already the MRU-most visible window, so select it rather than skipping past it with no
            // visible "current" marker.
            let currentVisible = currentId.map { id in ordered.contains { $0.id == id } } ?? false
            let selection = (app.isActive && currentVisible) ? min(1, ordered.count - 1) : 0
            sessionGeneration += 1
            let session = Session(
                binding: binding, app: app, windows: ordered,
                currentId: currentId, triggerKeyCode: keyCode,
                generation: sessionGeneration, selection: selection)
            if releasedEarly {
                // A quick tap already released before the windows were ready — commit the default now.
                commitSelection(session)
                state = .idle
            } else {
                let delay = options.hudDisplayDelayMs
                Log.hud.debug("finishResolve default: windows=\(windows.count) delay=\(delay)")
                if delay <= 0 {
                    present(session)
                } else {
                    state = .pending(session)
                    schedulePresentation(of: session, afterMilliseconds: delay)
                }
            }
        }
    }

    /// Resolves the application to act on, launching it if configured and not currently running.
    private func resolveApp(_ binding: ShortcutBinding) -> Application? {
        if let running = workspace.getRunningApplications(withBundleIdentifier: binding.bundleId).first {
            return running
        }

        // Not running. Launch it (launch only — the user re-triggers once it is open).
        if options.launchApplication {
            workspace.launchApplication(withBundleIdentifier: binding.bundleId)
        }
        return nil
    }

    private func schedulePresentation(of session: Session, afterMilliseconds ms: Int) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, case .pending(let pending) = self.state else { return }
            self.present(pending)
        }
        pendingPresentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: work)
    }

    private func cancelPendingPresentation() {
        pendingPresentation?.cancel()
        pendingPresentation = nil
    }

    /// Shows the HUD for the given session and enters the switching state.
    private func present(_ session: Session) {
        cancelPendingPresentation()
        updateViewModel(for: session)
        // Discard any prior session's panel (and its window-server state) and show a fresh one.
        panel?.teardown()
        let fresh = SwitcherPanel(model: viewModel)
        panel = fresh
        Log.hud.debug(
            "present items=\(session.windows.count) placement=\(self.options.hudPlacement.rawValue, privacy: .public)"
        )
        fresh.present(placement: options.hudPlacement)
        state = .switching(session)
    }

    private func updateViewModel(for session: Session) {
        let visible = session.windows
        viewModel.appName = session.app.localizedName ?? session.binding.displayName
        viewModel.appIcon = session.app.icon
        viewModel.appearance = options.appearance
        viewModel.currentWindowId = session.currentId
        viewModel.items = visible.map { SwitcherItem(id: $0.id, title: $0.title ?? "") }
        viewModel.selection = visible.isEmpty ? 0 : min(session.selection, visible.count - 1)
    }

    // MARK: - Interaction

    private func cycle(reverse: Bool) {
        guard var session = currentSession else { return }
        let count = session.windows.count
        guard count > 0 else { return }
        session.selection = ((session.selection + (reverse ? -1 : 1)) % count + count) % count

        switch state {
        case .pending:
            // The user is clearly cycling — surface the HUD now rather than waiting out the display
            // delay. But this path runs SYNCHRONOUSLY inside the event-tap callback, and `present`
            // builds a fresh panel + hosting view + a full layout pass — enough to trip the tap's
            // ~1s timeout on a cold cache and get the tap disabled. Commit the state transition
            // here, then defer the construction one tick (mirroring `shortcutTriggered`); a release
            // that lands first finds `.switching` and commits the updated selection — no stray panel
            // because `present` re-checks the state when it runs.
            cancelPendingPresentation()
            state = .switching(session)
            DispatchQueue.main.async { [weak self] in
                // Only the exact session that deferred this present may show it: a release commits
                // and idles the state before this runs, a new trigger resets it to .resolving —
                // both make the guard fail, so no stray panel. `present` handles a still-fading
                // prior panel itself (teardown-then-fresh).
                guard let self, case .switching(let current) = self.state,
                    current.generation == session.generation
                else { return }
                self.present(current)
            }
        case .switching:
            // Animate the selection change so the macOS 26 glass highlight morphs between rows
            // (its `glassEffectID` only animates inside a transaction) and the pre-26 accent
            // highlight cross-fades, rather than snapping.
            withAnimation(.smooth(duration: 0.18)) { viewModel.selection = session.selection }
            state = .switching(session)
            announceSelection(session)
        case .idle, .resolving:
            break
        }
    }

    /// Speaks the selected row for VoiceOver users: the HUD panel is non-activating (it must never
    /// steal key focus from the target app), so the VoiceOver cursor can never reach the row labels —
    /// an announcement on each cycle is the only way the selection is perceivable non-visually.
    /// Only fires while the HUD is actually on screen (a pre-HUD quick cycle stays silent, matching
    /// the visual experience) and only when VoiceOver is running.
    private func announceSelection(_ session: Session) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let panel, session.windows.indices.contains(session.selection) else { return }
        let title = session.windows[session.selection].title ?? "Untitled"
        NSAccessibility.post(
            element: panel,
            notification: .announcementRequested,
            userInfo: [
                .announcement: "\(title), \(session.selection + 1) of \(session.windows.count)",
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }

    /// Performs a configured in-HUD action for the given key, returning `true` if one matched.
    private func handleActionKey(_ character: Character, session: Session) -> Bool {
        let key = String(character)
        let actions = options.actions
        if key == actions.closeWindow?.lowercased() {
            actOnSelectedWindow(session) { $0.close() }
            return true
        }
        if key == actions.minimizeWindow?.lowercased() {
            actOnSelectedWindow(session) { $0.minimize() }
            return true
        }
        if key == actions.quitApp?.lowercased() {
            quit(app: session.app)
            return true
        }
        return false
    }

    /// Applies an action to the selected window, then refreshes the window list in place.
    private func actOnSelectedWindow(_ session: Session, _ action: (Window) -> Void) {
        let visible = session.windows
        guard session.selection < visible.count else { return }
        action(visible[session.selection])
        refreshWindows(of: session)
    }

    /// Re-queries the app's windows after a mutating action, OFF the main thread (the scan can
    /// brute-force up to the resolve budget; doing it inline on the tap callback could trip the tap
    /// timeout and drop the next keystroke), then re-applies on the main actor.
    private func refreshWindows(of session: Session) {
        let pid = session.app.processIdentifier
        let generation = session.generation
        let includeMinimized = options.includeMinimizedWindows
        // Capture the acted-on selection's window id so we can re-select the SAME window after the
        // list is re-fetched (the raw discovery order differs from the on-screen MRU order).
        let previousSelectedId =
            session.selection < session.windows.count
            ? session.windows[session.selection].id : nil
        SwitcherController.scanQueue.async { [weak self] in
            var windows = SystemWindowFinder.liveWindows(pid: pid).windows
            if !includeMinimized { windows = windows.filter { !$0.isMinimized } }
            DispatchQueue.main.async { [weak self] in
                self?.applyRefreshedWindows(
                    windows, generation: generation, previousSelectedId: previousSelectedId)
            }
        }
    }

    /// Applies a background window refresh on the main actor, re-guarding against a state change
    /// (release/commit/escape) or a superseding session (even one for the same app) that happened
    /// while the scan ran — matched by the session's unique generation, not just its pid.
    private func applyRefreshedWindows(
        _ windows: [Window], generation: Int, previousSelectedId: CGWindowID?
    ) {
        guard let session = currentSession, session.generation == generation else { return }
        // Re-apply MRU ordering so the HUD keeps its on-screen order (minus the acted-on window)
        // instead of reshuffling into raw window-server order.
        let ordered = orderByMRU(windows)
        guard !ordered.isEmpty else {
            cancel()
            return
        }
        var updated = session
        updated.windows = ordered
        // Keep the selection on the same window when it still exists; otherwise clamp.
        if let previousSelectedId,
            let newIndex = ordered.firstIndex(where: { $0.id == previousSelectedId })
        {
            updated.selection = newIndex
        } else {
            updated.selection = min(session.selection, ordered.count - 1)
        }
        switch state {
        case .switching:
            updateViewModel(for: updated)
            state = .switching(updated)
        case .pending:
            present(updated)
        case .idle, .resolving:
            break
        }
    }

    private func quit(app: Application) {
        if let bundleId = app.bundleIdentifier {
            workspace.terminateApplications(withBundleIdentifier: bundleId)
        }
        cancel()
    }

    /// Tears down the session without committing (Escape, quit, or an emptied window list).
    private func cancel() {
        cancelPendingPresentation()
        if case .switching = state, let dismissing = panel {
            // Fade out, then release the panel once the fade completes — but only if a new session
            // hasn't already replaced it (identity guard), so we never drop a newer panel.
            dismissing.dismiss { [weak self, weak dismissing] in
                guard let self, self.panel === dismissing else { return }
                self.panel = nil
            }
        } else {
            panel = nil
        }
        state = .idle
    }

    /// `true` when Shift is held but is not itself part of the binding's chord (so it can mean
    /// "cycle backwards" rather than being an intrinsic modifier of the shortcut).
    private func shiftIsAdditional(_ flags: CGEventFlags, to session: Session) -> Bool {
        let shiftHeld = flags.contains(.maskShift)
        let bindingUsesShift = session.binding.shortcut.modifiers.contains(.maskShift)
        return shiftHeld && !bindingUsesShift
    }

    // MARK: - Commit

    private func commitSelection(_ session: Session) {
        let visible = session.windows
        guard !visible.isEmpty else {
            _ = session.app.activate()
            return
        }
        let index = min(session.selection, visible.count - 1)
        commit(window: visible[index])
    }

    /// Brings the chosen window to the front (crossing Spaces if needed) and, if enabled, centers
    /// the mouse on it. The activation runs off-main and defers the mouse-warp past any Space
    /// transition (see `WindowActivator`).
    private func commit(window: Window) {
        promoteInMRU(window.id)
        SwitchStats.shared.record(
            bundleId: NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier)
        WindowActivator.activate(window, centerMouse: options.centerMouseCursor)
    }

    // MARK: - Most-recently-used ordering

    /// Moves a window id to the front of the MRU list (bounded).
    private func promoteInMRU(_ id: CGWindowID) {
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
        if mru.count > SwitcherController.mruCapacity {
            mru.removeLast(mru.count - SwitcherController.mruCapacity)
        }
    }

    /// Orders windows by recency (most-recent first). Windows never seen keep their discovery order
    /// after the known ones (a stable sort on MRU index).
    private func orderByMRU(_ windows: [Window]) -> [Window] {
        var rank = [CGWindowID: Int]()
        for (index, id) in mru.enumerated() { rank[id] = index }
        return windows.enumerated()
            .sorted { lhs, rhs in
                let lRank = rank[lhs.element.id] ?? Int.max
                let rRank = rank[rhs.element.id] ?? Int.max
                return lRank != rRank ? lRank < rRank : lhs.offset < rhs.offset
            }
            .map { $0.element }
    }

}
