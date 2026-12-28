import AppKit

/// Owns the macOS menu bar status item and builds its contextual menu dynamically on open.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {

    private let permissionManager: PermissionManager
    private let onOpenSettings: () -> Void
    private let onOpenOnboarding: () -> Void
    private let onOpenConfig: () -> Void
    private let onReloadConfig: () -> Void
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    init(
        permissionManager: PermissionManager,
        onOpenSettings: @escaping () -> Void,
        onOpenOnboarding: @escaping () -> Void,
        onOpenConfig: @escaping () -> Void,
        onReloadConfig: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.permissionManager = permissionManager
        self.onOpenSettings = onOpenSettings
        self.onOpenOnboarding = onOpenOnboarding
        self.onOpenConfig = onOpenConfig
        self.onReloadConfig = onReloadConfig
        self.onQuit = onQuit
        super.init()
        setupStatusItem()
    }

    func updateIcon() {
        let symbolName =
            permissionManager.isReady
            ? "rectangle.center.inset.filled"
            : "exclamationmark.triangle"
        statusItem?.button?.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: "centerd"
        )
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let statusTitle =
            permissionManager.isReady
            ? "centerd — Active"
            : "centerd — Accessibility Required"
        let statusEntry = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        if !permissionManager.isReady {
            menu.addItem(makeItem(title: "Grant Permissions…", action: #selector(openOnboarding), keyEquivalent: ""))
        }

        menu.addItem(.separator())
        menu.addItem(makeItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(makeItem(title: "Open Config File", action: #selector(openConfig), keyEquivalent: ""))
        menu.addItem(makeItem(title: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r"))

        if permissionManager.isReady {
            menu.addItem(.separator())
            menu.addItem(makeItem(title: "Permissions Setup…", action: #selector(openOnboarding), keyEquivalent: ""))
        }

        menu.addItem(.separator())
        menu.addItem(makeItem(title: "Quit centerd", action: #selector(quit), keyEquivalent: "q"))
    }

    // MARK: - Private helpers

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateIcon()
    }

    private func makeItem(title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    @objc private func openSettings() { onOpenSettings() }
    @objc private func openOnboarding() { onOpenOnboarding() }
    @objc private func openConfig() { onOpenConfig() }
    @objc private func reloadConfig() { onReloadConfig() }
    @objc private func quit() { onQuit() }
}
