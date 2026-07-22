import Foundation

/// Where the switcher HUD is placed when it appears.
public enum HUDPlacement: String, Codable, CaseIterable {

    /// The screen currently containing the mouse cursor (the historical default).
    case mouseScreen = "mouse-screen"

    /// The screen that owns the menu bar (the primary display).
    case menuBarScreen = "menu-bar-screen"

}

/// The color scheme used to render the switcher HUD.
public enum HUDTheme: String, Codable, CaseIterable {

    /// Follow the system appearance.
    case system

    case light

    case dark

}

/// The accent color used for the switcher HUD's selection highlight. `.system` follows the macOS
/// accent color; every other case pins a fixed color. The concrete `Color` mapping lives in the
/// settings layer (which imports SwiftUI), keeping this model `Foundation`-only.
public enum HUDTint: String, Codable, CaseIterable {
    case system, blue, purple, pink, red, orange, green, graphite
}

/// The HUD theming mode. `.followSystem` is the default and reproduces the native look (system glass /
/// materials + `HUDTint` accent + the light/dark `HUDTheme`). The other cases drive a full color theme
/// (gradient card, border, selection, text). `.custom` uses `Appearance.customThemeCode`. Stored as a
/// stable string id (tolerant-decoded), so adding/removing presets never breaks an older config — the
/// full `Theme` palettes live in the SwiftUI layer, keeping this model `Foundation`-only.
public enum ThemePreset: String, Codable, CaseIterable {
    case followSystem = "follow-system"
    // `allCases` order is the gallery order (Follow System first, Custom last): dark → vibrant → glass
    // → light. Raw values are stable ids; adding/removing presets never breaks an older config.
    case tokyoNight = "tokyo-night"
    case catppuccinMocha = "catppuccin-mocha"
    case gruvbox
    case everforest
    case kanagawa
    case monokaiPro = "monokai-pro"
    case solarizedDark = "solarized-dark"
    case synthwave
    case frostglass, emberglass, nightglass
    case catppuccinLatte = "catppuccin-latte"
    case rosePineDawn = "rose-pine-dawn"
    case solarizedLight = "solarized-light"
    case gruvboxLight = "gruvbox-light"
    case custom
}

/// Cosmetic tuning for the switcher HUD.
public struct Appearance: Codable, Equatable {

    /// A scale factor applied to the HUD (fonts, icon, spacing). `1.0` is the default size.
    var scale: Double

    /// The HUD color scheme.
    var theme: HUDTheme

    /// When `true`, long window titles are truncated in the middle rather than shown in full.
    var truncateTitles: Bool

    /// The accent color for the selection highlight in Follow System mode. `.system` follows the macOS
    /// accent color. Superseded by the theme's accent when a color theme is active.
    var accent: HUDTint

    /// The theming mode. `.followSystem` (default) is the native glass/materials look; other values
    /// drive a full color theme.
    var themePreset: ThemePreset

    /// The custom theme, stored as its shareable code string (`#RRGGBB,…`), used when
    /// `themePreset == .custom`. Kept as a string so this model stays `Foundation`-only.
    var customThemeCode: String?

    /// Overall card see-through amount, `0` (opaque) … `0.7`. Above `0` the card is drawn
    /// semi-transparent over a blurred backing, independent of the theme's own `translucent` flag.
    var transparency: Double

    static let `default` = Appearance(
        scale: 1.0, theme: .system, truncateTitles: true, accent: .system,
        themePreset: .followSystem, customThemeCode: nil, transparency: 0)

    init(
        scale: Double, theme: HUDTheme, truncateTitles: Bool, accent: HUDTint,
        themePreset: ThemePreset, customThemeCode: String?, transparency: Double = 0
    ) {
        self.scale = scale
        self.theme = theme
        self.truncateTitles = truncateTitles
        self.accent = accent
        self.themePreset = themePreset
        self.customThemeCode = customThemeCode
        self.transparency = transparency
    }

