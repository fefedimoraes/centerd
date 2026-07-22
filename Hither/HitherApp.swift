import AppKit
import SwiftUI

@main
struct HitherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
        }
        // Replace SwiftUI's auto-installed "Settings…" (⌘,) command. The default opens the Settings
        // SCENE's own window — a second settings window that bypasses `SettingsWindowController` and
        // its desktop-Space activation handling, so it overlays fullscreen apps. Route ⌘, through the
        // same `showSettingsWindow()` path the status-bar "Settings…" item uses instead, so there is
        // exactly one controlled settings window and the shortcut still works.
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    (NSApp.delegate as? AppDelegate)?.showSettingsWindow()
                }
                .keyboardShortcut(",")
            }
        }
    }
}

/// One-time migration of legacy "centerd.*" UserDefaults keys to their "hither.*" equivalents
/// after the rebrand. The old keys live in the pre-rebrand app's preferences domain
/// (`com.fefedimoraes.centerd`, i.e. ~/Library/Preferences/com.fefedimoraes.centerd.plist) — the
/// renamed bundle's standard defaults never consult that domain, so it must be read explicitly.
/// Each value is copied only when the new key is absent, and the old domain is left untouched.
/// A marker key makes the whole pass run exactly once — without it, clearing a new key later
/// (e.g. SwitchStats.reset) would resurrect the old value on the next launch. Idempotent and
/// cheap, so every reader can call it before its first read.
enum LegacyDefaults {

    static let legacyDomain = "com.fefedimoraes.centerd"

    /// ".v2" because pre-release dev builds ran a broken pass (it read the legacy keys from the
    /// NEW domain, found nothing, and still set the v1 marker). Bumping the key lets the corrected
    /// pass run once on machines that ran such a build; the `hither.* == nil` guard below keeps it
    /// from overwriting anything written since.
    private static let migratedKey = "hither.didMigrateLegacyDefaults.v2"

    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migratedKey) else { return }
        let legacyValues = defaults.persistentDomain(forName: legacyDomain) ?? [:]
        for key in ["lastShownWhatsNewVersion", "skippedUpdateVersion", "switchCounts", "switchTotal"] {
            guard defaults.object(forKey: "hither.\(key)") == nil,
                let legacy = legacyValues["centerd.\(key)"]
            else { continue }
            defaults.set(legacy, forKey: "hither.\(key)")
        }
        defaults.set(true, forKey: migratedKey)
    }

}
