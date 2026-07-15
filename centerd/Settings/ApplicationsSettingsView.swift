import Cocoa
import SwiftUI
import UniformTypeIdentifiers

/// Icon lookup for a bundle identifier, cached so list re-renders don't re-resolve every row.
enum AppIconProvider {
    private static var cache: [String: NSImage] = [:]

    static func icon(forBundleId bundleId: String) -> NSImage? {
        guard !bundleId.isEmpty else { return nil }
        if let cached = cache[bundleId] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleId] = icon
        return icon
    }
}

/// The Applications tab: the list of bound apps with add / edit / enable / delete, backed by an
/// editor sheet that offers an app picker and a live shortcut recorder.
struct ApplicationsSettingsView: View {

    @ObservedObject var settings: SettingsStore

    @State private var editor: EditorContext?
    @State private var deletionTarget: String?

    var body: some View {
        VStack(spacing: 0) {
            if settings.sortedApplications.isEmpty {
                emptyState
            } else {
                list
            }
            Divider()
            toolbar
        }
        .sheet(item: $editor) { context in
            AppBindingEditorView(settings: settings, context: context) { editor = nil }
        }
        .confirmationDialog(
            "Delete this shortcut?",
            isPresented: Binding(
                get: { deletionTarget != nil },
                set: { if !$0 { deletionTarget = nil } }
            ),
            presenting: deletionTarget
        ) { name in
            Button("Delete “\(name)”", role: .destructive) {
                settings.removeApplication(name: name)
                deletionTarget = nil
            }
            Button("Cancel", role: .cancel) { deletionTarget = nil }
        } message: { name in
            Text("The shortcut binding for “\(name)” will be removed.")
        }
    }

