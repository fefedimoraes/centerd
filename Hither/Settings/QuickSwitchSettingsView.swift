import SwiftUI
import UniformTypeIdentifiers

extension PaletteSortOrder {
    var label: String {
        switch self {
        case .appGrouped: return "Grouped by app"
        case .alphabetical: return "Alphabetical"
        case .mostUsed: return "Most used"
        }
    }
}

extension PaletteMatchScope {
    var label: String {
        switch self {
        case .titleAndApp: return "Title and app"
        case .titleOnly: return "Title only"
        case .appOnly: return "App only"
        }
    }
}

/// The Search Switch pane's behavior tab: enable/disable, an editable hotkey, and placement. Its look
/// (theme/size/transparency) lives in a separate Appearance pane, driven by `\.palette.appearance`.
struct SearchSwitchSettingsView: View {

    @ObservedObject var settings: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                SettingsCard(header: "Switching") {
                    Toggle("Enable Search Switcher", isOn: settings.paletteEnabledBinding)
                    LabeledContent("Shortcut") {
                        InlineShortcutEditor(tokens: settings.paletteShortcutBinding, emptyLabel: "Set Shortcut")
                    }
                    Picker("Show on", selection: settings.paletteBinding(\.placement)) {
                        ForEach(HUDPlacement.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("Press the shortcut to open a searchable list of every window across all apps: type to filter, ↑↓ to move, ⏎ to switch, esc to close.")
                }

                SettingsCard(header: "Results") {
                    Picker("Order", selection: settings.paletteBinding(\.sortOrder)) {
                        ForEach(PaletteSortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Match", selection: settings.paletteBinding(\.matchScope)) {
                        ForEach(PaletteMatchScope.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    // Wrapped in LabeledContent so it inherits CardRowLabeledContentStyle exactly like
                    // the Order/Match Pickers above (a bare Stepper hugs its label — no StepperStyle hook
                    // exists — so its value read-out would sit at the leading edge instead of trailing).
                    LabeledContent("Limit results") {
                        Stepper(value: settings.paletteBinding(\.maxResults), in: 0...50, step: 5) {
                            Text(
                                settings.config.palette.maxResults == 0
                                    ? "No limit" : "\(settings.config.palette.maxResults)"
                            )
                            .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                } footer: {
                    Text("Order applies when the search field is empty; while typing, best matches come first. Match picks which fields your query searches.")
                }

                SettingsCard(header: "Excluded Apps") {
                    let excluded = settings.config.palette.excludedBundleIds
                    if excluded.isEmpty {
                        Text("No apps excluded — every app's windows appear.")
                            .foregroundStyle(.secondary).font(.callout)
                    } else {
                        ForEach(excluded, id: \.self) { bundleId in
                            HStack(spacing: DesignSystem.Spacing.sm) {
                                if let icon = appIcon(for: bundleId) {
                                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                                } else {
                                    Image(systemName: "app.dashed").frame(width: 20, height: 20)
                                }
                                Text(appName(for: bundleId))
                                Spacer()
                                Button {
                                    removeExcluded(bundleId)
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Show this app again")
                                .accessibilityLabel("Stop excluding \(appName(for: bundleId))")
                            }
                        }
                    }
                    Button {
                        addExcludedApp()
                    } label: {
                        Label("Exclude an App…", systemImage: "plus")
                    }
                } footer: {
                    Text("Windows from these apps are hidden from the Search Switcher list.")
                }

                SettingsCard(header: "How It's Different") {
                    Label {
                        Text("Search Switcher searches **all** windows and you type to find them.")
                    } icon: {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    }
                    Label {
                        Text("App shortcuts jump straight to **one** app's windows with a held chord.")
                    } icon: {
                        Image(systemName: "keyboard").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Excluded apps

    private func appURL(for bundleId: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    private func appIcon(for bundleId: String) -> NSImage? {
        appURL(for: bundleId).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private func appName(for bundleId: String) -> String {
        guard let url = appURL(for: bundleId) else { return bundleId }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }

    private func removeExcluded(_ bundleId: String) {
        settings.update { $0.palette.excludedBundleIds.removeAll { $0 == bundleId } }
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url,
            let bundleId = Bundle(url: url)?.bundleIdentifier
        else { return }
        settings.update {
            if !$0.palette.excludedBundleIds.contains(bundleId) {
                $0.palette.excludedBundleIds.append(bundleId)
            }
        }
    }
}
