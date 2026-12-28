import AppKit
import SwiftUI

/// Live keyboard shortcut recorder that suspends the global `ShortcutTap` while active so
/// existing bindings can be re-recorded cleanly without triggering the switcher.
struct ShortcutRecorderView: View {

    @Binding var tokens: [String]
    let onRecordingChanged: (Bool) -> Void

    @State private var isRecording = false
    @State private var liveModifiers: ShortcutModifiers = []
    @State private var validationMessage: String?
    @State private var localMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isRecording {
                            Image(systemName: "record.circle.fill")
                                .foregroundStyle(.red)
                            if liveModifiers.isEmpty {
                                Text("Press shortcut… (Esc to cancel)")
                                    .foregroundStyle(.secondary)
                            } else {
                                HStack(spacing: 4) {
                                    ForEach(liveModifiers.symbols, id: \.self) { symbol in
                                        KeycapBadge(text: symbol)
                                    }
                                    Text("…")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if let parsed = ParsedShortcut(tokens: tokens) {
                            HStack(spacing: 4) {
                                ForEach(parsed.displayParts, id: \.self) { part in
                                    KeycapBadge(text: part)
                                }
                            }
                        } else {
                            Text("Click to record shortcut")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minWidth: 200, minHeight: 26, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isRecording ? Color.accentColor : Color.secondary.opacity(0.3),
                                lineWidth: isRecording ? 1.5 : 1
                            )
                    )
                }
                .buttonStyle(.plain)

                if !tokens.isEmpty && !isRecording {
                    Button {
                        tokens = []
                        validationMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear shortcut")
                }
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        liveModifiers = []
        validationMessage = nil
        onRecordingChanged(true)

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handleRecordedEvent(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        if isRecording {
            isRecording = false
            liveModifiers = []
            onRecordingChanged(false)
        }
    }

    private func handleRecordedEvent(_ event: NSEvent) {
        let modifiers = ShortcutModifiers(nsFlags: event.modifierFlags)

        if event.type == .flagsChanged {
            liveModifiers = modifiers
            return
        }

        guard event.type == .keyDown else { return }
        guard let key = KeyboardLayoutMapper.canonicalKey(forKeyCode: event.keyCode) else { return }

        if modifiers.isEmpty && key == "escape" {
            stopRecording()
            return
        }

        if modifiers.isEmpty && key == "delete" {
            tokens = []
            validationMessage = nil
            stopRecording()
            return
        }

        if modifiers.isEmpty {
            validationMessage = "Include at least one modifier key (⌃, ⌥, ⇧, or ⌘)."
            return
        }

        guard let parsed = ParsedShortcut(modifiers: modifiers, key: key) else {
            validationMessage = "Unsupported key combination."
            return
        }

        tokens = parsed.tokens
        validationMessage = nil
        stopRecording()
    }
}

/// Native-looking keycap pill used across the shortcut recorder and binding list.
struct KeycapBadge: View {

    let text: String

    var body: some View {
        Text(text)
            .font(.system(.callout, design: .rounded).weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
    }
}
