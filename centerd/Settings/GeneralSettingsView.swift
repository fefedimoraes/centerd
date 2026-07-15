import SwiftUI

extension HUDPlacement {
    var label: String {
        switch self {
        case .mouseScreen: return "Screen with the mouse"
        case .menuBarScreen: return "Screen with the menu bar"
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

/// The General tab: switching behavior, switcher appearance, in-HUD actions, and configuration.
struct GeneralSettingsView: View {

    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("Switching") {
                Toggle("Center mouse cursor in target window", isOn: settings.optionBinding(\.centerMouseCursor))
                Toggle("Launch app if it isn't running", isOn: settings.optionBinding(\.launchApplication))
                Toggle("Include minimized windows", isOn: settings.optionBinding(\.includeMinimizedWindows))
                Toggle("Reverse cycle while holding Shift", isOn: settings.optionBinding(\.reverseCycleWithShift))
                Toggle("Type to filter windows", isOn: settings.optionBinding(\.typeToFilter))

                LabeledContent("Show switcher after") {
                    VStack(alignment: .leading) {
                        Slider(value: hudDelayBinding, in: 0...800, step: 50)
                            .frame(width: 220)
                        Text(delayDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("Show switcher on", selection: settings.optionBinding(\.hudPlacement)) {
                    ForEach(HUDPlacement.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }

            Section("Appearance") {
                LabeledContent("Switcher size") {
                    HStack {
                        Slider(value: settings.optionBinding(\.appearance.scale), in: 0.8...1.5, step: 0.1)
                            .frame(width: 180)
                        Text("\(Int((settings.config.options.appearance.scale * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Theme", selection: settings.optionBinding(\.appearance.theme)) {
                    ForEach(HUDTheme.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Truncate long window titles", isOn: settings.optionBinding(\.appearance.truncateTitles))
            }

            Section("In-switcher actions") {
                Text("While the switcher is open (modifiers still held), press one of these keys to act on the highlighted window. Leave blank to disable. Use single keys that aren't your main shortcut key or a letter you'd type to filter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                actionKeyField("Close window", keyPath: \.actions.closeWindow)
                actionKeyField("Minimize window", keyPath: \.actions.minimizeWindow)
                actionKeyField("Quit application", keyPath: \.actions.quitApp)
            }

            Section("Configuration") {
                Toggle("Reload config file automatically when it changes", isOn: settings.optionBinding(\.hotReloadConfig))
                Toggle("Launch centerd at login", isOn: settings.optionBinding(\.launchAtLogin))
            }
        }
        .formStyle(.grouped)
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

    private func actionKeyField(_ title: String, keyPath: WritableKeyPath<Options, String?>) -> some View {
        LabeledContent(title) {
            TextField(
                "—",
                text: Binding(
                    get: { settings.config.options[keyPath: keyPath] ?? "" },
                    set: { newValue in
                        let normalized = newValue.lowercased().prefix(1)
                        settings.update { $0.options[keyPath: keyPath] = normalized.isEmpty ? nil : String(normalized) }
                    }
                )
            )
            .frame(width: 44)
            .multilineTextAlignment(.center)
        }
    }

}
