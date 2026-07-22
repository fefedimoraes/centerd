import SwiftUI

/// One released version's user-facing highlights, shown in the "What's New" sheet. Add a new entry at
/// the TOP of `Changelog.entries` each release; keep highlights short and outcome-focused.
struct ChangelogEntry: Identifiable {
    var id: String { version }
    let version: String
    let highlights: [String]
}

enum Changelog {
    static let entries: [ChangelogEntry] = [
        ChangelogEntry(
            version: "0.2.0",
            highlights: [
                "centerd is now Hither, with a new icon.",
                "Because the app's identity changed, macOS will ask for Accessibility permission again — grant it once and you're set.",
                "Search Switcher: search every window across all apps and jump to it.",
                "Independent themes per surface, with an Opacity control and shareable theme codes.",
                "Bind any key — including F1–F20, Tab, and arrows — to app and desktop shortcuts.",
                "Exclude specific apps from the Search Switcher.",
                "Import/export all your settings, and a Support pane to report bugs or request features.",
            ])
    ]

    /// The most recent entry (used by the on-launch-after-update prompt).
    static var latest: ChangelogEntry? { entries.first }
}

/// The "What's New" sheet: the changelog rendered as a clean, scrollable highlight list. Presented from
/// the Support pane and (once) after an update.
struct WhatsNewView: View {

    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignSystem.Spacing.md) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What's New in Hither").font(.title2.weight(.semibold))
                    Text("A quick tour of recent changes.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Changelog.entries) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Version \(entry.version)").font(.headline)
                            ForEach(Array(entry.highlights.enumerated()), id: \.offset) { _, line in
                                Label {
                                    Text(line).fixedSize(horizontal: false, vertical: true)
                                } icon: {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                                .font(.callout)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()

            HStack {
                Spacer()
                Button("Done", action: onClose).keyboardShortcut(.defaultAction)
            }
            .padding(20)  // match the other sheet footers (was 16)
        }
        .frame(width: 460, height: 460)
    }
}
