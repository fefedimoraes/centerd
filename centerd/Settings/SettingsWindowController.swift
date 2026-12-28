import AppKit
import SwiftUI

/// Self-owned Settings window controller for reliable presentation in an `LSUIElement` app.
@MainActor
public final class SettingsWindowController: NSWindowController {

    private let onRecordingChanged: (Bool) -> Void

    public init(
        settingsStore: SettingsStore,
        permissionManager: PermissionManager,
        workspace: Workspace,
        onRecordingChanged: @escaping (Bool) -> Void,
        onOpenOnboarding: @escaping () -> Void
    ) {
        self.onRecordingChanged = onRecordingChanged

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "centerd Settings"
        window.minSize = NSSize(width: 580, height: 480)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("CenterdSettingsWindow")

        super.init(window: window)

        let rootView = SettingsView(
            settingsStore: settingsStore,
            permissionManager: permissionManager,
            workspace: workspace,
            onRecordingChanged: onRecordingChanged,
            onOpenOnboarding: onOpenOnboarding
        )
        window.contentView = NSHostingView(rootView: rootView)
        if !window.setFrameUsingName("CenterdSettingsWindow") {
            window.center()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func present() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public override func close() {
        onRecordingChanged(false)
        super.close()
    }
}
