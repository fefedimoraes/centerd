import AppKit

/// Pure AppKit entry point for `centerd`.
///
/// Avoids SwiftUI's `App` + `Settings { EmptyView() }` wrapper so macOS never instantiates a
/// phantom empty SwiftUI settings window when `⌘,` is pressed; all windows and the main menu
/// are owned directly by `AppDelegate`.
@main
enum CenterdMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
