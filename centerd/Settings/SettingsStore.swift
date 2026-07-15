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

    init(configStore: ConfigStore = FileConfigStore()) {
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
