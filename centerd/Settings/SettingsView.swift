import SwiftUI

/// The root of the settings window: a tabbed layout over the shared `SettingsStore`.
struct SettingsView: View {

    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        TabView {
            GeneralSettingsView(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }

            ApplicationsSettingsView(settings: settings)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }

            HelpView()
                .tabItem { Label("Help", systemImage: "questionmark.circle") }
        }
        .frame(width: 580, height: 600)
    }

}
