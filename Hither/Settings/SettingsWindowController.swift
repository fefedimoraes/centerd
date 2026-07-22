import Cocoa
import SwiftUI

/// Owns the settings window directly, hosting `SettingsView` in a normal titled window.
///
/// The SwiftUI `Settings` scene + `showSettingsWindow:` selector is unreliable for accessory
/// (`LSUIElement`) apps — on several macOS versions it silently does nothing because there is no
/// app menu or key window to receive the action. Managing our own window (as with onboarding)
/// makes "Settings…" always work.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    /// True until the first show and again after every close. Gates the "rebuild to Home" so it fires
    /// only on a genuinely fresh open — NOT on a re-click while the window is merely minimized or the
    /// app is hidden (`isVisible` is false in both, so it can't distinguish them; this flag can).
    private var wasClosed = true

    func show() {
        if window == nil {
            // A plain titled window with NO NSToolbar. The earlier title-resize bug was NOT
            // navigationTitle — it was the toolbar: installing `window.toolbar` on macOS 26 makes the
            // window render its title in a unified toolbar band as a scroll-driven large title that
            // collapses on scroll / pane switches. The per-pane "Add" actions live in the in-content
            // `PaneHeader`, so no toolbar bridge is needed.
            let window = NSWindow(
                // Open comfortably large on first launch: enough for the sidebar + a roomy pane (the
                // theme gallery gets ~5 columns and the preview + several rows fit without cramping).
                contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            // The HIG "<App Name> Settings" convention — titleVisibility is hidden, but the title
            // still surfaces in the Window menu / Mission Control / VoiceOver.
            window.title = "Hither Settings"
            // Transparent titlebar + full-size content so the sidebar's vibrant material flows up under
            // the titlebar (Finder/Xcode style) instead of butting an opaque band with a hard seam. No
            // toolbar / navigationTitle, so the macOS-26 scroll-collapsing large title can't recur.
            // titleVisibility hides only the drawn text — window.title stays for the Window menu /
            // Mission Control / VoiceOver.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 780, height: 560)
            // Show on whatever Space is currently active, and close without any Space jump — the normal
            // accessory-app behavior (no activation-policy toggling / Dock-icon dance).
            window.collectionBehavior = [.moveToActiveSpace]
            // Persist the user's resize/position across relaunches; center only on the very first
            // run, when no saved frame exists yet.
            if !window.setFrameUsingName("hither.settings") {
                window.center()
            }
            window.setFrameAutosaveName("hither.settings")
            window.delegate = self
            self.window = window
        }

        // Rebuild the SwiftUI tree only on a genuinely fresh open (first show, or after an actual
        // close) so Settings returns to Home with original scroll/state — the window + hosting view are
        // reused, so SwiftUI @State would otherwise persist the last pane. A minimize or Cmd-H re-click
        // must PRESERVE any in-progress edit, so gate on `wasClosed` (set in windowWillClose), not on
        // `isVisible` (which is also false while minimized/hidden). Window frame/position is preserved.
        if wasClosed {
            window?.contentView = NSHostingView(rootView: SettingsView())
            wasClosed = false
        }

        NSApp.activate(ignoringOtherApps: true)
        // Restore a Dock-minimized window explicitly (makeKeyAndOrderFront doesn't deminiaturize).
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Mark closed so the NEXT open rebuilds to Home (a minimize/hide never sets this).
        wasClosed = true
    }

}
