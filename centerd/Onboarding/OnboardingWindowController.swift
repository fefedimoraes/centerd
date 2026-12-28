import AppKit
import SwiftUI

/// Self-owned window controller presenting the first-run permissions onboarding flow.
/// Uses an explicit `NSWindow` so presentation works reliably for an `LSUIElement` accessory app.
@MainActor
public final class OnboardingWindowController: NSWindowController {

    private let permissionManager: PermissionManager
    private let onOpenSettings: () -> Void

    public init(permissionManager: PermissionManager, onOpenSettings: @escaping () -> Void) {
        self.permissionManager = permissionManager
        self.onOpenSettings = onOpenSettings

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "centerd Setup"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        let rootView = OnboardingView(
            permissionManager: permissionManager,
            onOpenSettings: onOpenSettings,
            onDismiss: { [weak self] in
                self?.close()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        window.contentView = hostingView
        window.setContentSize(hostingView.fittingSize)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func present() {
        guard let window else { return }
        if let hosting = window.contentView {
            window.setContentSize(hosting.fittingSize)
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
