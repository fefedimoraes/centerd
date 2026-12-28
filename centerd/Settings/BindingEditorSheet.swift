import SwiftUI

/// Modal sheet for adding or editing a single application keybinding.
struct BindingEditorSheet: View {

    let existingBinding: KeybindingConfig?
    let allBindings: [KeybindingConfig]
    let workspace: Workspace
    let onRecordingChanged: (Bool) -> Void
    let onSave: (KeybindingConfig) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var bundleId: String
    @State private var shortcutTokens: [String]
    @State private var enabled: Bool

    init(
        existingBinding: KeybindingConfig?,
        allBindings: [KeybindingConfig],
        workspace: Workspace,
        onRecordingChanged: @escaping (Bool) -> Void,
        onSave: @escaping (KeybindingConfig) -> Void
    ) {
        self.existingBinding = existingBinding
        self.allBindings = allBindings
        self.workspace = workspace
        self.onRecordingChanged = onRecordingChanged
        self.onSave = onSave
        _name = State(initialValue: existingBinding?.name ?? "")
        _bundleId = State(initialValue: existingBinding?.bundleId ?? "")
        _shortcutTokens = State(initialValue: existingBinding?.shortcut ?? [])
        _enabled = State(initialValue: existingBinding?.enabled ?? true)
    }

    private var parsedShortcut: ParsedShortcut? {
        ParsedShortcut(tokens: shortcutTokens)
    }

    private var warnings: [ShortcutWarning] {
        guard let parsedShortcut else { return [] }
        return ShortcutConflictAnalyzer.warnings(
            for: parsedShortcut,
            in: allBindings,
            excludingId: existingBinding?.id
        )
    }

    private var canSave: Bool {
        let cleanBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanBundle.isEmpty && parsedShortcut != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existingBinding == nil ? "Add Application Shortcut" : "Edit Application Shortcut")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Choose Application")
                    .font(.headline)
                AppPickerView(
                    workspace: workspace,
                    existingBundleIds: Set(allBindings.map(\.bundleId)),
                    selectedBundleId: bundleId
                ) { pickedName, pickedBundleId in
                    name = pickedName
                    bundleId = pickedBundleId
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Name")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    TextField("Application Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("Bundle ID")
                        .foregroundStyle(.secondary)
                    TextField("com.example.App", text: $bundleId)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }

                GridRow {
                    Text("Shortcut")
                        .foregroundStyle(.secondary)
                    ShortcutRecorderView(
                        tokens: $shortcutTokens,
                        onRecordingChanged: onRecordingChanged
                    )
                }

                GridRow {
                    Text("Enabled")
                        .foregroundStyle(.secondary)
                    Toggle("Enable this shortcut", isOn: $enabled)
                        .labelsHidden()
                }
            }

            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(warnings) { warning in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: warning.isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(warning.isError ? .red : .orange)
                            Text(warning.message)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((warnings.contains(where: \.isError) ? Color.red : Color.orange).opacity(0.1))
                )
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    onRecordingChanged(false)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    saveBinding()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 470)
    }

    private func saveBinding() {
        let cleanBundle = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsedShortcut, !cleanBundle.isEmpty else { return }

        let result = KeybindingConfig(
            id: existingBinding?.id ?? UUID(),
            name: cleanName.isEmpty ? cleanBundle : cleanName,
            bundleId: cleanBundle,
            shortcut: parsedShortcut.tokens,
            enabled: enabled
        )
        onRecordingChanged(false)
        onSave(result)
        dismiss()
    }
}