    enum CodingKeys: String, CodingKey {
        case scale
        case theme
        case truncateTitles = "truncate-titles"
        case accent
        case themePreset = "theme-preset"
        case customThemeCode = "custom-theme-code"
        case transparency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Appearance.default
        // Clamp scale on decode (the slider bounds it to 0.8...1.5, but a hand-edited file can carry
        // 0, a negative, or an absurd value that would render the HUD invisible or gigantic). Tolerant
        // to a wrong-typed value too, matching the enum fields below.
        self.scale =
            min(max((try? container.decodeIfPresent(Double.self, forKey: .scale)) ?? fallback.scale, 0.5), 3.0)
        // Decode tolerantly: an unrecognized raw value falls back to the default rather than
        // failing the whole document.
        if let raw = try? container.decodeIfPresent(String.self, forKey: .theme),
            let value = HUDTheme(rawValue: raw)
        {
            self.theme = value
        } else {
            self.theme = fallback.theme
        }
        self.truncateTitles =
            (try? container.decodeIfPresent(Bool.self, forKey: .truncateTitles)) ?? fallback.truncateTitles
        if let raw = try? container.decodeIfPresent(String.self, forKey: .accent),
            let value = HUDTint(rawValue: raw)
        {
            self.accent = value
        } else {
            self.accent = fallback.accent
        }
        if let raw = try? container.decodeIfPresent(String.self, forKey: .themePreset),
            let value = ThemePreset(rawValue: raw)
        {
            self.themePreset = value
        } else {
            self.themePreset = fallback.themePreset
        }
        self.customThemeCode =
            (try? container.decodeIfPresent(String.self, forKey: .customThemeCode)) ?? nil
        self.transparency =
            min(max((try? container.decodeIfPresent(Double.self, forKey: .transparency)) ?? 0, 0), 0.7)
    }

}

/// Optional keys that, while the HUD is open and the chord is held, act on the highlighted window.
/// Each is a single main-key character pressed alongside the same modifiers as the trigger.
public struct HUDActions: Codable, Equatable {

    /// Closes the highlighted window (e.g. `"w"`), or `nil` to disable.
    var closeWindow: String?

    /// Minimizes the highlighted window (e.g. `"m"`), or `nil` to disable.
    var minimizeWindow: String?

    /// Quits the target application (e.g. `"q"`), or `nil` to disable.
    var quitApp: String?

    static let `default` = HUDActions(closeWindow: nil, minimizeWindow: nil, quitApp: nil)

    init(closeWindow: String?, minimizeWindow: String?, quitApp: String?) {
        self.closeWindow = closeWindow
        self.minimizeWindow = minimizeWindow
        self.quitApp = quitApp
    }

    enum CodingKeys: String, CodingKey {
        case closeWindow = "close-window"
        case minimizeWindow = "minimize-window"
        case quitApp = "quit-app"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.closeWindow = try container.decodeIfPresent(String.self, forKey: .closeWindow)
        self.minimizeWindow = try container.decodeIfPresent(String.self, forKey: .minimizeWindow)
        self.quitApp = try container.decodeIfPresent(String.self, forKey: .quitApp)
    }

}

/// The user-configurable options controlling `Hither`'s behavior.
public struct Options: Codable, Equatable {

    /// When `true`, the mouse cursor is centered in the destination window after switching.
    /// When `false`, the mouse position is left untouched.
    var centerMouseCursor: Bool

    /// When `true`, a bound application that is not running is launched on trigger.
    var launchApplication: Bool

    /// When `true`, the configuration file is watched and reloaded automatically on change.
    var hotReloadConfig: Bool

    /// When `true`, `Hither` is registered to start automatically at login.
    var launchAtLogin: Bool

    /// When `true`, minimized windows are listed in the switcher and de-minimized on commit.
    var includeMinimizedWindows: Bool

    /// When `true`, holding Shift while tapping the main key cycles the selection upward.
    var reverseCycleWithShift: Bool

    /// How long (milliseconds) the chord must be held before the switcher HUD appears. A quick
    /// tap-and-release within this window commits immediately without ever showing the HUD.
    /// `0` shows the HUD instantly.
    var hudDisplayDelayMs: Int

    /// Which screen the switcher HUD is shown on.
    var hudPlacement: HUDPlacement

