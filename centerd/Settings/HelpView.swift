import SwiftUI

/// The Help tab: an in-app guide to how shortcuts work and how to build them (replacing the idea
/// of comments in the JSON config).
struct HelpView: View {

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section(
                    "How it works",
                    "Bind a keyboard shortcut to an app. Press it to jump straight there. If the app has one window, centerd focuses it (and optionally centers your mouse). If it has several, a switcher appears — keep the modifiers held and tap the main key to cycle windows, then release to commit."
                )

                group("Building a shortcut") {
                    bullet("A shortcut is one or more modifiers plus a single main key.")
                    bullet("Modifiers: ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command.")
                    bullet("Main key: any letter (a–z) or digit (0–9). It matches the character your layout produces, so bindings work across keyboard layouts.")
                    bullet("Use the recorder in the Shortcuts tab — just press the combination you want.")
                }

                group("While the switcher is open") {
                    bullet("Tap the main key again to move down the list; hold Shift to move up (when Shift isn't part of the shortcut).")
                    bullet("↑ / ↓ / Tab also cycle the selection.")
                    bullet("Start typing to filter windows by title.")
                    bullet("Press Escape to dismiss without switching.")
                    bullet("Optionally bind keys to close, minimize, or quit the highlighted window (General tab).")
                }

                group("Examples") {
                    example("⌃⇧B", "Google Chrome")
                    example("⌥1", "Terminal")
                    example("⌘⌥S", "Slack")
                }

                group("Tips") {
                    bullet("A quick tap-and-release switches instantly; the switcher only appears if you keep holding — tune the delay in General.")
                    bullet("Fullscreen windows on other desktops are supported: centerd switches Spaces to reach them.")
                    bullet("Everything here is stored in ~/.config/centerd/config.json — edit it by hand if you prefer (Open Config File in the menu).")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 4) { content() }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func example(_ shortcut: String, _ app: String) -> some View {
        HStack(spacing: 10) {
            Text(shortcut)
                .font(.body.monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
            Text("→ \(app)").foregroundStyle(.secondary)
        }
    }

}
