import AppKit
import CoreGraphics
import XCTest

@testable import centerd

@MainActor
final class SwitcherControllerTests: XCTestCase {

    private var workspace: MockWorkspace!
    private var registry: MockWindowRegistry!
    private var activator: MockWindowActivator!
    private var presenter: MockSwitcherPresenter!
    private var viewModel: SwitcherViewModel!
    private var config: CenterdConfig!
    private var bindingsMap: [ParsedShortcut: ShortcutBinding]!
    private var controller: SwitcherController!

    override func setUp() {
        workspace = MockWorkspace()
        registry = MockWindowRegistry()
        activator = MockWindowActivator()
        presenter = MockSwitcherPresenter()
        viewModel = SwitcherViewModel()
        config = CenterdConfig.default
        config.ui.picker.showDelayMs = 0
        bindingsMap = [:]

        controller = SwitcherController(
            workspace: workspace,
            windowRegistry: registry,
            windowActivator: activator,
            configProvider: { [unowned self] in self.config },
            shortcutsProvider: { [unowned self] in self.bindingsMap },
            viewModel: viewModel,
            presenter: presenter
        )
    }

    func testLaunchesNonRunningAppWhenConfigured() {
        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)

        XCTAssertEqual(workspace.launchedBundleIds, ["com.google.Chrome"])
        XCTAssertFalse(controller.isSessionActive)
        XCTAssertFalse(presenter.isVisible)
    }

    func testSingleWindowActivatesDirectlyWithoutShowingHUD() {
        let app = RunningApp(pid: 42, bundleId: "com.google.Chrome", localizedName: "Google Chrome", isActive: false)
        workspace.appsByBundle["com.google.Chrome"] = app
        registry.windowsByPid[42] = [AppWindow(id: 10, pid: 42, title: "Only Window")]

        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)

        XCTAssertEqual(activator.activatedIds, [10])
        XCTAssertEqual(registry.recordedFocusIds, [10])
        XCTAssertFalse(presenter.isVisible)
        XCTAssertFalse(controller.isSessionActive)
    }

    func testMultiWindowSelectsSecondWhenActiveAndSupportsForwardAndShiftReverseCycle() {
        let app = RunningApp(pid: 42, bundleId: "com.google.Chrome", localizedName: "Google Chrome", isActive: true)
        workspace.appsByBundle["com.google.Chrome"] = app
        registry.windowsByPid[42] = [
            AppWindow(id: 1, pid: 42, title: "Most Recent"),
            AppWindow(id: 2, pid: 42, title: "Second Recent"),
            AppWindow(id: 3, pid: 42, title: "Oldest"),
        ]
        registry.focusedByPid[42] = 1

        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)

        XCTAssertTrue(presenter.isVisible)
        XCTAssertEqual(viewModel.selection, 1)
        XCTAssertTrue(viewModel.items[0].isCurrentWindow)

        // Forward cycle wraps 1 -> 2 -> 0
        XCTAssertTrue(controller.handleSessionKeyDown(key: "b", filterText: "b", modifiers: [.control]))
        XCTAssertEqual(viewModel.selection, 2)
        XCTAssertTrue(controller.handleSessionKeyDown(key: "b", filterText: "b", modifiers: [.control]))
        XCTAssertEqual(viewModel.selection, 0)

        // Shift reverse cycle wraps 0 -> 2
        XCTAssertTrue(controller.handleSessionKeyDown(key: "b", filterText: "b", modifiers: [.control, .shift]))
        XCTAssertEqual(viewModel.selection, 2)

        // Modifier release commits selected window (id 3)
        controller.modifiersChanged([])
        XCTAssertEqual(activator.activatedIds, [3])
        XCTAssertFalse(presenter.isVisible)
        XCTAssertFalse(controller.isSessionActive)
    }

    func testQuickTapSkipsHUDWhenReleasedBeforeShowDelay() {
        config.ui.picker.showDelayMs = 200
        let app = RunningApp(pid: 42, bundleId: "com.google.Chrome", localizedName: "Google Chrome", isActive: true)
        workspace.appsByBundle["com.google.Chrome"] = app
        registry.windowsByPid[42] = [
            AppWindow(id: 1, pid: 42, title: "First"),
            AppWindow(id: 2, pid: 42, title: "Second"),
        ]

        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)

        // HUD has not appeared yet because delay hasn't elapsed.
        XCTAssertFalse(presenter.isVisible)
        XCTAssertTrue(controller.isSessionActive)

        // Quick release commits index 1 without ever showing HUD.
        controller.modifiersChanged([])
        XCTAssertEqual(presenter.presentCount, 0)
        XCTAssertEqual(activator.activatedIds, [2])
        XCTAssertFalse(controller.isSessionActive)
    }

    func testPinnedFilterModeIgnoresModifierReleaseAndFiltersSafelyIncludingActionLetters() {
        let app = RunningApp(pid: 42, bundleId: "com.google.Chrome", localizedName: "Google Chrome", isActive: false)
        workspace.appsByBundle["com.google.Chrome"] = app
        registry.windowsByPid[42] = [
            AppWindow(id: 1, pid: 42, title: "Inbox – Mail"),
            AppWindow(id: 2, pid: 42, title: "Window Server Docs"),
            AppWindow(id: 3, pid: 42, title: "Music Player"),
        ]

        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)

        // Press `/` to pin filter mode, then release modifiers — session must stay open!
        _ = controller.handleSessionKeyDown(key: "/", filterText: "/", modifiers: [.control])
        XCTAssertTrue(viewModel.isFilterPinned)

        controller.modifiersChanged([])
        XCTAssertTrue(controller.isSessionActive)
        XCTAssertTrue(activator.activatedIds.isEmpty)

        // Typing 'w' (normally the Close action key!) filters for "window" instead of closing.
        _ = controller.handleSessionKeyDown(key: "w", filterText: "w", modifiers: [])
        _ = controller.handleSessionKeyDown(key: "i", filterText: "i", modifiers: [])
        _ = controller.handleSessionKeyDown(key: "n", filterText: "n", modifiers: [])

        XCTAssertEqual(viewModel.filterQuery, "win")
        XCTAssertEqual(viewModel.items.map(\.id), [2])

        // Return commits the filtered match.
        _ = controller.handleSessionKeyDown(key: "return", filterText: nil, modifiers: [])
        XCTAssertEqual(activator.activatedIds, [2])
        XCTAssertFalse(controller.isSessionActive)
    }

    func testInSwitcherCloseMinimizeAndQuitActions() {
        let app = RunningApp(pid: 42, bundleId: "com.google.Chrome", localizedName: "Google Chrome", isActive: false)
        workspace.appsByBundle["com.google.Chrome"] = app
        registry.windowsByPid[42] = [
            AppWindow(id: 1, pid: 42, title: "One"),
            AppWindow(id: 2, pid: 42, title: "Two"),
            AppWindow(id: 3, pid: 42, title: "Three"),
        ]

        let binding = makeBinding(name: "Chrome", bundleId: "com.google.Chrome", tokens: ["control", "b"])
        controller.shortcutTriggered(binding)
        XCTAssertEqual(viewModel.selection, 0)

        // Close selected window ('w')
        _ = controller.handleSessionKeyDown(key: "w", filterText: "w", modifiers: [.control])
        XCTAssertEqual(registry.removedWindowIds, [1])
        XCTAssertEqual(viewModel.items.map(\.id), [2, 3])

        // Minimize selected window ('m')
        _ = controller.handleSessionKeyDown(key: "m", filterText: "m", modifiers: [.control])
        XCTAssertEqual(registry.minimizedWindowIds, [2])
        XCTAssertTrue(viewModel.items[0].isMinimized)

        // Quit app ('q')
        _ = controller.handleSessionKeyDown(key: "q", filterText: "q", modifiers: [.control])
        XCTAssertEqual(workspace.terminatedPids, [42])
        XCTAssertFalse(controller.isSessionActive)
        XCTAssertFalse(presenter.isVisible)
    }

    private func makeBinding(name: String, bundleId: String, tokens: [String]) -> ShortcutBinding {
        let shortcut = ParsedShortcut(tokens: tokens)!
        let binding = ShortcutBinding(displayName: name, bundleId: bundleId, shortcut: shortcut)
        bindingsMap[shortcut] = binding
        return binding
    }
}

