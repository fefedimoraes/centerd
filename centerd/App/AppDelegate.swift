import AppKit
import os

/// Coordinates service lifecycles: config store, permissions, window registry, global shortcut tap,
/// switcher HUD, onboarding flow, Settings window, and menu bar item.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let workspace = SystemWorkspace()
    private let configStore = TOMLConfigStore()
    private let launchAtLogin = SystemLaunchAtLoginService()
    private lazy var settingsStore = SettingsStore(configStore: configStore, launchAtLogin: launchAtLogin)

    private let windowRegistry = WindowRegistry()
    private let windowActivator = SystemWindowActivator()
    private let switcherViewModel = SwitcherViewModel()
    private lazy var switcherPanel = SwitcherPanel(viewModel: switcherViewModel)
    private lazy var switcherController = SwitcherController(
        workspace: workspace,
        windowRegistry: windowRegistry,
        windowActivator: windowActivator,
        configProvider: { [weak self] in self?.settingsStore.config ?? .default },
        shortcutsProvider: { [weak self] in self?.settingsStore.activeShortcutBindings() ?? [:] },
        viewModel: switcherViewModel,
        presenter: switcherPanel
    )

    private lazy var shortcutTap = SystemShortcutTap(delegate: switcherController)
    private lazy var permissionManager = PermissionManager { [weak self] in
        self?.shortcutTap.start() ?? false
    }

    private var statusBarController: StatusBarController?
    private var onboardingController: OnboardingWindowController?
    private var settingsController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Avoid launching UI, status items, or event taps when hosted by XCTest.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }

        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        Log.app.info("centerd launching (config: \(self.settingsStore.configFileURL.path, privacy: .private))")

        settingsStore.onConfigApplied = { [weak self] config in
            self?.applyConfig(config)
        }
        applyConfig(settingsStore.config)

        permissionManager.onReadyStateChanged = { [weak self] ready in
            self?.handlePermissionReadyChanged(ready)
        }

        statusBarController = StatusBarController(
            permissionManager: permissionManager,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onOpenOnboarding: { [weak self] in self?.openOnboarding() },
            onOpenConfig: { [weak self] in
                guard let self else { return }
                self.workspace.openInTextEditor(self.settingsStore.configFileURL)
            },
            onReloadConfig: { [weak self] in self?.settingsStore.reloadFromDisk() },
            onQuit: { NSApp.terminate(nil) }
        )

        permissionManager.startMonitoring()

        if permissionManager.isReady {
            windowRegistry.start()
            statusBarController?.updateIcon()
        } else {
            openOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionManager.stopMonitoring()
        shortcutTap.stop()
        windowRegistry.stop()
        configStore.stopWatching()
    }

    // MARK: - Runtime wiring

    private func applyConfig(_ config: CenterdConfig) {
        let bindings = settingsStore.activeShortcutBindings()
        shortcutTap.update(shortcuts: bindings)
        windowRegistry.setTrackedBundleIds(settingsStore.trackedBundleIds())
        Log.app.debug("Applied configuration: \(bindings.count) active shortcut(s)")
    }

    private func handlePermissionReadyChanged(_ ready: Bool) {
        statusBarController?.updateIcon()
        if ready {
            windowRegistry.setTrackedBundleIds(settingsStore.trackedBundleIds())
            windowRegistry.start()
            Log.app.info("Permissions ready; WindowRegistry and ShortcutTap active")
        } else {
            switcherController.cancelSession()
            shortcutTap.stop()
            windowRegistry.stop()
        }
    }

    // MARK: - Main menu & windows

    /// Installs a minimal main menu so `⌘,`, `⌘W`, `⌘Q`, and standard text-editing shortcuts
    /// (`⌘C`, `⌘V`, `⌘X`, `⌘A`, `⌘Z`) work reliably whenever a `centerd` window is focused.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide centerd", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthersItem = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.option, .command]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit centerd", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.shift, .command]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                settingsStore: settingsStore,
                permissionManager: permissionManager,
                workspace: workspace,
                onRecordingChanged: { [weak self] recording in
                    self?.shortcutTap.isSuspended = recording
                },
                onOpenOnboarding: { [weak self] in
                    self?.openOnboarding()
                }
            )
        }
        settingsStore.refreshLaunchAtLoginStatus()
        settingsController?.present()
    }

    private func openOnboarding() {
        if onboardingController == nil {
            onboardingController = OnboardingWindowController(
                permissionManager: permissionManager,
                onOpenSettings: { [weak self] in
                    self?.openSettings()
                }
            )
        }
        onboardingController?.present()
    }
}
