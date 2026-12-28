import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Running-applications picker + `.app` bundle browser used when adding or editing a binding.
struct AppPickerView: View {

    let workspace: Workspace
    let existingBundleIds: Set<String>
    let selectedBundleId: String
    let onSelect: (_ name: String, _ bundleId: String) -> Void

    @State private var searchText = ""
    @State private var runningApps: [RunningApp] = []

    private var filteredApps: [RunningApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return runningApps }
        return runningApps.filter { app in
            app.localizedName.localizedCaseInsensitiveContains(query)
                || app.bundleId.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter running apps…", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                )

                Button("Browse…") {
                    browseForApplication()
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredApps.isEmpty {
                        Text("No matching running applications. Click Browse… to choose any .app bundle.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    } else {
                        ForEach(filteredApps) { app in
                            appRow(app)
                        }
                    }
                }
                .padding(4)
            }
            .frame(height: 156)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
            )
        }
        .onAppear {
            runningApps = workspace.runningRegularApplications()
        }
    }

    private func appRow(_ app: RunningApp) -> some View {
        let isSelected = app.bundleId == selectedBundleId
        let isAlreadyBound = existingBundleIds.contains(app.bundleId) && !isSelected

        return Button {
            onSelect(app.localizedName, app.bundleId)
        } label: {
            HStack(spacing: 10) {
                if let icon = workspace.icon(forBundleId: app.bundleId, pid: app.pid) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: "app.fill")
                        .frame(width: 22, height: 22)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(app.localizedName)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    Text(app.bundleId)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isAlreadyBound {
                    Text("Bound")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func browseForApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose Application"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url), let bundleId = bundle.bundleIdentifier else { return }

        let displayName =
            (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        onSelect(displayName, bundleId)
    }
}