// MARK: - Test Doubles

@MainActor
private final class MockWorkspace: Workspace {
    var appsByBundle: [String: RunningApp] = [:]
    var launchedBundleIds: [String] = []
    var activatedPids: [pid_t] = []
    var terminatedPids: [pid_t] = []

    func runningRegularApplications() -> [RunningApp] { Array(appsByBundle.values) }
    func runningApplication(bundleId: String) -> RunningApp? { appsByBundle[bundleId] }
    func frontmostApplicationPid() -> pid_t? { appsByBundle.values.first(where: \.isActive)?.pid }
    func icon(forBundleId bundleId: String, pid: pid_t?) -> NSImage? { nil }
    func launchApplication(bundleId: String) { launchedBundleIds.append(bundleId) }

    func activateApplication(pid: pid_t) -> Bool {
        activatedPids.append(pid)
        return true
    }

    func terminateApplication(pid: pid_t) -> Bool {
        terminatedPids.append(pid)
        return true
    }

    func openInTextEditor(_ fileURL: URL) {}
    func revealInFinder(_ fileURL: URL) {}
}

@MainActor
private final class MockWindowRegistry: WindowRegistryProtocol {
    var windowsByPid: [pid_t: [AppWindow]] = [:]
    var focusedByPid: [pid_t: CGWindowID] = [:]
    var recordedFocusIds: [CGWindowID] = []
    var removedWindowIds: [CGWindowID] = []
    var minimizedWindowIds: [CGWindowID] = []

    func cachedWindows(forPid pid: pid_t, includeMinimized: Bool) -> [AppWindow]? {
        return windowsByPid[pid]?.filter { includeMinimized || !$0.isMinimized }
    }

    func discoverWindowsAsync(pid: pid_t, includeMinimized: Bool, completion: @escaping ([AppWindow]) -> Void) {
        completion(cachedWindows(forPid: pid, includeMinimized: includeMinimized) ?? [])
    }

    func focusedWindowId(forPid pid: pid_t) -> CGWindowID? { focusedByPid[pid] }

    func recordFocus(pid: pid_t, wid: CGWindowID) {
        recordedFocusIds.append(wid)
        focusedByPid[pid] = wid
    }

    func optimisticallyRemoveWindow(pid: pid_t, wid: CGWindowID) {
        removedWindowIds.append(wid)
        windowsByPid[pid]?.removeAll { $0.id == wid }
    }

    func optimisticallySetMinimized(pid: pid_t, wid: CGWindowID, minimized: Bool) {
        minimizedWindowIds.append(wid)
    }
}

@MainActor
private final class MockWindowActivator: WindowActivating {
    var activatedIds: [CGWindowID] = []

    func activate(_ window: AppWindow, centerMouse: Bool) {
        activatedIds.append(window.id)
    }
}

@MainActor
private final class MockSwitcherPresenter: SwitcherPresenting {
    var isVisible = false
    var presentCount = 0
    var refreshCount = 0

    func present(config: PickerUIConfig) {
        isVisible = true
        presentCount += 1
    }

    func refreshLayout(config: PickerUIConfig) {
        refreshCount += 1
    }

    func dismiss() {
        isVisible = false
    }
}
