import Combine
import Foundation
import SwiftUI

/// The single in-memory source of truth for configuration, shared by the AppKit side
/// (`AppDelegate`) and the SwiftUI settings window.
///
/// It owns the `ConfigStore`, keeps a published `config` in sync with the file (including external
/// hot-reload edits), and persists any in-app edit atomically. Mutations flow one way: `update`
/// transforms a copy and saves it; the store's change callback then refreshes `config` and notifies
/// `onConfigChanged`, so there is exactly one apply path regardless of edit source.
@MainActor
final class SettingsStore: ObservableObject {

    static let shared = SettingsStore()

    /// The underlying store, exposed so `SwitcherController` can read live options through the same
    /// `ConfigStore` instance the settings window writes to.
    let configStore: ConfigStore

    @Published private(set) var config: Config

    /// Invoked whenever the effective configuration changes (in-app edit or external file change),
    /// after `config` is refreshed. `AppDelegate` uses this to re-apply bindings and side effects.
    var onConfigChanged: ((Config) -> Void)?

    var fileURL: URL { configStore.fileURL }

    /// - Parameter configStore: The backing store; defaults to a `FileConfigStore` when `nil`.
    ///   (Constructed inside the body because default arguments are evaluated in a nonisolated
    ///   context, while `FileConfigStore.init` is MainActor-isolated.)
    init(configStore: ConfigStore? = nil) {
        let configStore = configStore ?? FileConfigStore()
        self.configStore = configStore
        configStore.createDefaultIfMissing()
        configStore.reload()
        self.config = configStore.current

        configStore.onChange = { [weak self] newConfig in
            guard let self else { return }
            self.config = newConfig
            self.reconcileWatching(newConfig)
            self.onConfigChanged?(newConfig)
        }
        configStore.startWatching()
    }

    /// Re-reads the file from disk (used by the "Reload Config" menu item).
    func reload() {
        configStore.reload()
    }

    func stopWatching() {
        configStore.stopWatching()
    }

    /// Starts or stops file watching to match the current hot-reload option (idempotent).
    private func reconcileWatching(_ config: Config) {
        if config.options.hotReloadConfig {
            configStore.startWatching()
        } else {
            configStore.stopWatching()
        }
    }

    /// Writes the current configuration to a user-chosen file as pretty, key-sorted JSON (the same
    /// format as the live config file), for the "Export Settings…" backup action.
    func exportConfig(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(config).write(to: url)
    }

    /// Reads a previously-exported config file and applies it (tolerant decode drops any bad entries).
    /// Returns `false` only when the file isn't readable or isn't valid JSON at all.
    @discardableResult
    func importConfig(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
            let imported = try? JSONDecoder().decode(Config.self, from: data)
        else { return false }
        configStore.save(imported)
        return true
    }

    /// Mutates the configuration through a copy and persists it. No-op if nothing changed.
    func update(_ transform: (inout Config) -> Void) {
        var updated = config
        transform(&updated)
        guard updated != config else { return }
        configStore.save(updated)
    }

    // MARK: - Binding helpers for SwiftUI

    /// A binding to a single option, persisting on every change.
    func optionBinding<Value>(_ keyPath: WritableKeyPath<Options, Value>) -> Binding<Value> {
        Binding(
            get: { self.config.options[keyPath: keyPath] },
            set: { newValue in self.update { $0.options[keyPath: keyPath] = newValue } }
        )
    }

    /// Whether the Search Switch hotkey is installed.
    var paletteEnabledBinding: Binding<Bool> {
        Binding(
            get: { self.config.palette.enabled },
            set: { newValue in self.update { $0.palette.enabled = newValue } }
        )
    }

    /// The Search Switch hotkey tokens (editable via the inline recorder).
    var paletteShortcutBinding: Binding<[String]> {
        Binding(
            get: { self.config.palette.shortcut },
            set: { newValue in self.update { $0.palette.shortcut = newValue } }
        )
    }

    /// A binding to one Search Switch config option.
    func paletteBinding<Value>(_ keyPath: WritableKeyPath<CommandPaletteConfig, Value>) -> Binding<Value> {
        Binding(
            get: { self.config.palette[keyPath: keyPath] },
            set: { newValue in self.update { $0.palette[keyPath: keyPath] = newValue } }
        )
    }

    // MARK: - Application bindings

