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
    /// Flipped by the pane header's "Add Shortcut" button (the window has no toolbar); opens the editor.
    @Binding var addRequested: Bool

    @State private var editor: EditorContext?
    @State private var deletionTarget: String?

    var body: some View {
        Group {
            if settings.sortedApplications.isEmpty {
                emptyState
            } else {
                SettingsListScaffold {
                    list
                } footer: {
                    Text(countFooter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // The "Add Shortcut" button lives in the in-content `PaneHeader`; it flips `addRequested`.
        .onChange(of: addRequested) {
            if addRequested {
                editor = EditorContext()
                addRequested = false
            }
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

    private var emptyState: some View {
        SettingsEmptyState(
            symbol: "keyboard",
            title: "No shortcuts yet",
            message: "Add an application and record a keyboard shortcut to jump straight to it.",
            tint: .blue
        ) {
            Button {
                editor = EditorContext()
            } label: {
                Label("Add Shortcut", systemImage: "plus")
            }
            .buttonStyle(.primaryGradient)
        }
    }

    private var countFooter: String {
        let n = settings.sortedApplications.count
        return n == 1 ? "1 shortcut" : "\(n) shortcuts"
    }

    // A ScrollView + LazyVStack (the same construction as AppearanceSettingsView) rather than a `List`.
    // A List's scroll/hit area IS its frame, so capping it (insetting the frame) kills gutter-scroll,
    // while leaving it full-width can't cap the content — neither satisfies both. A ScrollView keeps its
    // scroll area full-width under the detail column's `.safeAreaPadding(.horizontal,)` while insetting
    // only its content, so gutters scroll AND rows center at the cap. Rows keep their own look; explicit
    // `Divider`s stand in for the List's row separators (inset with the content).
    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(settings.sortedApplications, id: \.name) { entry in
                    row(name: entry.name, appConfig: entry.config)
                    if entry.name != settings.sortedApplications.last?.name {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.gradientSwitch)  // keep the per-row enable control a switch (List defaults to a checkbox)
    }

    private func row(name: String, appConfig: ApplicationConfig) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                if let icon = AppIconProvider.icon(forBundleId: appConfig.bundleId) {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: "app.dashed")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(appConfig.bundleId)
                        .font(.caption)
                        .foregroundStyle(.tertiary)  // quieter than .secondary - it's metadata
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 12)

                // One-click inline shortcut editing (parity with the Desktops tab): click the caps to
                // record a new shortcut in place. The pencil/sheet remains for name / bundle-id edits.
                InlineShortcutEditor(tokens: shortcutBinding(name: name), isEnabled: appConfig.enabled)

                Toggle("", isOn: enabledBinding(name: name))
                    .labelsHidden()
                    .controlSize(.small)
                    .help("Enable or disable this shortcut")
                    .accessibilityLabel("Enable \(name) shortcut")

                Button {
                    editor = EditorContext(existing: name, appConfig: appConfig)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help("Edit")
                // Icon-only control: `.help` is a tooltip, not a VoiceOver label, so name the target.
                .accessibilityLabel("Edit \(name) shortcut")

                Button(role: .destructive) {
                    deletionTarget = name
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete")
                .accessibilityLabel("Delete \(name) shortcut")
            }

            // Inline duplicate-shortcut warning, matching the Desktops tab — since the shortcut is now
            // editable in place (no sheet), the sheet's conflict check would otherwise be bypassed and
            // a colliding chord would silently override another app's binding.
            if let conflict = shortcutConflict(name: name, tokens: appConfig.shortcut) {
                Label(conflict, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func shortcutConflict(name: String, tokens: [String]) -> String? {
        guard !tokens.isEmpty,
            let other = settings.conflictingApplication(for: tokens, ignoring: name)
        else { return nil }
        return "Also used by “\(other)”."
    }

    private func enabledBinding(name: String) -> Binding<Bool> {
        Binding(
            get: { settings.config.applications[name]?.enabled ?? true },
            set: { newValue in settings.update { $0.applications[name]?.enabled = newValue } }
        )
    }

    /// Binds just the shortcut of an existing app for the inline editor — reads the current tokens,
    /// writes captured ones back via `setApplicationShortcut` (leaving name / bundle / enabled intact).
    private func shortcutBinding(name: String) -> Binding<[String]> {
        Binding(
            get: { settings.config.applications[name]?.shortcut ?? [] },
            set: { settings.setApplicationShortcut($0, forName: name) }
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
        VStack(alignment: .leading, spacing: 0) {
            // Header: live icon preview + title, so picking an app gives instant feedback.
            HStack(spacing: 12) {
                appIconPreview
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.originalName == nil ? "Add Shortcut" : "Edit Shortcut")
                        .font(.title3.weight(.semibold))
                    Text(context.bundleId.isEmpty ? "Choose an application" : context.bundleId)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
            }
            .padding(20)

            Form {
                Section {
                    LabeledContent("Application") {
                        HStack {
                            appPickerMenu
                            Button("Browse…") { browseForApp() }
                        }
                    }
                    TextField("Display name", text: $context.name)
                    TextField("Bundle identifier", text: $context.bundleId)
                }
                Section {
                    LabeledContent("Shortcut") {
                        InlineShortcutEditor(tokens: $context.tokens)
                    }
                    Toggle("Enabled", isOn: $context.enabled)
                }
            }
            .formStyle(.grouped)

            // Warnings grouped: blocking (orange) first, advisory (secondary) after. Empty → no gap.
            if hasAnyWarning {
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
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding(20)
        }
        .frame(width: 460)
    }

    @ViewBuilder
    private var appIconPreview: some View {
        if let icon = AppIconProvider.icon(forBundleId: context.bundleId) {
            Image(nsImage: icon).resizable().frame(width: 40, height: 40)
        } else {
            // Branded placeholder (Shortcuts-pane blue) so the "choose an app" state reads as
            // intentional rather than a dead slot.
            AccentTile(symbol: "keyboard.fill", tint: .blue, size: 40)
        }
    }

    private var hasAnyWarning: Bool {
        shortcutConflict != nil || nameConflict != nil || systemShortcutWarning != nil
            || unresolvedBundle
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
        return "\(display) is a common system shortcut — Hither will override it everywhere."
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
