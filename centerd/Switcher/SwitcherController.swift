import AppKit
import CoreGraphics
import Foundation
import os

/// Presentation interface for the floating HUD panel (enables unit testing `SwitcherController`).
@MainActor
public protocol SwitcherPresenting: AnyObject {
    var isVisible: Bool { get }
    func present(config: PickerUIConfig)
    func refreshLayout(config: PickerUIConfig)
    func dismiss()
}

/// Orchestrates the complete switching interaction state machine:
/// - Single-window and launch fast paths
/// - MRU ordering with `⌘Tab`-style default selection (index 1 if app is already frontmost)
/// - Quick-tap HUD display delay (skipping the HUD on fast taps)
/// - Forward cycling, Shift / Up-arrow reverse cycling, inline & `/` pinned type-to-filter
/// - Configurable in-switcher actions (Close, Minimize, Quit)
@MainActor
public final class SwitcherController: ShortcutTapDelegate {

    private enum State {
        case idle
        case loading(LoadingSession)
        case switching(SwitchSession)
    }

    private struct LoadingSession {
        let requestId: UUID
        let binding: ShortcutBinding
        let app: RunningApp
        var modifiersReleased: Bool
        var bufferedDelta: Int
    }

    private struct SwitchSession {
        let binding: ShortcutBinding
        let app: RunningApp
        let currentWindowId: CGWindowID?
        var allWindows: [AppWindow]
        var filteredWindows: [AppWindow]
        var selection: Int
        var filterQuery: String
        var isFilterPinned: Bool
        var hudVisible: Bool
        var hudDelayWorkItem: DispatchWorkItem?
    }

    private let workspace: Workspace
    private let windowRegistry: WindowRegistryProtocol
    private let windowActivator: WindowActivating
    private let configProvider: () -> CenterdConfig
    private let shortcutsProvider: () -> [ParsedShortcut: ShortcutBinding]
    private let viewModel: SwitcherViewModel
    private let presenter: SwitcherPresenting

    private var state: State = .idle

    public var isSessionActive: Bool {
        if case .idle = state { return false }
        return true
    }

    public init(
        workspace: Workspace,
        windowRegistry: WindowRegistryProtocol,
        windowActivator: WindowActivating,
        configProvider: @escaping () -> CenterdConfig,
        shortcutsProvider: @escaping () -> [ParsedShortcut: ShortcutBinding],
        viewModel: SwitcherViewModel,
        presenter: SwitcherPresenting
    ) {
        self.workspace = workspace
        self.windowRegistry = windowRegistry
        self.windowActivator = windowActivator
        self.configProvider = configProvider
        self.shortcutsProvider = shortcutsProvider
        self.viewModel = viewModel
        self.presenter = presenter
    }

    /// Cancels any active session (e.g. when configuration reloads or permissions drop).
    public func cancelSession() {
        if case .switching(let session) = state {
            session.hudDelayWorkItem?.cancel()
            if session.hudVisible {
                presenter.dismiss()
            }
        }
        state = .idle
    }

    // MARK: - ShortcutTapDelegate

    public func shortcutTriggered(_ binding: ShortcutBinding) {
        beginSession(for: binding)
    }

    public func handleSessionKeyDown(key: String, filterText: String?, modifiers: ShortcutModifiers) -> Bool {
        switch state {
        case .idle:
            return false

        case .loading(var loading):
            if key == "escape" {
                state = .idle
                return true
            }
            if key == loading.binding.shortcut.key {
                if modifiers == loading.binding.shortcut.modifiers {
                    loading.bufferedDelta += 1
                    state = .loading(loading)
                } else if !loading.binding.shortcut.modifiers.contains(.shift)
                    && modifiers == loading.binding.shortcut.modifiers.union(.shift)
                {
                    loading.bufferedDelta -= 1
                    state = .loading(loading)
                }
            }
            return true

        case .switching(let session):
            return handleSwitchingKeyDown(session: session, key: key, filterText: filterText, modifiers: modifiers)
        }
    }

