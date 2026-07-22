import Cocoa

/// Set while a shortcut is being captured (see `InlineShortcutEditor`). The global event tap checks
/// this and passes every keystroke through (matching nothing, swallowing nothing) while it's true —
/// otherwise the tap would intercept an already-bound chord (e.g. ⌃⌘8) and fire its action (switch
/// desktops / apps) instead of letting the recorder capture it. Main-actor only.
@MainActor
enum ShortcutRecording {
    static var isActive = false
}
