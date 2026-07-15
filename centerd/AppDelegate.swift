import Cocoa
import SwiftUI

/// Owns every service and the agent lifecycle: installs the status-bar item, wires the config
/// store to the shortcut tap, drives the first-run onboarding + permission flow, and arms the tap
/// as soon as the required permissions are granted (no relaunch needed).
///
/// Explicitly `@MainActor` so the app builds on toolchains that do not default to main-actor
/// isolation (e.g. older Xcode on CI), where the lazy services below would otherwise be
/// nonisolated and unable to construct the main-actor-isolated `SwitcherController`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let workspace: Workspace = SystemWorkspace()
    private let accessibility: Accessibility = SystemAccessibility()
    private let permissions: Permissions = SystemPermissions()
    private lazy var windowFinder: WindowFinder = SystemWindowFinder(accessibility: accessibility)
    private let settings = SettingsStore.shared
    private var configStore: ConfigStore { settings.configStore }
    private lazy var controller = SwitcherController(
        workspace: workspace, windowFinder: windowFinder, configStore: configStore)
    private lazy var tap: ShortcutTap = SystemShortcutTap(delegate: controller)

    private let onboarding = OnboardingController()
    private let settingsWindow = SettingsWindowController()

    private var statusItem: NSStatusItem?
    private var pollTimer: Timer?
    private var tapArmed = false
    private var lastRenderedPermitted: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        wireOnboarding()
        setupStatusItem()

        // SettingsStore has already created (if missing), loaded, and begun watching the config on
        // init; we just apply the current config and re-apply on any subsequent change.
        settings.onConfigChanged = { [weak self] config in self?.applyConfig(config) }
        applyConfig(settings.config)

        armTapIfPermitted()
        if !permissions.allGranted {
            showOnboarding()
        }
        startPermissionPolling()
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        tap.stop()
        settings.stopWatching()
    }

    // MARK: - Config

    /// Translates the current config into parsed shortcut bindings, hands them to the tap, and
    /// reconciles side effects (launch-at-login, status item).
    private func applyConfig(_ config: Config) {
        var shortcuts = [ParsedShortcut: ShortcutBinding]()
        for (displayName, appConfig) in config.applications {
            guard appConfig.enabled else { continue }
            guard let shortcut = ParsedShortcut(tokens: appConfig.shortcut) else {
                NSLog("centerd: invalid shortcut for \(displayName): \(appConfig.shortcut)")
                continue
            }
            shortcuts[shortcut] = ShortcutBinding(
                displayName: displayName,
                bundleId: appConfig.bundleId,
                shortcut: shortcut
            )
        }
        tap.update(shortcuts: shortcuts)
        LaunchAtLogin.setEnabled(config.options.launchAtLogin)
        updateStatusItem()
    }

    // MARK: - Permissions & tap arming

    private func wireOnboarding() {
        // `request` shows the system prompt (Accessibility) or opens System Settings as needed
        // (Input Monitoring) — no need to also open Settings, which would double up.
        onboarding.viewModel.onGrant = { [weak self] permission in
            self?.permissions.request(permission)
        }
        onboarding.viewModel.onOpenSettings = { [weak self] in self?.openSettings() }
        onboarding.viewModel.onClose = { [weak self] in self?.onboarding.close() }
    }

    /// Arms the event tap once both permissions are present. Idempotent — safe to call repeatedly
    /// as the permission poll observes the user granting access.
    private func armTapIfPermitted() {
        guard permissions.allGranted, !tapArmed else {
            updateStatusItem()
            return
        }
        tapArmed = tap.start()
        updateStatusItem()
    }

    private func startPermissionPolling() {
        refreshPermissionState()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissionState() }
        }
    }

    private func refreshPermissionState() {
        // Only assign when values actually change so the poll doesn't republish the onboarding
        // view (and rebuild the menu) every tick.
        let accessibility = permissions.isGranted(.accessibility)
        let inputMonitoring = permissions.isGranted(.inputMonitoring)
        if onboarding.viewModel.accessibilityGranted != accessibility {
            onboarding.viewModel.accessibilityGranted = accessibility
        }
        if onboarding.viewModel.inputMonitoringGranted != inputMonitoring {
            onboarding.viewModel.inputMonitoringGranted = inputMonitoring
        }
        armTapIfPermitted()
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        updateStatusItem()
    }

    /// Refreshes the menu-bar icon and menu to reflect the current permission state. Rebuilds only
    /// when the permitted state changes, so an open menu isn't torn down by the permission poll.
    private func updateStatusItem() {
        guard let item = statusItem else { return }

        let permitted = permissions.allGranted
        guard permitted != lastRenderedPermitted else { return }
        lastRenderedPermitted = permitted

        let symbol = permitted ? "rectangle.center.inset.filled" : "exclamationmark.triangle.fill"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "centerd")
        item.button?.toolTip =
            permitted ? "centerd" : "centerd needs permissions — click to finish setup"

        let menu = NSMenu()
        if !permitted {
            menu.addItem(makeItem("Grant Permissions…", #selector(showOnboarding)))
            menu.addItem(.separator())
        }
        menu.addItem(makeItem("Settings…", #selector(openSettings), key: ","))
        menu.addItem(makeItem("Open Config File", #selector(openConfigFile)))
        menu.addItem(makeItem("Reload Config", #selector(reloadConfig), key: "r"))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit centerd", #selector(quit), key: "q"))
        item.menu = menu
    }

    private func makeItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    // MARK: - Actions

    @objc private func showOnboarding() {
        refreshPermissionState()
        onboarding.show()
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    @objc private func openConfigFile() {
        // Open in the default *text* editor (`open -t`) rather than the app bound to the .json
        // type (often Xcode), which is rarely what someone wants for a quick config edit.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-t", settings.fileURL.path]
        do {
            try process.run()
        } catch {
            NSWorkspace.shared.open(settings.fileURL)  // fall back to the default handler
        }
    }

    @objc private func reloadConfig() {
        settings.reload()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

}
