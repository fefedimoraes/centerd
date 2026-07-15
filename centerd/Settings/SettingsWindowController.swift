import Cocoa
import SwiftUI

/// Owns the settings window directly, hosting `SettingsView` in a normal titled window.
///
/// The SwiftUI `Settings` scene + `showSettingsWindow:` selector is unreliable for accessory
/// (`LSUIElement`) apps — on several macOS versions it silently does nothing because there is no
/// app menu or key window to receive the action. Managing our own window (as with onboarding)
/// makes "Settings…" always work.
@MainActor
final class SettingsWindowController {

    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: hosting)
            window.title = "centerd Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

}
