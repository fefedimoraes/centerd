import Cocoa
import SwiftUI

/// A button that records a keyboard chord. Clicking it arms a local event monitor that captures the
/// next key-down (including ⌘-based combos) and reports the corresponding config tokens. Escape
/// cancels. Because it uses a local monitor rather than the responder chain, it reliably captures
/// modifier combinations the responder chain would otherwise consume.
final class RecorderButton: NSButton {

    var onCapture: (([String]) -> Void)?

    var tokens: [String] = [] {
        didSet { if !isRecording { updateTitle() } }
    }

    private var isRecording = false {
        didSet { updateTitle() }
    }

    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(handleClick)
        setAccessibilityLabel("Keyboard shortcut recorder")
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleClick() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) {
            [weak self] event in
            guard let self, self.isRecording else { return event }

            if event.type == .flagsChanged {
                return nil  // swallow bare modifier presses while recording
            }

            // Escape cancels without changing the current binding.
            if event.keyCode == 53 {
                self.stopRecording()
                return nil
            }

            guard let characters = event.charactersIgnoringModifiers?.lowercased(),
                characters.count == 1, let key = characters.first
            else {
                return nil  // ignore keys with no single-character representation; keep recording
            }

            let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !modifiers.isEmpty else {
                // A modifier-less binding would hijack that key globally; require at least one.
                self.title = "Add a modifier: ⌃ ⌥ ⇧ ⌘"
                return nil  // keep recording
            }

            let captured = ParsedShortcut.tokens(modifiers: modifiers, key: String(key))
            self.tokens = captured
            self.stopRecording()
            self.onCapture?(captured)
            return nil  // swallow so the key does not leak to the settings UI
        }
        updateTitle()
    }

    func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isRecording = false
    }

    private func updateTitle() {
        if isRecording {
            title = "Type shortcut… (⎋ to cancel)"
        } else {
            title = ParsedShortcut.displayString(for: tokens) ?? "Click to record"
        }
    }

}

/// SwiftUI wrapper around `RecorderButton`, bound to the shortcut tokens it edits.
struct ShortcutRecorder: NSViewRepresentable {

    @Binding var tokens: [String]

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.tokens = tokens
        button.onCapture = { captured in tokens = captured }
        return button
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.tokens = tokens
    }

    static func dismantleNSView(_ button: RecorderButton, coordinator: ()) {
        button.stopRecording()
    }

}