    /// Cosmetic tuning for the switcher HUD.
    var appearance: Appearance

    /// Optional in-HUD window actions.
    var actions: HUDActions

    /// When `true`, Hither checks GitHub for a newer release on launch and once a day, and notifies
    /// (installing is done via Homebrew or the releases page — Hither never self-modifies).
    var checkForUpdates: Bool

    static let `default` = Options(
        centerMouseCursor: true,
        launchApplication: true,
        hotReloadConfig: true,
        launchAtLogin: false,
        includeMinimizedWindows: true,
        reverseCycleWithShift: true,
        hudDisplayDelayMs: 200,
        hudPlacement: .mouseScreen,
        appearance: .default,
        actions: .default,
        checkForUpdates: true
    )

    init(
        centerMouseCursor: Bool,
        launchApplication: Bool,
        hotReloadConfig: Bool,
        launchAtLogin: Bool,
        includeMinimizedWindows: Bool,
        reverseCycleWithShift: Bool,
        hudDisplayDelayMs: Int,
        hudPlacement: HUDPlacement,
        appearance: Appearance,
        actions: HUDActions,
        checkForUpdates: Bool
    ) {
        self.centerMouseCursor = centerMouseCursor
        self.launchApplication = launchApplication
        self.hotReloadConfig = hotReloadConfig
        self.launchAtLogin = launchAtLogin
        self.includeMinimizedWindows = includeMinimizedWindows
        self.reverseCycleWithShift = reverseCycleWithShift
        self.hudDisplayDelayMs = hudDisplayDelayMs
        self.hudPlacement = hudPlacement
        self.appearance = appearance
        self.actions = actions
        self.checkForUpdates = checkForUpdates
    }

    enum CodingKeys: String, CodingKey {
        case centerMouseCursor = "center-mouse-cursor"
        case launchApplication = "launch-application"
        case hotReloadConfig = "hot-reload-config"
        case launchAtLogin = "launch-at-login"
        case includeMinimizedWindows = "include-minimized-windows"
        case reverseCycleWithShift = "reverse-cycle-with-shift"
        case hudDisplayDelayMs = "hud-display-delay-ms"
        case hudPlacement = "hud-placement"
        case appearance
        case actions
        case checkForUpdates = "check-for-updates"
    }

    /// Decodes tolerantly: any missing key falls back to its default, so partial or older
    /// config files continue to load rather than failing the whole document.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = Options.default
        // Every scalar decodes with `try?` so a wrong-typed value (e.g. `"scale": "big"` in a
        // hand-edited file) falls back to the default instead of throwing and discarding the whole
        // document — matching the tolerance the enum fields below already have.
        self.centerMouseCursor =
            (try? container.decodeIfPresent(Bool.self, forKey: .centerMouseCursor)) ?? d.centerMouseCursor
        self.launchApplication =
            (try? container.decodeIfPresent(Bool.self, forKey: .launchApplication)) ?? d.launchApplication
        self.hotReloadConfig =
            (try? container.decodeIfPresent(Bool.self, forKey: .hotReloadConfig)) ?? d.hotReloadConfig
        self.launchAtLogin =
            (try? container.decodeIfPresent(Bool.self, forKey: .launchAtLogin)) ?? d.launchAtLogin
        self.includeMinimizedWindows =
            (try? container.decodeIfPresent(Bool.self, forKey: .includeMinimizedWindows))
            ?? d.includeMinimizedWindows
        self.reverseCycleWithShift =
            (try? container.decodeIfPresent(Bool.self, forKey: .reverseCycleWithShift)) ?? d.reverseCycleWithShift
        self.hudDisplayDelayMs =
            (try? container.decodeIfPresent(Int.self, forKey: .hudDisplayDelayMs)) ?? d.hudDisplayDelayMs
        // Tolerant enum decode: an unrecognized placement (e.g. a value removed in a later
        // version) falls back to the default instead of discarding the entire configuration.
        if let raw = try? container.decodeIfPresent(String.self, forKey: .hudPlacement),
            let value = HUDPlacement(rawValue: raw)
        {
            self.hudPlacement = value
        } else {
            self.hudPlacement = d.hudPlacement
        }
        // Isolate the nested-struct decodes so a throw deep in one subtree can't nuke the whole document.
        self.appearance = (try? container.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
        self.actions = (try? container.decodeIfPresent(HUDActions.self, forKey: .actions)) ?? d.actions
        self.checkForUpdates =
            (try? container.decodeIfPresent(Bool.self, forKey: .checkForUpdates)) ?? d.checkForUpdates
    }

}

