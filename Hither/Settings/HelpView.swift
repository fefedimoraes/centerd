import AppKit
import SwiftUI

/// The Help pane: an in-app guide to Hither's three switching surfaces and how to build shortcuts.
/// Each topic is a titled card with a tinted SF Symbol matching the sidebar's surface identity, so the
/// guide is scannable; the "Your shortcuts" card reflects the user's LIVE configuration.
struct HelpView: View {

    @ObservedObject var settings: SettingsStore
    private let maxRows = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                card("The three ways to switch", symbol: "square.grid.2x2.fill", tint: .green) {
                    surfaceRow(
                        "macwindow.on.rectangle", .blue, "App Switcher",
                        "Hold a shortcut to jump to an app; cycle its windows while held.")
                    surfaceRow(
                        "rectangle.split.3x1.fill", .purple, "Desktop Switcher",
                        "Jump to a desktop or fullscreen app by its left-to-right position.")
                    surfaceRow(
                        "magnifyingglass", .teal, "Search Switcher",
                        "Open a searchable list of every window and type to find it.")
                }

                yourShortcutsCard

                card("App Switcher", symbol: "macwindow.on.rectangle", tint: .blue) {
                    bullet("Bind a shortcut to an app in the Shortcuts pane, then press it to jump there.")
                    bullet("One window: Hither focuses it (and optionally centers your mouse).")
                    bullet("Several windows: a switcher appears. Keep the modifiers held and tap the main key to cycle; hold Shift to cycle backward.")
                    bullet("↑ / ↓ / Tab also move the selection. Release the modifiers to switch; Escape cancels.")
                }

                card("Search Switcher", symbol: "magnifyingglass", tint: .teal) {
                    bullet("Press its hotkey (default ⌥Space) to open a searchable list of every window across all apps.")
                    bullet("Type to filter, ↑ / ↓ to move, ⏎ to switch, esc to close.")
                    bullet("Tune what it searches, how it's ordered, and which apps to exclude in Search Switcher › Behavior.")
                }

                card("Desktop Switcher", symbol: "rectangle.split.3x1.fill", tint: .purple) {
                    bullet("Bind a shortcut to a desktop position (1 = leftmost) in the Desktops pane.")
                    bullet("Press it to switch straight to that desktop or fullscreen app, from anywhere.")
                }

                card("Building a shortcut", symbol: "keyboard.fill", tint: .indigo) {
                    bullet("A shortcut is one or more modifiers plus a single main key.")
                    bullet("Modifiers: ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command.")
                    bullet("Main key: any letter or digit, or a special key like F1-F20, Tab, Space, Return, or the arrow keys.")
                    bullet("Just click a shortcut field and press the combination you want; the recorder captures it.")
                }

                card("Appearance", symbol: "paintpalette.fill", tint: .pink) {
                    bullet("The App Switcher and Search Switcher each have their own theme, size, and opacity.")
                    bullet("Pick a built-in theme, craft a custom palette, or paste a share code someone sent you.")
                    bullet("Copy your theme's share code from the bottom of an Appearance pane to share it.")
                }

                card("Tips", symbol: "lightbulb.fill", tint: .orange) {
                    bullet("A quick tap-and-release switches instantly; the switcher only appears if you keep holding. Tune the delay in App Switcher › Behavior.")
                    bullet("Windows on other desktops and fullscreen apps are reachable: Hither switches Spaces to them.")
                    bullet("Everything is stored in ~/.config/hither/config.json. You can edit it by hand (Open Config File in the menu) or back it up from General › Backup.")
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func card<Content: View>(
        _ title: String, symbol: String, tint: Color, @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: DesignSystem.Spacing.md) {
                AccentTile(symbol: symbol, tint: tint, size: 26)
                Text(title).font(.headline)
            }
            VStack(alignment: .leading, spacing: 8) { content() }
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Flat card surface, matching every other Settings card (SettingsCard, HomeView). Previously
        // `.glassCard` — the only glass/material+border card in the window, so Help looked different.
        .cardSurface()
    }

    /// A compact "surface" row for the overview card: tinted tile + name + one-line description.
    private func surfaceRow(
        _ symbol: String, _ tint: Color, _ title: String, _ subtitle: String
    ) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            AccentTile(symbol: symbol, tint: tint, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 4))
                .foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Live shortcuts

    /// Reflects the user's ACTUAL configured shortcuts, so Help is a personal reference rather than a
    /// set of generic examples. Updates live as bindings change (including external config edits).
    private var yourShortcutsCard: some View {
        card("Your shortcuts", symbol: "list.bullet.rectangle.fill", tint: .green) {
            liveSection("App Switcher", systemImage: "macwindow.on.rectangle") {
                let apps = settings.sortedApplications
                if apps.isEmpty {
                    emptyHint("No app shortcuts yet. Add one in App Switcher › Shortcuts.")
                } else {
                    ForEach(Array(apps.prefix(maxRows)), id: \.name) { app in
                        liveRow(
                            label: app.name, tokens: app.config.shortcut,
                            enabled: app.config.enabled,
                            icon: AppIconProvider.icon(forBundleId: app.config.bundleId))
                    }
                    if apps.count > maxRows { overflowHint(apps.count - maxRows) }
                }
            }
            Divider()
            liveSection("Desktop Switcher", systemImage: "rectangle.split.3x1.fill") {
                let spaces = settings.config.spaces.sorted { $0.position < $1.position }
                if spaces.isEmpty {
                    emptyHint("No desktop shortcuts yet. Bind one in Desktop Switcher.")
                } else {
                    // Key on the enumeration offset, not position: a hand-edited config can repeat a
                    // position, and duplicate ForEach ids give undefined rendering.
                    ForEach(Array(spaces.prefix(maxRows).enumerated()), id: \.offset) { _, space in
                        liveRow(
                            label: "Desktop \(space.position)", tokens: space.shortcut,
                            enabled: space.enabled, icon: nil)
                    }
                    if spaces.count > maxRows { overflowHint(spaces.count - maxRows) }
                }
            }
            Divider()
            liveSection("Search Switcher", systemImage: "magnifyingglass") {
                let palette = settings.config.palette
                liveRow(
                    label: palette.enabled
                        ? "Open Search Switcher" : "Open Search Switcher (turned off)",
                    tokens: palette.shortcut, enabled: palette.enabled, icon: nil)
            }
        }
    }

    private func liveSection<Content: View>(
        _ title: String, systemImage: String, @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func liveRow(label: String, tokens: [String], enabled: Bool, icon: NSImage?) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            Group {
                if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "square.dashed").foregroundStyle(.tertiary) }
            }
            .frame(width: 20, height: 20)
            Text(label).font(.callout).foregroundStyle(enabled ? .primary : .secondary).lineLimit(1)
            Spacer(minLength: 12)
            KeyCapView(tokens: tokens, isEnabled: enabled)
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    private func overflowHint(_ n: Int) -> some View {
        Text("+ \(n) more").font(.caption).foregroundStyle(.tertiary)
    }

}
