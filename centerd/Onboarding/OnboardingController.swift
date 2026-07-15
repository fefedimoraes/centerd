import Cocoa
import SwiftUI

/// Owns the first-run onboarding window (an ordinary titled window hosting `OnboardingView`).
///
/// Because `centerd` is an accessory app with no Dock icon, showing a window requires temporarily
/// activating the process so the window can come to the front and accept input.
@MainActor
final class OnboardingController {

    let viewModel = OnboardingViewModel()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: OnboardingView(model: viewModel))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Welcome to centerd"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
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