    public func modifiersChanged(_ modifiers: ShortcutModifiers) {
        switch state {
        case .idle:
            return

        case .loading(var loading):
            if !modifiers.isSuperset(of: loading.binding.shortcut.modifiers) {
                loading.modifiersReleased = true
                state = .loading(loading)
            }

        case .switching(let session):
            guard !session.isFilterPinned else { return }
            if !modifiers.isSuperset(of: session.binding.shortcut.modifiers) {
                commitCurrentSelection(session)
            }
        }
    }

    // MARK: - Session startup

    private func beginSession(for binding: ShortcutBinding) {
        cancelSession()

        let config = configProvider()
        guard let app = workspace.runningApplication(bundleId: binding.bundleId) else {
            if config.general.launchApplication {
                Log.switcher.info("Launching \(binding.displayName, privacy: .private)")
                workspace.launchApplication(bundleId: binding.bundleId)
            }
            return
        }

        let includeMinimized = config.general.includeMinimizedWindows
        if let cached = windowRegistry.cachedWindows(forPid: app.pid, includeMinimized: includeMinimized) {
            startWithWindows(cached, app: app, binding: binding, bufferedDelta: 0, releasedDuringLoad: false)
            return
        }

        // Unseeded app: discover windows off-main so we never block the CGEventTap.
        let requestId = UUID()
        state = .loading(
            LoadingSession(
                requestId: requestId,
                binding: binding,
                app: app,
                modifiersReleased: false,
                bufferedDelta: 0
            )
        )
        windowRegistry.discoverWindowsAsync(pid: app.pid, includeMinimized: includeMinimized) { [weak self] windows in
            guard let self else { return }
            guard case .loading(let loading) = self.state, loading.requestId == requestId else { return }
            self.startWithWindows(
                windows,
                app: loading.app,
                binding: loading.binding,
                bufferedDelta: loading.bufferedDelta,
                releasedDuringLoad: loading.modifiersReleased
            )
        }
    }

