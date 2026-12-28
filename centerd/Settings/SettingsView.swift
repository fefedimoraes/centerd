import SwiftUI

/// Root SwiftUI view hosted inside `SettingsWindowController`.
struct SettingsView: View {

    let settingsStore: SettingsStore
    let permissionManager: PermissionManager
    let workspace: Workspace
    let onRecordingChanged: (Bool) -> Void
    let onOpenOnboarding: () -> Void

    var body: some View {
        TabView {
            GeneralSettingsView(
                settingsStore: settingsStore,
                permissionManager: permissionManager,
                workspace: workspace,
                onOpenOnboarding: onOpenOnboarding
            )
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            PickerSettingsView(settingsStore: settingsStore)
                .tabItem {
                    Label("Appearance & HUD", systemImage: "macwindow.on.rectangle")
                }

            ShortcutsSettingsView(
                settingsStore: settingsStore,
                workspace: workspace,
                onRecordingChanged: onRecordingChanged
            )
            .tabItem {
                Label("Shortcuts", systemImage: "command")
            }
        }
        .frame(minWidth: 580, minHeight: 500)
    }
}
