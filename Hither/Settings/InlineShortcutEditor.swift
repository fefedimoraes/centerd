import Cocoa
import Combine
import SwiftUI

/// Drives one inline shortcut capture: arms an `NSEvent` local monitor, captures the next chord, and
/// suspends the global tap while active. This is the SwiftUI-side twin of `RecorderButton`'s capture
/// logic — same rules (≥1 modifier required, Escape cancels, single main key) — but with no NSButton,
/// so the resting UI can render the canonical separated `KeyCapView` caps instead of a single-glyph
/// title string.
@MainActor
final class ShortcutCapture: ObservableObject {

    @Published private(set) var isRecording = false
    /// Live prompt shown while recording ("Type shortcut…" or the "add a modifier" nudge).
    @Published private(set) var hint = "Type shortcut… (⎋ to cancel)"

    private var monitor: Any?
    private var onCapture: (([String]) -> Void)?

    /// The one capture that may be armed at a time. `ShortcutRecording.isActive` is a single global
    /// flag, and each row owns its own capture, so without this two rows could arm two monitors and
    /// the first to finish would clear the flag out from under the other. Starting a capture cancels
    /// any other in-progress one, guaranteeing exactly one owner of the monitor and the flag.
    private static weak var active: ShortcutCapture?

    func start(onCapture: @escaping ([String]) -> Void) {
        guard !isRecording else { return }
        ShortcutCapture.active?.cancel()
        ShortcutCapture.active = self
        self.onCapture = onCapture
        isRecording = true
        hint = "Type shortcut… (⎋ to cancel)"
        ShortcutRecording.isActive = true  // suspend the global tap (same contract as RecorderButton)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) {
            [weak self] event in
            guard let self, self.isRecording else { return event }

            if event.type == .flagsChanged { return nil }  // swallow bare modifier presses

            if event.keyCode == 53 {  // Escape cancels, keeps the current binding
                self.cancel()
                return nil
            }

            // Determine the main-key token: a named non-printable key by hardware keyCode (F1–F20,
            // Tab, Return, arrows, Home/End/Page, Delete, Space, …) stores a clean readable token;
            // otherwise fall back to the single typed character for ordinary printable keys.
            let keyToken: String
            if let named = NamedKey.token(forKeyCode: Int64(event.keyCode)) {
                keyToken = named
            } else if let characters = event.charactersIgnoringModifiers?.lowercased(),
                characters.count == 1, let key = characters.first
            {
                keyToken = String(key)
            } else {
                return nil  // no representable key; keep recording
            }

            let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
            guard !modifiers.isEmpty else {
                self.hint = "Add a modifier: ⌃ ⌥ ⇧ ⌘"  // a modifier-less binding would hijack the key
                return nil  // keep recording
            }

            let captured = ParsedShortcut.tokens(modifiers: modifiers, key: keyToken)
            let commit = self.onCapture
            self.stop()
            commit?(captured)
            return nil  // swallow so the chord doesn't leak into the settings UI
        }
    }

    func cancel() { stop() }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onCapture = nil
        isRecording = false
        // Only resume the global tap if THIS capture owns it. A recording capture is always the one
        // `active` points to, so the normal commit/escape paths still reset the flag — but an idle
        // sibling editor being torn down (e.g. scrolled out of the List) must not clear the flag out
        // from under another row that is actively recording, or the tap would resume and eat its chord.
        if ShortcutCapture.active === self {
            ShortcutCapture.active = nil
            ShortcutRecording.isActive = false
        }
    }
}

/// The single inline shortcut control shared by the Applications and Desktops rows (and the editor
/// sheet). At rest it shows separated `KeyCapView` caps (or a "Set Shortcut" link when empty); one
/// click arms capture and shows a "Type shortcut…" prompt; on capture it collapses back to caps. This
/// gives both tabs identical one-click, separated-keycap editing and replaces the old NSButton
/// recorder (whose title could only be a single glyph string).
struct InlineShortcutEditor: View {

    @Binding var tokens: [String]
    var isEnabled: Bool = true
    /// The resting affordance shown when there is no shortcut yet.
    var emptyLabel: String = "Set Shortcut"

    @StateObject private var capture = ShortcutCapture()

    var body: some View {
        Group {
            if capture.isRecording {
                recordingPill
            } else if !tokens.isEmpty {
                Button {
                    capture.start { tokens = $0 }
                } label: {
                    KeyCapView(tokens: tokens, isEnabled: isEnabled)
                }
                .buttonStyle(.plain)
                .help("Click to change this shortcut")
            } else {
                Button(emptyLabel) { capture.start { tokens = $0 } }
                    .buttonStyle(.link)
                    .font(.callout)
                    .help("Record a shortcut")
            }
        }
        // Never leave the global tap suspended if the row scrolls away or the pane changes mid-record.
        .onDisappear { capture.cancel() }
        // A local monitor only fires while our app is active, so if the user Cmd-Tabs (or clicks)
        // away mid-record, the chord would never arrive and `ShortcutRecording.isActive` would stay
        // true forever — suspending EVERY app/desktop shortcut system-wide. Cancel on resign so the
        // global tap is always restored.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) {
            _ in capture.cancel()
        }
    }

    private var recordingPill: some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            Image(systemName: "record.circle").foregroundStyle(.red)
            Text(capture.hint)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xxs)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm, style: .continuous)
                .fill(DesignSystem.Colors.accentFill)
        )
        .contentShape(Rectangle())
        .onTapGesture { capture.cancel() }  // click again to cancel
        .help("Type a shortcut, or press ⎋ to cancel")
    }
}