    /// The bound applications sorted by display name, for stable list rendering.
    var sortedApplications: [(name: String, config: ApplicationConfig)] {
        config.applications
            .map { (name: $0.key, config: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func upsertApplication(name: String, config appConfig: ApplicationConfig, replacing previousName: String? = nil) {
        update {
            if let previousName, previousName != name {
                $0.applications.removeValue(forKey: previousName)
            }
            $0.applications[name] = appConfig
        }
    }

    func removeApplication(name: String) {
        update { $0.applications.removeValue(forKey: name) }
    }

    /// Sets just the shortcut of an existing bound app, leaving its name / bundle id / enabled state
    /// intact. Backs the one-click inline shortcut editing in the Shortcuts tab (mirrors
    /// `setSpaceShortcut`), so changing a shortcut never requires opening the editor sheet.
    func setApplicationShortcut(_ tokens: [String], forName name: String) {
        update { $0.applications[name]?.shortcut = tokens }
    }

    // MARK: - Space bindings, keyed by position (used by the redesigned Desktops tab)

    /// The binding for a given 1-based desktop position, if one exists.
    func spaceBinding(forPosition position: Int) -> SpaceBinding? {
        config.spaces.first { $0.position == position }
    }

    /// Sets (or clears, when `tokens` is empty) the shortcut for a desktop position, upserting the
    /// binding so the UI never has to manage array indices or half-built rows.
    func setSpaceShortcut(_ tokens: [String], forPosition position: Int) {
        update {
            if tokens.isEmpty {
                $0.spaces.removeAll { $0.position == position }
            } else if let index = $0.spaces.firstIndex(where: { $0.position == position }) {
                $0.spaces[index].shortcut = tokens
            } else {
                $0.spaces.append(SpaceBinding(position: position, shortcut: tokens, enabled: true))
            }
        }
    }

    func setSpaceEnabled(_ enabled: Bool, forPosition position: Int) {
        update {
            if let index = $0.spaces.firstIndex(where: { $0.position == position }) {
                $0.spaces[index].enabled = enabled
            }
        }
    }

    func removeSpaceBinding(forPosition position: Int) {
        update { $0.spaces.removeAll { $0.position == position } }
    }

    /// Assigns Ctrl+Cmd+1…9 to desktop positions that don't already have a binding — a one-tap
    /// sensible default matching Hither's headline feature. Never overwrites an existing binding or a
    /// shortcut already used elsewhere. Bounded by `liveCount` (clamped to 9) so it never creates
    /// bindings for desktops that don't exist yet, which would immediately show up as orphaned
    /// "Unavailable positions".
    func applyDefaultSpaceShortcuts(upTo liveCount: Int) {
        let maxPosition = min(9, liveCount)
        guard maxPosition >= 1 else { return }
        update {
            for position in 1...maxPosition {
                guard !$0.spaces.contains(where: { $0.position == position }) else { continue }
                let tokens = ["control", "command", String(position)]
                guard let candidate = ParsedShortcut(tokens: tokens) else { continue }
                let taken =
                    $0.applications.values.contains {
                        ParsedShortcut(tokens: $0.shortcut) == candidate
                    }
                    || $0.spaces.contains { ParsedShortcut(tokens: $0.shortcut) == candidate }
                guard !taken else { continue }
                $0.spaces.append(SpaceBinding(position: position, shortcut: tokens, enabled: true))
            }
        }
    }

    /// Conflict label for a shortcut, excluding the Space binding at `ignoringPosition`.
    func conflictingBinding(for tokens: [String], ignoringPosition: Int) -> String? {
        guard let candidate = ParsedShortcut(tokens: tokens) else { return nil }
        for (name, appConfig) in config.applications {
            if let existing = ParsedShortcut(tokens: appConfig.shortcut), existing == candidate {
                return name
            }
        }
        for binding in config.spaces where binding.position != ignoringPosition {
            if let existing = ParsedShortcut(tokens: binding.shortcut), existing == candidate {
                return "Desktop \(binding.position)"
            }
        }
        return nil
    }

    /// Returns the display name of an existing binding that already uses the given shortcut tokens,
    /// excluding `ignoring` (the entry being edited). Used for duplicate-conflict warnings.
    func conflictingApplication(for tokens: [String], ignoring: String?) -> String? {
        guard let candidate = ParsedShortcut(tokens: tokens) else { return nil }
        for (name, appConfig) in config.applications where name != ignoring {
            if let existing = ParsedShortcut(tokens: appConfig.shortcut), existing == candidate {
                return name
            }
        }
        return nil
    }

}
