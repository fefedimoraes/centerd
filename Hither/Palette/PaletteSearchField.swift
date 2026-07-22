import AppKit
import SwiftUI

/// A search field that intercepts ↑/↓/⏎/Esc via the field-editor command selector (not SwiftUI's
/// `.onKeyPress`, which a single-line field fights for cursor movement). Ordinary characters edit
/// normally; the arrows/enter/escape drive the palette. Becomes first responder on appear.
struct PaletteSearchField: NSViewRepresentable {

    @Binding var text: String
    var fontSize: CGFloat = 18
    /// Whether the field grabs first responder on appear. The live palette wants this; the settings
    /// Appearance preview must NOT (it would steal focus + capture keystrokes inside the Settings
    /// window, blinking a caret in the tiny scaled-down preview).
    var autoFocus: Bool = true
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "Search windows…"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: .regular)
        field.delegate = context.coordinator
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        // Focus on the next runloop tick, once the panel is key. Skipped in the settings preview so it
        // never steals first responder from the Settings window.
        if autoFocus {
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let parent: PaletteSearchField
        init(_ parent: PaletteSearchField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onCommit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default: return false
            }
        }
    }
}