/// The configuration for a single bound application.
public struct ApplicationConfig: Codable, Equatable {

    /// The `CFBundleIdentifier` of the application to target (e.g. `com.google.Chrome`).
    var bundleId: String

    /// The shortcut tokens, e.g. `["control", "shift", "b"]`.
    /// All but the last token are modifiers; the last token is the main key.
    var shortcut: [String]

    /// When `false`, the binding is retained in the config but not installed.
    var enabled: Bool

    init(bundleId: String, shortcut: [String], enabled: Bool = true) {
        self.bundleId = bundleId
        self.shortcut = shortcut
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case bundleId = "bundle-id"
        case shortcut
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleId = try container.decode(String.self, forKey: .bundleId)
        self.shortcut = try container.decode([String].self, forKey: .shortcut)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

}

/// A shortcut bound to a Space (desktop or native-fullscreen app) by its left-to-right
/// Mission Control position (1 = leftmost).
public struct SpaceBinding: Codable, Equatable {

    /// The 1-based left-to-right Space position to switch to.
    var position: Int

    /// The shortcut tokens, e.g. `["control", "command", "1"]`.
    var shortcut: [String]

    /// When `false`, the binding is retained in the config but not installed.
    var enabled: Bool

    init(position: Int, shortcut: [String], enabled: Bool = true) {
        self.position = position
        self.shortcut = shortcut
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case position
        case shortcut
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.position = try container.decode(Int.self, forKey: .position)
        self.shortcut = try container.decode([String].self, forKey: .shortcut)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

}

/// How the Search Switcher orders results when the query is empty (while typing, the fuzzy ranker
/// decides order and this is ignored).
public enum PaletteSortOrder: String, Codable, CaseIterable {
    case appGrouped = "app-grouped"  // grouped by app name, then window title (default)
    case alphabetical  // every window by title, A to Z
    case mostUsed = "most-used"  // apps switched to most often first (from the local tally)
}

/// What the Search Switcher query is matched against.
public enum PaletteMatchScope: String, Codable, CaseIterable {
    case titleAndApp = "title-and-app"  // window title OR app name (default)
    case titleOnly = "title-only"
    case appOnly = "app-only"
}

/// The quick-switch command palette: a released-key hotkey that opens a searchable list of every
/// window across all apps. Complements the chord switcher (which stays keyboard-cycle-only).
public struct CommandPaletteConfig: Codable, Equatable {

    /// When `true`, the palette hotkey is installed.
    var enabled: Bool

    /// The hotkey tokens, e.g. `["option", "space"]` (last token is the main key; `"space"` allowed).
    var shortcut: [String]

    /// Which screen the palette appears on.
    var placement: HUDPlacement

    /// The palette's OWN appearance — independent of the switcher HUD's (theme, size, transparency).
    var appearance: Appearance

    /// Bundle identifiers whose windows are hidden from the Search Switcher list (an exclusion list).
    var excludedBundleIds: [String]

    /// How the list is ordered when the search field is empty.
    var sortOrder: PaletteSortOrder

    /// Which fields the typed query matches against.
    var matchScope: PaletteMatchScope

    /// Maximum windows shown in the list; `0` means no limit.
    var maxResults: Int

    static let `default` = CommandPaletteConfig(
        enabled: true, shortcut: ["option", "space"], placement: .mouseScreen, appearance: .default,
        excludedBundleIds: [], sortOrder: .appGrouped, matchScope: .titleAndApp, maxResults: 0)

