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

/// Cosmetic tuning for the switcher HUD.
public struct Appearance: Codable, Equatable {

    /// A scale factor applied to the HUD (fonts, icon, spacing). `1.0` is the default size.
    var scale: Double

    /// The HUD color scheme.
    var theme: HUDTheme

    /// When `true`, long window titles are truncated in the middle rather than shown in full.
    var truncateTitles: Bool

    static let `default` = Appearance(scale: 1.0, theme: .system, truncateTitles: true)

    init(scale: Double, theme: HUDTheme, truncateTitles: Bool) {
        self.scale = scale
        self.theme = theme
        self.truncateTitles = truncateTitles
    }

    enum CodingKeys: String, CodingKey {
        case scale
        case theme
        case truncateTitles = "truncate-titles"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Appearance.default
        self.scale = try container.decodeIfPresent(Double.self, forKey: .scale) ?? fallback.scale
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
            try container.decodeIfPresent(Bool.self, forKey: .truncateTitles) ?? fallback.truncateTitles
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

/// The user-configurable options controlling `centerd`'s behavior.
public struct Options: Codable, Equatable {

    /// When `true`, the mouse cursor is centered in the destination window after switching.
    /// When `false`, the mouse position is left untouched.
    var centerMouseCursor: Bool

    /// When `true`, a bound application that is not running is launched on trigger.
    var launchApplication: Bool

    /// When `true`, the configuration file is watched and reloaded automatically on change.
    var hotReloadConfig: Bool

    /// When `true`, `centerd` is registered to start automatically at login.
    var launchAtLogin: Bool

    /// When `true`, minimized windows are listed in the switcher and de-minimized on commit.
    var includeMinimizedWindows: Bool

    /// When `true`, holding Shift while tapping the main key cycles the selection upward.
    var reverseCycleWithShift: Bool

    /// When `true`, typing while the switcher is open filters the window list by title.
    var typeToFilter: Bool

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

    static let `default` = Options(
        centerMouseCursor: true,
        launchApplication: true,
        hotReloadConfig: true,
        launchAtLogin: false,
        includeMinimizedWindows: true,
        reverseCycleWithShift: true,
        typeToFilter: true,
        hudDisplayDelayMs: 200,
        hudPlacement: .mouseScreen,
        appearance: .default,
        actions: .default
    )

    init(
        centerMouseCursor: Bool,
        launchApplication: Bool,
        hotReloadConfig: Bool,
        launchAtLogin: Bool,
        includeMinimizedWindows: Bool,
        reverseCycleWithShift: Bool,
        typeToFilter: Bool,
        hudDisplayDelayMs: Int,
        hudPlacement: HUDPlacement,
        appearance: Appearance,
        actions: HUDActions
    ) {
        self.centerMouseCursor = centerMouseCursor
        self.launchApplication = launchApplication
        self.hotReloadConfig = hotReloadConfig
        self.launchAtLogin = launchAtLogin
        self.includeMinimizedWindows = includeMinimizedWindows
        self.reverseCycleWithShift = reverseCycleWithShift
        self.typeToFilter = typeToFilter
        self.hudDisplayDelayMs = hudDisplayDelayMs
        self.hudPlacement = hudPlacement
        self.appearance = appearance
        self.actions = actions
    }

    enum CodingKeys: String, CodingKey {
        case centerMouseCursor = "center-mouse-cursor"
        case launchApplication = "launch-application"
        case hotReloadConfig = "hot-reload-config"
        case launchAtLogin = "launch-at-login"
        case includeMinimizedWindows = "include-minimized-windows"
        case reverseCycleWithShift = "reverse-cycle-with-shift"
        case typeToFilter = "type-to-filter"
        case hudDisplayDelayMs = "hud-display-delay-ms"
        case hudPlacement = "hud-placement"
        case appearance
        case actions
    }

    /// Decodes tolerantly: any missing key falls back to its default, so partial or older
    /// config files continue to load rather than failing the whole document.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = Options.default
        self.centerMouseCursor =
            try container.decodeIfPresent(Bool.self, forKey: .centerMouseCursor) ?? d.centerMouseCursor
        self.launchApplication =
            try container.decodeIfPresent(Bool.self, forKey: .launchApplication) ?? d.launchApplication
        self.hotReloadConfig =
            try container.decodeIfPresent(Bool.self, forKey: .hotReloadConfig) ?? d.hotReloadConfig
        self.launchAtLogin =
            try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.includeMinimizedWindows =
            try container.decodeIfPresent(Bool.self, forKey: .includeMinimizedWindows)
            ?? d.includeMinimizedWindows
        self.reverseCycleWithShift =
            try container.decodeIfPresent(Bool.self, forKey: .reverseCycleWithShift) ?? d.reverseCycleWithShift
        self.typeToFilter =
            try container.decodeIfPresent(Bool.self, forKey: .typeToFilter) ?? d.typeToFilter
        self.hudDisplayDelayMs =
            try container.decodeIfPresent(Int.self, forKey: .hudDisplayDelayMs) ?? d.hudDisplayDelayMs
        // Tolerant enum decode: an unrecognized placement (e.g. a value removed in a later
        // version) falls back to the default instead of discarding the entire configuration.
        if let raw = try? container.decodeIfPresent(String.self, forKey: .hudPlacement),
            let value = HUDPlacement(rawValue: raw)
        {
            self.hudPlacement = value
        } else {
            self.hudPlacement = d.hudPlacement
        }
        self.appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? d.appearance
        self.actions = try container.decodeIfPresent(HUDActions.self, forKey: .actions) ?? d.actions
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

/// The root configuration model, decoded from `~/.config/centerd/config.json`.
public struct Config: Codable, Equatable {

    var options: Options

    /// Bound applications, keyed by their display name (e.g. `"Google Chrome"`).
    var applications: [String: ApplicationConfig]

    init(options: Options, applications: [String: ApplicationConfig]) {
        self.options = options
        self.applications = applications
    }

    enum CodingKeys: String, CodingKey {
        case options
        case applications
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.options = try container.decodeIfPresent(Options.self, forKey: .options) ?? .default
        self.applications =
            try container.decodeIfPresent([String: ApplicationConfig].self, forKey: .applications) ?? [:]
    }

    /// A safe default used before a config is loaded, or when loading fails.
    static let `default` = Config(options: .default, applications: [:])

}
