import SwiftUI

/// General behavior toggles, Launch at Login, Accessibility status, and TOML config file controls.
struct GeneralSettingsView: View {

    let settingsStore: SettingsStore
    let permissionManager: PermissionManager
    let workspace: Workspace
    let onOpenOnboarding: () -> Void

    var body: some View {
        Form {
            Section("Startup & Behavior") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Launch centerd at login", isOn: toggleBinding(\.general.launchAtLogin))

                    if settingsStore.launchAtLoginStatus == .requiresApproval {
                        HStack(spacing: 8) {
                            Label("Approval required in macOS Login Items.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Open Login Items") {
                                settingsStore.openLoginItemsSettings()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Toggle("Center mouse cursor in destination window", isOn: toggleBinding(\.general.centerMouseCursor))
                Toggle("Launch bound application if not running", isOn: toggleBinding(\.general.launchApplication))
                Toggle("Include minimized windows in switcher", isOn: toggleBinding(\.general.includeMinimizedWindows))
                Toggle("Hot-reload centerd.toml on external changes", isOn: toggleBinding(\.general.hotReloadConfig))
            }

            Section("Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility")
                        Text(
                            permissionManager.isReady
                                ? "Granted — global shortcuts and cross-Space window switching are active."
                                : "Required for global shortcuts, window discovery, and cursor centering."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if permissionManager.isReady {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.green)
                    } else {
                        Button("Grant Permissions…") {
                            onOpenOnboarding()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("Configuration File") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(settingsStore.configFileURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    if let error = settingsStore.lastConfigError {
                        Label("TOML parse error (keeping last valid config): \(error)", systemImage: "exclamationmark.octagon.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    HStack(spacing: 8) {
                        Button("Open in Text Editor") {
                            workspace.openInTextEditor(settingsStore.configFileURL)
                        }
                        Button("Reveal in Finder") {
                            workspace.revealInFinder(settingsStore.configFileURL)
                        }
                        Button("Reload Now") {
                            settingsStore.reloadFromDisk()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            settingsStore.refreshLaunchAtLoginStatus()
            permissionManager.checkNow()
        }
    }

    private func toggleBinding(_ keyPath: WritableKeyPath<CenterdConfig, Bool>) -> Binding<Bool> {
        Binding(
            get: { settingsStore.config[keyPath: keyPath] },
            set: { newValue in
                settingsStore.update { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}