    init(
        enabled: Bool, shortcut: [String], placement: HUDPlacement, appearance: Appearance,
        excludedBundleIds: [String] = [], sortOrder: PaletteSortOrder = .appGrouped,
        matchScope: PaletteMatchScope = .titleAndApp, maxResults: Int = 0
    ) {
        self.enabled = enabled
        self.shortcut = shortcut
        self.placement = placement
        self.appearance = appearance
        self.excludedBundleIds = excludedBundleIds
        self.sortOrder = sortOrder
        self.matchScope = matchScope
        self.maxResults = maxResults
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case shortcut
        case placement
        case appearance
        case excludedBundleIds = "excluded-bundle-ids"
        case sortOrder = "sort-order"
        case matchScope = "match-scope"
        case maxResults = "max-results"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = CommandPaletteConfig.default
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        self.shortcut = try container.decodeIfPresent([String].self, forKey: .shortcut) ?? d.shortcut
        if let raw = try? container.decodeIfPresent(String.self, forKey: .placement),
            let value = HUDPlacement(rawValue: raw)
        {
            self.placement = value
        } else {
            self.placement = d.placement
        }
        self.appearance = (try? container.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
        self.excludedBundleIds =
            (try? container.decodeIfPresent([String].self, forKey: .excludedBundleIds)) ?? d.excludedBundleIds
        if let raw = try? container.decodeIfPresent(String.self, forKey: .sortOrder),
            let value = PaletteSortOrder(rawValue: raw)
        {
            self.sortOrder = value
        } else {
            self.sortOrder = d.sortOrder
        }
        if let raw = try? container.decodeIfPresent(String.self, forKey: .matchScope),
            let value = PaletteMatchScope(rawValue: raw)
        {
            self.matchScope = value
        } else {
            self.matchScope = d.matchScope
        }
        // 0 (or non-positive) means unlimited; otherwise clamp to a sane range so a hand-edited file
        // can't set an absurd or list-breaking value.
        let rawMax = (try? container.decodeIfPresent(Int.self, forKey: .maxResults)) ?? d.maxResults
        self.maxResults = rawMax <= 0 ? 0 : min(max(rawMax, 5), 100)
    }

}

/// Wraps a `Decodable` so a per-entry decode failure yields `nil` instead of throwing. Used to decode
/// collections of user-editable entries leniently (one bad entry is dropped, the rest survive).
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// The root configuration model, decoded from `~/.config/hither/config.json`.
public struct Config: Codable, Equatable {

    var options: Options

    /// Bound applications, keyed by their display name (e.g. `"Google Chrome"`).
    var applications: [String: ApplicationConfig]

    /// Shortcuts bound to Spaces by left-to-right position.
    var spaces: [SpaceBinding]

    /// The quick-switch command palette hotkey.
    var palette: CommandPaletteConfig

    init(
        options: Options, applications: [String: ApplicationConfig], spaces: [SpaceBinding] = [],
        palette: CommandPaletteConfig = .default
    ) {
        self.options = options
        self.applications = applications
        self.spaces = spaces
        self.palette = palette
    }

    enum CodingKeys: String, CodingKey {
        case options
        case applications
        case spaces
        case palette
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.options = (try? container.decodeIfPresent(Options.self, forKey: .options)) ?? .default
        // Decode each application/space entry leniently: one malformed entry (a fat-fingered
        // `bundle-id` key, a missing `shortcut`) is dropped rather than failing the ENTIRE document —
        // config.json is a documented, hot-reloaded, hand-edited file, so a single typo must not wipe
        // every binding.
        let apps =
            (try? container.decodeIfPresent([String: Lenient<ApplicationConfig>].self, forKey: .applications))
            ?? [:]
        self.applications = apps.compactMapValues { $0.value }
        let sp = (try? container.decodeIfPresent([Lenient<SpaceBinding>].self, forKey: .spaces)) ?? []
        self.spaces = sp.compactMap { $0.value }
        self.palette = (try? container.decodeIfPresent(CommandPaletteConfig.self, forKey: .palette)) ?? .default
    }

    /// A safe default used before a config is loaded, or when loading fails.
    static let `default` = Config(options: .default, applications: [:], spaces: [])

}
