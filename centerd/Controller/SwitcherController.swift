import Cocoa
import CoreGraphics
import SwiftUI

/// Orchestrates the switching interaction: resolves the target app, branches between the fast path
/// (one window) and the switcher HUD (many windows), and — while the chord is held — cycles the
/// selection, filters by typed text, and performs in-HUD window actions. Commits on release.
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
        /// callback). `releasedEarly` records a quick release that arrived before the windows were
        /// known, so the default selection can be committed the moment they are.
        case resolving(binding: ShortcutBinding, releasedEarly: Bool)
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
        /// The active type-to-filter query.
        var filter: String
        /// The selected index into `visibleWindows`.
        var selection: Int

        /// The windows currently shown, after applying the type-to-filter query.
        var visibleWindows: [Window] {
            guard !filter.isEmpty else { return windows }
            let needle = filter.lowercased()
            return windows.filter { ($0.title ?? "").lowercased().contains(needle) }
        }
    }

    private let workspace: Workspace
    private let windowFinder: WindowFinder
    private let configStore: ConfigStore

    private let viewModel = SwitcherViewModel()
    private lazy var panel = SwitcherPanel(model: viewModel)

    private var state: State = .idle
    private var pendingPresentation: DispatchWorkItem?

    /// Most-recently-used window ids, most-recent first. Windows are ordered by this in the switcher
    /// so cycling reflects recency (like Cmd+Tab): committing to a window moves it to the front.
    private var mru: [CGWindowID] = []
    private static let mruCapacity = 128

    /// Window discovery (which can brute-force-scan up to 1000 elements) runs here, off the main
    /// thread, so it never blocks the event tap and trip its timeout / drop the shortcut.
    private static let scanQueue = DispatchQueue(
        label: "com.fefedimoraes.centerd.window-scan", qos: .userInitiated)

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

    public func shortcutTriggered(_ binding: ShortcutBinding) {
        // Enter the resolving state and defer the (potentially slow) window enumeration to the next
        // main-loop tick. Returning immediately keeps the event-tap callback fast, so a heavy
        // brute-force discovery can't trip the tap's timeout and drop the keystroke.
        state = .resolving(binding: binding, releasedEarly: false)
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
        case KeyCode.delete:
            if !session.filter.isEmpty {
                var updated = session
                updated.filter.removeLast()
                applyFilterChange(updated)
            }
            return true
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
        if let character, character == session.binding.shortcut.key {
            let reverse = options.reverseCycleWithShift && shiftIsAdditional(flags, to: session)
            cycle(reverse: reverse)
            return true
        }

        // In-HUD window actions (opt-in; take precedence over filtering).
        if let character, handleActionKey(character, session: session) {
            return true
        }

        // Type-to-filter.
        if options.typeToFilter, let character, character.isLetter || character.isNumber || character == " " {
            var updated = session
            updated.filter.append(character)
            applyFilterChange(updated)
            return true
        }

        return true  // swallow every other key while a session is active
    }

    public func modifiersReleased() {
        switch state {
        case .idle:
            return
        case .resolving(let binding, _):
            // Windows aren't known yet; record the early release so `resolveSession` commits the
            // default selection as soon as enumeration finishes.
            state = .resolving(binding: binding, releasedEarly: true)
        case .pending(let session):
            cancelPendingPresentation()
            commitSelection(session)
            state = .idle
        case .switching(let session):
            // Hide the HUD immediately (no fade) before committing: a fading, all-Spaces panel would
            // otherwise ride the Space transition and flash on the destination fullscreen desktop.
            panel.orderOut(nil)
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
            state = .idle  // not running, launched (or launchable), or absent — nothing to switch to
            return
        }

        let pid = app.processIdentifier
        let includeMinimized = options.includeMinimizedWindows
        SwitcherController.scanQueue.async {
            var windows = SystemWindowFinder.liveWindows(pid: pid)
            if !includeMinimized {
                windows = windows.filter { !$0.isMinimized }
            }
            let focusedId = SystemWindowFinder.focusedWindowId(pid: pid)
            DispatchQueue.main.async { [weak self] in
                self?.finishResolve(binding: binding, app: app, windows: windows, focusedId: focusedId)
            }
        }
    }

    /// Enters the appropriate state once the (background) window scan finishes. Guarded so an
    /// Escape/cancel or a superseding trigger that arrived meanwhile aborts cleanly.
    private func finishResolve(
        binding: ShortcutBinding, app: Application, windows: [Window], focusedId: CGWindowID?
    ) {
        guard case .resolving(_, let releasedEarly) = state else { return }

        switch windows.count {
        case 0:
            _ = app.activate()
            state = .idle
        case 1:
            commit(window: windows[0])
            state = .idle
        default:
            // The currently-focused window is the most recent; seed it to the front of the MRU.
            if let focusedId { promoteInMRU(focusedId) }
            let ordered = orderByMRU(windows)
            // Mirror Cmd+Tab: if the app is already frontmost, default to the second (previous) window.
            let selection = app.isActive ? min(1, ordered.count - 1) : 0
            let session = Session(
                binding: binding, app: app, windows: ordered,
                currentId: focusedId ?? ordered.first?.id, filter: "", selection: selection)
            if releasedEarly {
                // A quick tap already released before the windows were ready — commit the default now.
                commitSelection(session)
                state = .idle
            } else {
                let delay = options.hudDisplayDelayMs
                if delay <= 0 {
                    present(session)
                } else {
                    state = .pending(session)
                    schedulePresentation(of: session, afterMilliseconds: delay)
                }
            }
        }
    }

    /// Fetches the app's live windows synchronously (used by in-HUD actions, which are infrequent and
    /// operate on already-current-Space windows). Honors the include-minimized option.
    private func liveWindows(for app: Application) -> [Window] {
        let windows = windowFinder.getLiveWindows(app.processIdentifier)
        guard !options.includeMinimizedWindows else { return windows }
        return windows.filter { !$0.isMinimized }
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
        panel.present(placement: options.hudPlacement)
        state = .switching(session)
    }

    private func updateViewModel(for session: Session) {
        let visible = session.visibleWindows
        viewModel.appName = session.app.localizedName ?? session.binding.displayName
        viewModel.appIcon = session.app.icon
        viewModel.appearance = options.appearance
        viewModel.filter = session.filter
        viewModel.currentWindowId = session.currentId
        viewModel.items = visible.map { SwitcherItem(id: $0.id, title: $0.title ?? "") }
        viewModel.selection = visible.isEmpty ? 0 : min(session.selection, visible.count - 1)
    }

    // MARK: - Interaction

    private func cycle(reverse: Bool) {
        guard var session = currentSession else { return }
        let count = session.visibleWindows.count
        guard count > 0 else { return }
        session.selection = ((session.selection + (reverse ? -1 : 1)) % count + count) % count

        switch state {
        case .pending:
            // The user is clearly cycling — surface the HUD immediately rather than waiting.
            present(session)
        case .switching:
            viewModel.selection = session.selection
            state = .switching(session)
        case .idle, .resolving:
            break
        }
    }

    private func applyFilterChange(_ session: Session) {
        var updated = session
        let visibleCount = updated.visibleWindows.count
        if updated.selection >= visibleCount {
            updated.selection = max(0, visibleCount - 1)
        }
        switch state {
        case .pending:
            present(updated)
        case .switching:
            updateViewModel(for: updated)
            state = .switching(updated)
        case .idle, .resolving:
            break
        }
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
        let visible = session.visibleWindows
        guard session.selection < visible.count else { return }
        action(visible[session.selection])
        refreshWindows(of: session)
    }

    /// Re-queries the app's windows after a mutating action and updates the HUD, or cancels the
    /// session if no windows remain.
    private func refreshWindows(of session: Session) {
        var updated = session
        updated.windows = liveWindows(for: session.app)
        guard !updated.windows.isEmpty else {
            cancel()
            return
        }
        let visibleCount = updated.visibleWindows.count
        if updated.selection >= visibleCount {
            updated.selection = max(0, visibleCount - 1)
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
        if case .switching = state {
            panel.dismiss()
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
        let visible = session.visibleWindows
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
