import SwiftUI

/// Application keybindings management tab with enable/disable toggles, conflict warnings,
/// running-app + browse picker, and live shortcut recorder.
struct ShortcutsSettingsView: View {

    let settingsStore: SettingsStore
    let workspace: Workspace
    let onRecordingChanged: (Bool) -> Void

    @State private var showingAddSheet = false
    @State private var editingBinding: KeybindingConfig?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Application Shortcuts")
                        .font(.headline)
                    Text("Bind global shortcuts to jump directly to an app or cycle its windows.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add Application", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            if settingsStore.config.keybindings.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(settingsStore.config.keybindings) { binding in
                        bindingRow(binding)
                    }
                    .onMove { offsets, destination in
                        settingsStore.moveBindings(from: offsets, to: destination)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            BindingEditorSheet(
                existingBinding: nil,
                allBindings: settingsStore.config.keybindings,
                workspace: workspace,
                onRecordingChanged: onRecordingChanged
            ) { newBinding in
                settingsStore.addBinding(newBinding)
            }
        }
        .sheet(item: $editingBinding) { binding in
            BindingEditorSheet(
                existingBinding: binding,
                allBindings: settingsStore.config.keybindings,
                workspace: workspace,
                onRecordingChanged: onRecordingChanged
            ) { updated in
                settingsStore.updateBinding(updated)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "command.square")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            Text("No Application Shortcuts Yet")
                .font(.headline)
            Text("Click Add Application to bind your favorite apps to instant shortcuts.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Add Application") {
                showingAddSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func bindingRow(_ binding: KeybindingConfig) -> some View {
        let parsed = binding.parsedShortcut
        let warnings =
            parsed.map {
                ShortcutConflictAnalyzer.warnings(
                    for: $0,
                    in: settingsStore.config.keybindings,
                    excludingId: binding.id
                )
            } ?? []

        return HStack(spacing: 12) {
            Toggle(
                "",
                isOn: Binding(
                    get: { binding.enabled },
                    set: { settingsStore.setBindingEnabled(id: binding.id, enabled: $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)

            if let icon = workspace.icon(forBundleId: binding.bundleId, pid: nil) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                    .opacity(binding.enabled ? 1 : 0.45)
            } else {
                Image(systemName: "app.dashed")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(binding.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(binding.enabled ? .primary : .secondary)
                    .lineLimit(1)
                Text(binding.bundleId)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !warnings.isEmpty && binding.enabled {
                Image(systemName: warnings.contains(where: \.isError) ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(warnings.contains(where: \.isError) ? .red : .orange)
                    .help(warnings.map(\.message).joined(separator: "\n"))
            }

            if let parsed {
                HStack(spacing: 3) {
                    ForEach(parsed.displayParts, id: \.self) { part in
                        KeycapBadge(text: part)
                    }
                }
                .opacity(binding.enabled ? 1 : 0.45)
            } else {
                Text("Invalid")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
            }

            Button {
                editingBinding = binding
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help("Edit shortcut")

            Button(role: .destructive) {
                settingsStore.deleteBinding(id: binding.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove shortcut")
        }
        .padding(.vertical, 4)
    }
}
