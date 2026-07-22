import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension HUDPlacement {
    var label: String {
        switch self {
        // Every display can show a menu bar, so "menu bar screen" is ambiguous — these mean the display
        // under the pointer vs the Main display (System Settings › Displays › "Use as Main display").
        case .mouseScreen: return "Display with the pointer"
        case .menuBarScreen: return "Main display"
        }
    }
}

extension HUDTheme {
    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// The General tab: truly global options only (config file, launch at login, updates). The app
/// switcher's own switching behavior lives in its `App Switcher › Behavior` pane
/// (`AppSwitcherBehaviorView`), so each switching surface owns its behavior symmetrically.
struct GeneralSettingsView: View {

    @ObservedObject var settings: SettingsStore
    // The app-wide shared checker (AppDelegate's silent checks feed the same instance), so the badge
    // here reflects the last check regardless of who ran it.
    @ObservedObject private var updater = UpdateChecker.shared
    @State private var copiedBrew = false
    @State private var importError = false
    /// The real `SMAppService` registration status, reconciled on appear and whenever the app is
    /// re-activated — the config toggle alone can drift from reality (e.g. the user removed the login
    /// item in System Settings, or registration is parked on user approval).
    @State private var loginItemStatus = SMAppService.mainApp.status

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                SettingsCard(header: "Configuration") {
                    Toggle("Reload config file automatically when it changes", isOn: settings.optionBinding(\.hotReloadConfig))
                    Toggle("Launch Hither at login", isOn: settings.optionBinding(\.launchAtLogin))
                    if loginItemStatus == .requiresApproval {
                        HStack(spacing: DesignSystem.Spacing.md) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("macOS is waiting for your approval in Login Items.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Login Items") {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                SettingsCard(header: "Updates") {
                    Toggle("Automatically check for updates", isOn: settings.optionBinding(\.checkForUpdates))
                    LabeledContent("Version") {
                        HStack(spacing: 8) {
                            Text(appVersion).foregroundStyle(.secondary)
                            updateBadge
                        }
                    }
                    Button {
                        Task { await updater.check() }
                    } label: {
                        Label(
                            updater.state == .checking ? "Checking…" : "Check for Updates",
                            systemImage: "arrow.down.circle")
                    }
                    .disabled(updater.state == .checking)

                    if case .available(let version) = updater.state {
                        Button("View Hither \(version) on GitHub") {
                            NSWorkspace.shared.open(updater.latestURL)
                        }
                        Button(copiedBrew ? "Copied brew command" : "Copy Homebrew Upgrade Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew upgrade --cask hither", forType: .string)
                            copiedBrew = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copiedBrew = false }
                        }
                    }
                } footer: {
                    Text("Checks GitHub once a day and notifies you. Install with Homebrew or from the releases page — Hither never updates itself silently.")
                }

                SettingsCard(header: "Backup") {
                    Button {
                        exportSettings()
                    } label: {
                        Label("Export Settings…", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        importSettings()
                    } label: {
                        Label("Import Settings…", systemImage: "square.and.arrow.down")
                    }
                } footer: {
                    Text(
                        importError
                            ? "That file isn't a valid Hither settings file."
                            : "Save every Hither setting to a file, or restore from one. (Individual themes can also be shared via each Appearance pane's share code.)"
                    )
                    .foregroundStyle(importError ? Color.red : Color.secondary)
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { reconcileLoginItem() }
        // Re-check when the user comes back from System Settings (approving or removing the login item
        // happens outside the app, so activation is the natural refresh point).
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in reconcileLoginItem() }
        // Refresh right after the toggle flips, so a registration parked on user approval surfaces its
        // hint row immediately (AppDelegate has already applied the change by the time this fires).
        .onChange(of: settings.config.options.launchAtLogin) { _, _ in
            loginItemStatus = SMAppService.mainApp.status
        }
    }

    /// Pulls the real `SMAppService` status and folds unambiguous drift back into the config toggle:
    /// registered while the toggle is off, or removed (in System Settings) while it's on. A pending
    /// `.requiresApproval` keeps the toggle on — the user's intent IS enabled — and shows the hint row.
    private func reconcileLoginItem() {
        loginItemStatus = SMAppService.mainApp.status
        let actuallyEnabled: Bool
        switch loginItemStatus {
        case .enabled, .requiresApproval: actuallyEnabled = true
        default: actuallyEnabled = false
        }
        if settings.config.options.launchAtLogin != actuallyEnabled {
            settings.update { $0.options.launchAtLogin = actuallyEnabled }
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "hither-settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? settings.exportConfig(to: url)
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importError = !settings.importConfig(from: url)
    }

    /// A compact status pill next to the version, reflecting the last check.
    @ViewBuilder
    private var updateBadge: some View {
        switch updater.state {
        case .upToDate:
            Label("Up to date", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.caption)
        case .available(let version):
            Label("\(version) available", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange).font(.caption)
        case .failed:
            Label("Check failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary).font(.caption)
        case .idle, .checking:
            EmptyView()
        }
    }
}

/// The App Switcher's behavior pane: how the chord switcher resolves, animates, and places its HUD.
struct AppSwitcherBehaviorView: View {

    @ObservedObject var settings: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                SettingsCard(header: "Switching") {
                    Toggle("Center mouse cursor in target window", isOn: settings.optionBinding(\.centerMouseCursor))
                    Toggle("Launch app if it isn't running", isOn: settings.optionBinding(\.launchApplication))
                    Toggle("Include minimized windows", isOn: settings.optionBinding(\.includeMinimizedWindows))
                    Toggle("Reverse cycle while holding Shift", isOn: settings.optionBinding(\.reverseCycleWithShift))

                    LabeledContent("Show switcher after") {
                        VStack(alignment: .leading) {
                            Slider(value: hudDelayBinding, in: 0...800, step: 50)
                                .frame(maxWidth: .infinity)
                            Text(delayDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                // Keep to one line: the full-sentence caption otherwise reflows 1↔2 lines
                                // as the window narrows, changing the card height on resize. Scale down
                                // slightly at the narrowest widths rather than wrap (matches StatCard).
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }

                    Picker("Show on", selection: settings.optionBinding(\.hudPlacement)) {
                        ForEach(HUDPlacement.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hudDelayBinding: Binding<Double> {
        Binding(
            get: { Double(settings.config.options.hudDisplayDelayMs) },
            set: { newValue in settings.update { $0.options.hudDisplayDelayMs = Int(newValue) } }
        )
    }

    private var delayDescription: String {
        let ms = settings.config.options.hudDisplayDelayMs
        return ms <= 0 ? "Show immediately" : "\(ms) ms — a quicker tap switches without the switcher"
    }
}
