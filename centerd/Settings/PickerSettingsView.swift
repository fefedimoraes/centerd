import SwiftUI

/// Appearance, HUD placement, quick-tap timing, and in-switcher action keys settings tab.
struct PickerSettingsView: View {

    let settingsStore: SettingsStore

    private var picker: PickerUIConfig { settingsStore.config.ui.picker }

    private var duplicateActionKeyWarning: String? {
        let entries: [(String, String)] = [
            ("Close", picker.actions.close),
            ("Minimize", picker.actions.minimize),
            ("Quit", picker.actions.quit),
        ].filter { !$0.1.isEmpty }

        var seen: [String: String] = [:]
        for (label, key) in entries {
            if let existing = seen[key] {
                return "\(existing) and \(label) both use '\(key.uppercased())'."
            }
            seen[key] = label
        }
        return nil
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: binding(\.ui.picker.appearance)) {
                    ForEach(PickerAppearance.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                Picker("HUD Size", selection: binding(\.ui.picker.size)) {
                    ForEach(PickerSize.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Title Truncation", selection: binding(\.ui.picker.truncation)) {
                    ForEach(TitleTruncation.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
            }

            Section("HUD Placement & Timing") {
                Picker("Display", selection: binding(\.ui.picker.screen)) {
                    ForEach(PickerScreen.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker("Vertical Position", selection: binding(\.ui.picker.position)) {
                    ForEach(PickerPosition.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Quick-Tap Delay")
                        Spacer()
                        Text("\(picker.showDelayMs) ms")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(picker.showDelayMs) },
                            set: { newValue in
                                let snapped = Int((newValue / 10.0).rounded()) * 10
                                settingsStore.update { $0.ui.picker.showDelayMs = snapped }
                            }
                        ),
                        in: 0...500,
                        step: 10
                    )
                    .labelsHidden()
                    Text("Releasing the shortcut faster than this delay switches immediately without flashing the HUD. Set to 0 ms to always show immediately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("In-Switcher Action Keys") {
                actionKeyRow(title: "Close Window", keyPath: \.ui.picker.actions.close)
                actionKeyRow(title: "Minimize Window", keyPath: \.ui.picker.actions.minimize)
                actionKeyRow(title: "Quit Application", keyPath: \.ui.picker.actions.quit)

                if let warning = duplicateActionKeyWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Text(
                    "Pressed while holding your shortcut modifiers with an empty filter. Clear a field to disable that action. Press / while switching to enter pinned filter mode."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Preview") {
                hudPreview
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
        }
        .formStyle(.grouped)
    }

    private func actionKeyRow(title: String, keyPath: WritableKeyPath<CenterdConfig, String>) -> some View {
        let current = settingsStore.config[keyPath: keyPath]
        return LabeledContent(title) {
            HStack(spacing: 8) {
                TextField(
                    "",
                    text: Binding(
                        get: { current.uppercased() },
                        set: { newValue in
                            let normalized = PickerActionsConfig.normalizeKey(String(newValue.suffix(1)))
                            settingsStore.update { $0[keyPath: keyPath] = normalized }
                        }
                    ),
                    prompt: Text("Off")
                )
                .labelsHidden()
                .multilineTextAlignment(.center)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(width: 56)
                .textFieldStyle(.roundedBorder)

                Button("Clear") {
                    settingsStore.update { $0[keyPath: keyPath] = "" }
                }
                .disabled(current.isEmpty)
            }
        }
    }

    private var hudPreview: some View {
        let previewModel = SwitcherViewModel()
        previewModel.appName = "Google Chrome"
        previewModel.appIcon = NSApp.applicationIconImage
        previewModel.pickerConfig = picker
        previewModel.totalWindowCount = 3
        previewModel.selection = 1
        previewModel.items = [
            SwitcherRowItem(id: 1, title: "Inbox – Personal Mail", isCurrentWindow: true, isMinimized: false),
            SwitcherRowItem(id: 2, title: "centerd – Pull Request & Window Discovery Architecture", isCurrentWindow: false, isMinimized: false),
            SwitcherRowItem(id: 3, title: "Release Notes (Minimized)", isCurrentWindow: false, isMinimized: true),
        ]

        return SwitcherView(viewModel: previewModel)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(previewBackgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .environment(\.colorScheme, previewColorScheme)
    }

    private var previewColorScheme: ColorScheme {
        switch picker.appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        }
    }

    private var previewBackgroundColor: Color {
        previewColorScheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.72)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<CenterdConfig, T>) -> Binding<T> {
        Binding(
            get: { settingsStore.config[keyPath: keyPath] },
            set: { newValue in
                settingsStore.update { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}
