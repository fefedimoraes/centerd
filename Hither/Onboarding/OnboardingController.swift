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
            // A fixed-size titled window hosting the SwiftUI view, sized ONCE from its fitting size —
            // NOT `NSWindow(contentViewController: NSHostingController)`, whose continuous content-size
            // auto-negotiation can loop the window's update-constraints pass until AppKit throws ("more
            // Update Constraints passes than there are views").
            //
            // CRITICAL: the hosting view is wrapped in a plain container with pinned Auto Layout
            // constraints (NOT set as `contentView` directly). Onboarding content REFLOWS at runtime —
            // AppDelegate polls permissions every 1.5s and flips `accessibilityGranted`, swapping the
            // "Grant…"/"Granted" row + footer copy. When the NSHostingView is the contentView its
            // autoresizing-mask frame constraints fight the content constraints SwiftUI re-adds on each
            // reflow, re-running the update-constraints pass until it throws. Giving the hosting view an
            // explicit pinned size inside a container removes that negotiation — the same construction
            // SwitcherPanel/PalettePanel use, which never hit this crash.
            let hosting = NSHostingView(rootView: OnboardingView(model: viewModel))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to Hither"
            window.isReleasedWhenClosed = false
            let container = NSView()
            container.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: container.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            window.contentView = container
            window.setContentSize(hosting.fittingSize)
            // Show on the current Space (normal accessory-app behavior; no activation-policy dance);
            // `.fullScreenAuxiliary` lets it appear over a fullscreen app rather than forcing a Space
            // switch — matching the Settings window.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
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