    private func startWithWindows(
        _ windows: [AppWindow],
        app: RunningApp,
        binding: ShortcutBinding,
        bufferedDelta: Int,
        releasedDuringLoad: Bool
    ) {
        let config = configProvider()
        switch windows.count {
        case 0:
            _ = workspace.activateApplication(pid: app.pid)
            state = .idle

        case 1:
            commitWindow(windows[0], config: config)
            state = .idle

        default:
            let baseSelection = app.isActive ? 1 : 0
            let initialSelection = wrappedIndex(baseSelection + bufferedDelta, count: windows.count)

            if releasedDuringLoad {
                commitWindow(windows[initialSelection], config: config)
                state = .idle
                return
            }

            let currentWindowId = windowRegistry.focusedWindowId(forPid: app.pid) ?? (app.isActive ? windows.first?.id : nil)
            var session = SwitchSession(
                binding: binding,
                app: app,
                currentWindowId: currentWindowId,
                allWindows: windows,
                filteredWindows: windows,
                selection: initialSelection,
                filterQuery: "",
                isFilterPinned: false,
                hudVisible: false,
                hudDelayWorkItem: nil
            )

            syncViewModel(from: session, config: config)

            let delayMs = config.ui.picker.showDelayMs
            if delayMs <= 0 || bufferedDelta != 0 {
                session.hudVisible = true
                state = .switching(session)
                presenter.present(config: config.ui.picker)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    self?.revealHUDIfStillSwitching()
                }
                session.hudDelayWorkItem = work
                state = .switching(session)
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: work)
            }
        }
    }

    // MARK: - Active session key handling

    private func handleSwitchingKeyDown(
        session initialSession: SwitchSession,
        key: String,
        filterText: String?,
        modifiers: ShortcutModifiers
    ) -> Bool {
        var session = initialSession
        let config = configProvider()
        let actions = config.ui.picker.actions

        // 1. Escape: clear filter first, then cancel switcher without activating.
        if key == "escape" {
            if !session.filterQuery.isEmpty {
                session.filterQuery = ""
                applyFilterAndSync(&session, config: config)
                state = .switching(session)
                return true
            }
            cancelSession()
            return true
        }

        // 2. Return: commit selected window immediately.
        if key == "return" {
            commitCurrentSelection(session)
            return true
        }

        // 3. Arrow navigation works in all modes (including pinned filter mode).
        if key == "down" {
            ensureHUDVisible(&session, config: config)
            cycleSelection(&session, delta: 1)
            state = .switching(session)
            return true
        }
        if key == "up" {
            ensureHUDVisible(&session, config: config)
            cycleSelection(&session, delta: -1)
            state = .switching(session)
            return true
        }

        // 4. Backspace deletes last filter character.
        if key == "delete" {
            if !session.filterQuery.isEmpty {
                session.filterQuery.removeLast()
                applyFilterAndSync(&session, config: config)
                state = .switching(session)
            }
            return true
        }

        // 5. Engaged chord forward / Shift-reverse cycling (when not typing freely in pinned mode).
        if !session.isFilterPinned && key == session.binding.shortcut.key {
            if modifiers == session.binding.shortcut.modifiers {
                ensureHUDVisible(&session, config: config)
                cycleSelection(&session, delta: 1)
                state = .switching(session)
                return true
            }
            if !session.binding.shortcut.modifiers.contains(.shift)
                && modifiers == session.binding.shortcut.modifiers.union(.shift)
            {
                ensureHUDVisible(&session, config: config)
                cycleSelection(&session, delta: -1)
                state = .switching(session)
                return true
            }
        }

        // 6. Enter Pinned Filter Mode via `/` when not yet filtering.
        if key == "/" && !session.isFilterPinned && session.filterQuery.isEmpty {
            session.isFilterPinned = true
            ensureHUDVisible(&session, config: config)
            syncViewModel(from: session, config: config)
            presenter.refreshLayout(config: config.ui.picker)
            state = .switching(session)
            return true
        }

        // 7. When filter is empty & unpinned: check configured action keys & cross-app bindings.
        if session.filterQuery.isEmpty && !session.isFilterPinned {
            if !actions.close.isEmpty && key == actions.close {
                ensureHUDVisible(&session, config: config)
                performCloseSelected(&session, config: config)
                return true
            }
            if !actions.minimize.isEmpty && key == actions.minimize {
                ensureHUDVisible(&session, config: config)
                performMinimizeSelected(&session, config: config)
                return true
            }
            if !actions.quit.isEmpty && key == actions.quit {
                _ = workspace.terminateApplication(pid: session.app.pid)
                cancelSession()
                return true
            }

            if let chord = ParsedShortcut(modifiers: modifiers, key: key),
                let otherBinding = shortcutsProvider()[chord],
                otherBinding != session.binding
            {
                beginSession(for: otherBinding)
                return true
            }
        }

        // 8. Printable character → append to type-to-filter query.
        if let text = filterText, !text.isEmpty {
            // Avoid appending bare leading space before a filter starts.
            if session.filterQuery.isEmpty && text == " " {
                return true
            }
            session.filterQuery.append(text)
            ensureHUDVisible(&session, config: config)
            applyFilterAndSync(&session, config: config)
            state = .switching(session)
            return true
        }

        return true
    }

    // MARK: - In-switcher actions

    private func performCloseSelected(_ session: inout SwitchSession, config: CenterdConfig) {
        guard session.filteredWindows.indices.contains(session.selection) else { return }
        let target = session.filteredWindows[session.selection]
        _ = target.close()
        windowRegistry.optimisticallyRemoveWindow(pid: session.app.pid, wid: target.id)

        session.allWindows.removeAll { $0.id == target.id }
        if session.allWindows.isEmpty {
            cancelSession()
            return
        }
        applyFilterAndSync(&session, config: config, preserveSelectionIndex: true)
        state = .switching(session)
    }

    private func performMinimizeSelected(_ session: inout SwitchSession, config: CenterdConfig) {
        guard session.filteredWindows.indices.contains(session.selection) else { return }
        let target = session.filteredWindows[session.selection]
        _ = target.setMinimized(true)
        windowRegistry.optimisticallySetMinimized(pid: session.app.pid, wid: target.id, minimized: true)

        if config.general.includeMinimizedWindows {
            if let index = session.allWindows.firstIndex(where: { $0.id == target.id }) {
                let updated = AppWindow(
                    id: target.id,
                    pid: target.pid,
                    title: target.title,
                    bounds: target.bounds,
                    isMinimized: true,
                    isFullscreen: target.isFullscreen,
                    axElement: target.axElement
                )
                session.allWindows[index] = updated
            }
        } else {
            session.allWindows.removeAll { $0.id == target.id }
            if session.allWindows.isEmpty {
                cancelSession()
                return
            }
        }

        applyFilterAndSync(&session, config: config, preserveSelectionIndex: true)
        state = .switching(session)
    }

    // MARK: - Selection, filter, and commit helpers

    private func revealHUDIfStillSwitching() {
        guard case .switching(var session) = state, !session.hudVisible else { return }
        session.hudDelayWorkItem = nil
        session.hudVisible = true
        state = .switching(session)
        presenter.present(config: configProvider().ui.picker)
    }

    private func ensureHUDVisible(_ session: inout SwitchSession, config: CenterdConfig) {
        session.hudDelayWorkItem?.cancel()
        session.hudDelayWorkItem = nil
        if !session.hudVisible {
            session.hudVisible = true
            presenter.present(config: config.ui.picker)
        }
    }

    private func cycleSelection(_ session: inout SwitchSession, delta: Int) {
        guard !session.filteredWindows.isEmpty else { return }
        session.selection = wrappedIndex(session.selection + delta, count: session.filteredWindows.count)
        viewModel.selection = session.selection
    }

    private func applyFilterAndSync(
        _ session: inout SwitchSession,
        config: CenterdConfig,
        preserveSelectionIndex: Bool = false
    ) {
        session.filteredWindows = WindowFilter.filter(session.allWindows, query: session.filterQuery)
        if session.filteredWindows.isEmpty {
            session.selection = 0
        } else if preserveSelectionIndex {
            session.selection = min(session.selection, session.filteredWindows.count - 1)
        } else {
            session.selection = 0
        }
        syncViewModel(from: session, config: config)
        if session.hudVisible {
            presenter.refreshLayout(config: config.ui.picker)
        }
    }

    private func syncViewModel(from session: SwitchSession, config: CenterdConfig) {
        viewModel.appName = session.app.localizedName.isEmpty ? session.binding.displayName : session.app.localizedName
        viewModel.appIcon = workspace.icon(forBundleId: session.binding.bundleId, pid: session.app.pid)
        viewModel.totalWindowCount = session.allWindows.count
        viewModel.filterQuery = session.filterQuery
        viewModel.isFilterPinned = session.isFilterPinned
        viewModel.pickerConfig = config.ui.picker
        viewModel.items = session.filteredWindows.map { window in
            SwitcherRowItem(
                id: window.id,
                title: window.title,
                isCurrentWindow: window.id == session.currentWindowId,
                isMinimized: window.isMinimized
            )
        }
        viewModel.selection = session.selection
    }

    private func commitCurrentSelection(_ session: SwitchSession) {
        session.hudDelayWorkItem?.cancel()
        if session.hudVisible {
            presenter.dismiss()
        }
        let config = configProvider()
        if session.filteredWindows.indices.contains(session.selection) {
            commitWindow(session.filteredWindows[session.selection], config: config)
        }
        state = .idle
    }

    private func commitWindow(_ window: AppWindow, config: CenterdConfig) {
        windowRegistry.recordFocus(pid: window.pid, wid: window.id)
        windowActivator.activate(window, centerMouse: config.general.centerMouseCursor)
    }

    private func wrappedIndex(_ raw: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let mod = raw % count
        return mod >= 0 ? mod : mod + count
    }
}
