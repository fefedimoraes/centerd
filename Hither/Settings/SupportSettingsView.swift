import SwiftUI

/// The Support pane: report bugs / request features on GitHub, support the developer, and reach the
/// project source. All actions open the user's browser (no in-app account or network calls here).
struct SupportSettingsView: View {

    // The issue links pre-select a label so reports land in the right bucket.
    private let bugURL = URL(string: "https://github.com/harshalhanda9/hither/issues/new?labels=bug")!
    private let featureURL =
        URL(string: "https://github.com/harshalhanda9/hither/issues/new?labels=enhancement")!
    // NOTE: this Buy Me a Coffee handle is inferred from the GitHub username — update if your page differs.
    private let donateURL = URL(string: "https://buymeacoffee.com/harshalhanda9")!

    @State private var showingWhatsNew = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                SettingsCard(header: "What's New") {
                    Button {
                        showingWhatsNew = true
                    } label: {
                        HStack {
                            Label("What's New", systemImage: "sparkles")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                SettingsCard(header: "Feedback") {
                    linkRow("Report a Bug", systemImage: "ladybug.fill", url: bugURL)
                    linkRow("Request a Feature", systemImage: "lightbulb.fill", url: featureURL)
                } footer: {
                    Text("Opens a pre-filled GitHub issue in your browser. Please include your macOS version and steps to reproduce.")
                }

                SettingsCard(header: "Support Hither") {
                    Button {
                        NSWorkspace.shared.open(donateURL)
                    } label: {
                        HStack(spacing: DesignSystem.Spacing.md) {
                            Image(systemName: "cup.and.saucer.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Buy Me a Coffee").fontWeight(.medium)
                                Text("Hither is free. If it saves you time, a small tip keeps it improving.")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showingWhatsNew) {
            WhatsNewView { showingWhatsNew = false }
        }
    }

    /// A row that opens `url` in the browser, with a trailing external-link chevron.
    private func linkRow(_ title: String, systemImage: String, url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
