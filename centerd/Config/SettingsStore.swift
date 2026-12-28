import Foundation
import Observation
import os

/// Single `@Observable` source of truth shared between the SwiftUI Settings window, the Switcher
/// HUD, and the AppKit runtime services.
///
/// Any mutation here persists immediately to `~/.config/centerd/centerd.toml`, synchronizes
/// `SMAppService` and hot-reload watching, and broadcasts to runtime listeners. External file
/// edits flow back in via `TOMLConfigStore.onExternalChange` without causing write-reload loops.
@MainActor
@Observable
public final class SettingsStore {

    public private(set) var config: CenterdConfig
    public private(set) var lastConfigError: String?
    public private(set) var launchAtLoginStatus: LaunchAtLoginStatus

    @ObservationIgnored private let configStore: ConfigStore
    @ObservationIgnored private let launchAtLogin: LaunchAtLoginService
    @ObservationIgnored public var onConfigApplied: ((CenterdConfig) -> Void)?

    public var configFileURL: URL { configStore.fileURL }

    public init(configStore: ConfigStore, launchAtLogin: LaunchAtLoginService) {
        self.configStore = configStore
        self.launchAtLogin = launchAtLogin
        self.config = configStore.loadOrCreateDefault()
        self.lastConfigError = configStore.lastError
        self.launchAtLoginStatus = launchAtLogin.status

        configStore.onExternalChange = { [weak self] newConfig in
            self?.handleExternalReload(newConfig)
        }
        configStore.onErrorChange = { [weak self] error in
            self?.lastConfigError = error
        }

        syncWatcher()
        syncLaunchAtLogin(desired: config.general.launchAtLogin)
    }

    /// Forces an explicit reload from disk (e.g. menu bar "Reload Config").
    public func reloadFromDisk() {
        let loaded = configStore.reload()
        if loaded != config {
            handleExternalReload(loaded)
        } else {
            refreshLaunchAtLoginStatus()
            onConfigApplied?(config)
        }
    }

    /// Refreshes `SMAppService` status (e.g. when Settings becomes active after visiting System Settings).
    public func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = launchAtLogin.status
    }

    public func openLoginItemsSettings() {
        launchAtLogin.openLoginItemsSettings()
    }

    /// Applies an in-place mutation from the UI and persists atomically to `centerd.toml`.
    public func update(_ mutate: (inout CenterdConfig) -> Void) {
        let previous = config
        var next = config
        mutate(&next)
        next.ui.picker.showDelayMs = min(max(next.ui.picker.showDelayMs, 0), 1_000)
        next.ui.picker.actions.close = PickerActionsConfig.normalizeKey(next.ui.picker.actions.close)
        next.ui.picker.actions.minimize = PickerActionsConfig.normalizeKey(next.ui.picker.actions.minimize)
        next.ui.picker.actions.quit = PickerActionsConfig.normalizeKey(next.ui.picker.actions.quit)

        config = next
        persist(next)

        if next.general.launchAtLogin != previous.general.launchAtLogin {
            syncLaunchAtLogin(desired: next.general.launchAtLogin)
        }
        if next.general.hotReloadConfig != previous.general.hotReloadConfig {
            syncWatcher()
        }
        onConfigApplied?(next)
    }

    public func addBinding(_ binding: KeybindingConfig) {
        update { $0.keybindings.append(binding) }
    }

    public func updateBinding(_ binding: KeybindingConfig) {
        update { cfg in
            guard let index = cfg.keybindings.firstIndex(where: { $0.id == binding.id }) else { return }
            cfg.keybindings[index] = binding
        }
    }

    public func deleteBinding(id: UUID) {
        update { cfg in
            cfg.keybindings.removeAll { $0.id == id }
        }
    }

    public func setBindingEnabled(id: UUID, enabled: Bool) {
        update { cfg in
            guard let index = cfg.keybindings.firstIndex(where: { $0.id == id }) else { return }
            cfg.keybindings[index].enabled = enabled
        }
    }

    public func moveBindings(from offsets: IndexSet, to destination: Int) {
        update { cfg in
            moveItems(&cfg.keybindings, from: offsets, to: destination)
        }
    }

    /// Builds the active lookup table of enabled, valid bindings for `ShortcutTap`.
    public func activeShortcutBindings() -> [ParsedShortcut: ShortcutBinding] {
        var result: [ParsedShortcut: ShortcutBinding] = [:]
        for entry in config.keybindings where entry.enabled {
            guard let parsed = entry.parsedShortcut else {
                Log.shortcuts.warning("Skipping invalid shortcut for \(entry.name, privacy: .private): \(entry.shortcut, privacy: .public)")
                continue
            }
            if result[parsed] != nil {
                Log.shortcuts.warning("Duplicate shortcut \(parsed.displayString, privacy: .public); keeping first binding")
                continue
            }
            result[parsed] = ShortcutBinding(
                displayName: entry.name,
                bundleId: entry.bundleId,
                shortcut: parsed
            )
        }
        return result
    }

    /// Bundle identifiers of all enabled bindings (tracked by `WindowRegistry`).
    public func trackedBundleIds() -> Set<String> {
        return Set(config.keybindings.filter(\.enabled).map(\.bundleId))
    }

    // MARK: - Private helpers

    private func handleExternalReload(_ reloaded: CenterdConfig) {
        let previous = config
        var merged = reloaded
        // Preserve SwiftUI list IDs for matching entries so open Settings views stay smooth.
        var existingIdsByBundle: [String: [UUID]] = [:]
        for item in previous.keybindings {
            existingIdsByBundle[item.bundleId, default: []].append(item.id)
        }
        for idx in merged.keybindings.indices {
            let bid = merged.keybindings[idx].bundleId
            if var ids = existingIdsByBundle[bid], !ids.isEmpty {
                let preservedId = ids.removeFirst()
                existingIdsByBundle[bid] = ids
                let currentItem = merged.keybindings[idx]
                merged.keybindings[idx] = KeybindingConfig(
                    id: preservedId,
                    name: currentItem.name,
                    bundleId: currentItem.bundleId,
                    shortcut: currentItem.shortcut,
                    enabled: currentItem.enabled
                )
            }
        }

        config = merged
        if merged.general.launchAtLogin != previous.general.launchAtLogin {
            syncLaunchAtLogin(desired: merged.general.launchAtLogin)
        }
        syncWatcher()
        onConfigApplied?(merged)
    }

    private func persist(_ config: CenterdConfig) {
        do {
            try configStore.save(config)
            lastConfigError = nil
        } catch {
            let message = "Failed to save config: \(error.localizedDescription)"
            Log.config.error("\(message, privacy: .public)")
            lastConfigError = message
        }
    }

    private func syncWatcher() {
        if config.general.hotReloadConfig {
            configStore.startWatching()
        } else {
            configStore.stopWatching()
        }
    }

    private func syncLaunchAtLogin(desired: Bool) {
        do {
            try launchAtLogin.setEnabled(desired)
        } catch {
            Log.app.warning("SMAppService sync failed: \(error.localizedDescription, privacy: .public)")
        }
        launchAtLoginStatus = launchAtLogin.status
    }

    private func moveItems<T>(_ array: inout [T], from offsets: IndexSet, to destination: Int) {
        let moving = offsets.map { array[$0] }
        let removedBeforeDestination = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) {
            array.remove(at: index)
        }
        let insertIndex = max(0, min(destination - removedBeforeDestination, array.count))
        array.insert(contentsOf: moving, at: insertIndex)
    }
}