    private func shortcutBadge(for appConfig: ApplicationConfig) -> some View {
        let display = ParsedShortcut.displayString(for: appConfig.shortcut)
        return HStack(spacing: 3) {
            if display == nil {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            Text(display ?? "invalid")
                .font(.body.monospaced())
        }
        .foregroundStyle(display == nil ? Color.orange : (appConfig.enabled ? .primary : .secondary))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(display == nil ? Color.orange.opacity(0.15) : Color.secondary.opacity(0.15))
        )
        .help(display == nil ? "This shortcut is invalid — edit it to record a new one." : "")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("No shortcuts yet")
                .font(.headline)
            Text("Add an application and record a keyboard shortcut to jump straight to it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                editor = EditorContext()
            } label: {
                Label("Add Shortcut", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var list: some View {
        List {
            ForEach(settings.sortedApplications, id: \.name) { entry in
                row(name: entry.name, appConfig: entry.config)
            }
        }
    }

    private func row(name: String, appConfig: ApplicationConfig) -> some View {
        HStack(spacing: 10) {
            if let icon = AppIconProvider.icon(forBundleId: appConfig.bundleId) {
                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
            } else {
                Image(systemName: "app.dashed").frame(width: 22, height: 22)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(appConfig.bundleId)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            shortcutBadge(for: appConfig)

            Toggle("", isOn: enabledBinding(name: name))
                .labelsHidden()
                .help("Enable or disable this shortcut")

            Button {
                editor = EditorContext(existing: name, appConfig: appConfig)
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help("Edit")

            Button(role: .destructive) {
                deletionTarget = name
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete")
        }
        .padding(.vertical, 2)
    }

    private var toolbar: some View {
        HStack {
            Button {
                editor = EditorContext()
            } label: {
                Label("Add Shortcut", systemImage: "plus")
            }
            Spacer()
        }
        .padding(10)
    }

    private func enabledBinding(name: String) -> Binding<Bool> {
        Binding(
            get: { settings.config.applications[name]?.enabled ?? true },
            set: { newValue in settings.update { $0.applications[name]?.enabled = newValue } }
        )
    }

}

/// Mutable editor state for adding or editing a single binding.
struct EditorContext: Identifiable {
    let id = UUID()
    var name: String = ""
    var bundleId: String = ""
    var tokens: [String] = []
    var enabled: Bool = true
    /// The name of the entry being edited, or `nil` when adding a new one.
    var originalName: String?

    init() {}

    init(existing name: String, appConfig: ApplicationConfig) {
        self.name = name
        self.bundleId = appConfig.bundleId
        self.tokens = appConfig.shortcut
        self.enabled = appConfig.enabled
        self.originalName = name
    }
}

struct AppBindingEditorView: View {

    @ObservedObject var settings: SettingsStore
    @State var context: EditorContext
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(context.originalName == nil ? "Add Shortcut" : "Edit Shortcut")
                .font(.title3.weight(.semibold))

            Form {
                LabeledContent("Application") {
                    HStack {
                        appPickerMenu
                        Button("Browse…") { browseForApp() }
                    }
                }
                TextField("Display name", text: $context.name)
                TextField("Bundle identifier", text: $context.bundleId)
                    .textFieldStyle(.roundedBorder)
                LabeledContent("Shortcut") {
                    ShortcutRecorder(tokens: $context.tokens)
                        .frame(width: 200, height: 24)
                }
                Toggle("Enabled", isOn: $context.enabled)
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 6) {
                if let conflict = shortcutConflict {
                    warning(conflict, blocking: true)
                }
                if let nameConflict {
                    warning(nameConflict, blocking: true)
                }
                if let systemShortcut = systemShortcutWarning {
                    warning(systemShortcut, blocking: false)
                }
                if unresolvedBundle {
                    warning("No installed app matches this bundle identifier.", blocking: false)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onDismiss() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var appPickerMenu: some View {
        Menu {
            ForEach(runningApps, id: \.bundleId) { app in
                Button {
                    context.name = app.name
                    context.bundleId = app.bundleId
                } label: {
                    Text(app.name)
                }
            }
        } label: {
            Text(context.name.isEmpty ? "Choose a running app" : context.name)
        }
        .frame(maxWidth: 200)
    }

    private var runningApps: [(name: String, bundleId: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundleId = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return (name: name, bundleId: bundleId)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var shortcutConflict: String? {
        guard !context.tokens.isEmpty,
            let conflict = settings.conflictingApplication(for: context.tokens, ignoring: context.originalName)
        else { return nil }
        return "This shortcut is already used by “\(conflict)”."
    }

    private var nameConflict: String? {
        let trimmed = context.name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != context.originalName,
            settings.config.applications[trimmed] != nil
        else { return nil }
        return "A shortcut named “\(trimmed)” already exists and would be replaced."
    }

    private var unresolvedBundle: Bool {
        let id = context.bundleId.trimmingCharacters(in: .whitespaces)
        return !id.isEmpty && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil
    }

    private var systemShortcutWarning: String? {
        guard let display = ParsedShortcut.displayString(for: context.tokens) else { return nil }
        let known: Set<String> = [
            "⌘Q", "⌘W", "⌘H", "⌘M", "⌘N", "⌘,", "⌘A", "⌘C", "⌘V", "⌘X", "⌘Z", "⌘S", "⌘F",
        ]
        guard known.contains(display) else { return nil }
        return "\(display) is a common system shortcut — centerd will override it everywhere."
    }

    private var isValid: Bool {
        !context.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !context.bundleId.trimmingCharacters(in: .whitespaces).isEmpty
            && ParsedShortcut(tokens: context.tokens) != nil
            && shortcutConflict == nil
            && nameConflict == nil
    }

    private func warning(_ text: String, blocking: Bool) -> some View {
        Label(text, systemImage: blocking ? "exclamationmark.triangle.fill" : "info.circle")
            .font(.callout)
            .foregroundStyle(blocking ? Color.orange : Color.secondary)
    }

    private func browseForApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let bundleId = Bundle(url: url)?.bundleIdentifier {
            context.bundleId = bundleId
        }
        context.name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }

    private func save() {
        let name = context.name.trimmingCharacters(in: .whitespaces)
        let appConfig = ApplicationConfig(
            bundleId: context.bundleId.trimmingCharacters(in: .whitespaces),
            shortcut: context.tokens,
            enabled: context.enabled
        )
        settings.upsertApplication(name: name, config: appConfig, replacing: context.originalName)
        onDismiss()
    }

}
