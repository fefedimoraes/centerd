import Cocoa
import SwiftUI

/// Owns the first-run onboarding window (an ordinary titled window hosting `OnboardingView`).
///
/// Because `Hither` is an accessory app with no Dock icon, showing a window requires temporarily
/// activating the process so the window can come to the front and accept input.
@MainActor
final class OnboardingController {

    let viewModel = OnboardingViewModel()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            // A fixed-size titled window hosting the SwiftUI view directly, sized ONCE from its fitting
            // size — NOT `NSWindow(contentViewController: NSHostingController)`, whose continuous
            // content-size auto-negotiation can loop the window's update-constraints pass to the point
            // AppKit throws ("more Update Constraints passes than there are views"). This mirrors the
            // fix already applied to the settings window.
            let hosting = NSHostingView(rootView: OnboardingView(model: viewModel))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to Hither"
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.setContentSize(hosting.fittingSize)
            // Show on the current Space (normal accessory-app behavior; no activation-policy dance).
            window.collectionBehavior = [.moveToActiveSpace]
            window.center()
            self.window = window
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

}
