import Foundation

/// Top-level `centerd` configuration decoded from `~/.config/centerd/centerd.toml`.
nonisolated public struct CenterdConfig: Equatable, Sendable {
    public var general: GeneralConfig
    public var ui: UIConfig
    public var keybindings: [KeybindingConfig]

    public init(
        general: GeneralConfig = GeneralConfig(),
        ui: UIConfig = UIConfig(),
        keybindings: [KeybindingConfig] = []
    ) {
        self.general = general
        self.ui = ui
        self.keybindings = keybindings
    }

    public static let `default` = CenterdConfig()

    /// Decodes a `CenterdConfig` from a parsed `TOMLDocument`, falling back to defaults for
    /// missing sections, missing keys, or unrecognized enum values.
    public init(document: TOMLDocument) {
        let generalTable = document.table(at: "general") ?? [:]
        self.general = GeneralConfig(
            centerMouseCursor: generalTable["center_mouse_cursor"]?.boolValue ?? true,
            launchApplication: generalTable["launch_application"]?.boolValue ?? true,
            hotReloadConfig: generalTable["hot_reload_config"]?.boolValue ?? true,
            launchAtLogin: generalTable["launch_at_login"]?.boolValue ?? false,
            includeMinimizedWindows: generalTable["include_minimized_windows"]?.boolValue ?? true
        )

        let pickerTable = document.table(at: "ui", "picker") ?? [:]
        let actionsTable = document.table(at: "ui", "picker", "actions") ?? [:]

        let rawDelay = pickerTable["show_delay_ms"]?.intValue ?? PickerUIConfig.defaultShowDelayMs
        let clampedDelay = min(max(rawDelay, 0), 1_000)

        let actions = PickerActionsConfig(
            close: PickerActionsConfig.normalizeKey(actionsTable["close"]?.stringValue ?? "w"),
            minimize: PickerActionsConfig.normalizeKey(actionsTable["minimize"]?.stringValue ?? "m"),
            quit: PickerActionsConfig.normalizeKey(actionsTable["quit"]?.stringValue ?? "q")
        )

        let picker = PickerUIConfig(
            size: pickerTable["size"]?.stringValue.flatMap(PickerSize.init(rawValue:)) ?? .regular,
            appearance: pickerTable["appearance"]?.stringValue.flatMap(PickerAppearance.init(rawValue:)) ?? .system,
            truncation: pickerTable["truncation"]?.stringValue.flatMap(TitleTruncation.init(rawValue:)) ?? .middle,
            screen: pickerTable["screen"]?.stringValue.flatMap(PickerScreen.init(rawValue:)) ?? .cursor,
            position: pickerTable["position"]?.stringValue.flatMap(PickerPosition.init(rawValue:)) ?? .center,
            showDelayMs: clampedDelay,
            actions: actions
        )
        self.ui = UIConfig(picker: picker)

        let bindingTables = document.tableArray(at: "keybindings") ?? []
        self.keybindings = bindingTables.compactMap { entry -> KeybindingConfig? in
            guard let bundleId = entry["bundle_id"]?.stringValue, !bundleId.isEmpty else { return nil }
            let name = entry["name"]?.stringValue ?? bundleId
            let shortcut = entry["shortcut"]?.stringArrayValue ?? []
            let enabled = entry["enabled"]?.boolValue ?? true
            return KeybindingConfig(
                name: name,
                bundleId: bundleId,
                shortcut: shortcut,
                enabled: enabled
            )
        }
    }
}

/// General agent behavior toggles (`[general]`).
nonisolated public struct GeneralConfig: Equatable, Sendable {
    public var centerMouseCursor: Bool
    public var launchApplication: Bool
    public var hotReloadConfig: Bool
    public var launchAtLogin: Bool
    public var includeMinimizedWindows: Bool

    public init(
        centerMouseCursor: Bool = true,
        launchApplication: Bool = true,
        hotReloadConfig: Bool = true,
        launchAtLogin: Bool = false,
        includeMinimizedWindows: Bool = true
    ) {
        self.centerMouseCursor = centerMouseCursor
        self.launchApplication = launchApplication
        self.hotReloadConfig = hotReloadConfig
        self.launchAtLogin = launchAtLogin
        self.includeMinimizedWindows = includeMinimizedWindows
    }
}

/// Root UI settings namespace (`[ui]`).
nonisolated public struct UIConfig: Equatable, Sendable {
    public var picker: PickerUIConfig

    public init(picker: PickerUIConfig = PickerUIConfig()) {
        self.picker = picker
    }
}

/// Visual size preset for the window switcher HUD.
nonisolated public enum PickerSize: String, CaseIterable, Equatable, Identifiable, Sendable {
    case compact
    case regular
    case large

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .regular: return "Regular"
        case .large: return "Large"
        }
    }

    public var panelWidth: CGFloat {
        switch self {
        case .compact: return 310
        case .regular: return 380
        case .large: return 460
        }
    }

    public var iconSize: CGFloat {
        switch self {
        case .compact: return 20
        case .regular: return 24
        case .large: return 28
        }
    }

    public var verticalPadding: CGFloat {
        switch self {
        case .compact: return 4
        case .regular: return 6
        case .large: return 8
        }
    }
}

/// Color appearance override for the window switcher HUD.
nonisolated public enum PickerAppearance: String, CaseIterable, Equatable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// How long window titles are truncated inside the switcher HUD.
nonisolated public enum TitleTruncation: String, CaseIterable, Equatable, Identifiable, Sendable {
    case head
    case middle
    case tail

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .head: return "Start (…end)"
        case .middle: return "Middle (st…nd)"
        case .tail: return "End (start…)"
        }
    }
}

/// Which display hosts the switcher HUD.
nonisolated public enum PickerScreen: String, CaseIterable, Equatable, Identifiable, Sendable {
    case cursor
    case focused
    case primary

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cursor: return "Mouse Cursor"
        case .focused: return "Focused Display"
        case .primary: return "Primary Display"
        }
    }
}

/// Vertical alignment of the switcher HUD on the chosen display.
nonisolated public enum PickerPosition: String, CaseIterable, Equatable, Identifiable, Sendable {
    case top
    case center
    case bottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .top: return "Top"
        case .center: return "Center"
        case .bottom: return "Bottom"
        }
    }
}

/// Configurable single-character action keys inside the switcher HUD (`[ui.picker.actions]`).
/// An empty string disables that action.
nonisolated public struct PickerActionsConfig: Equatable, Sendable {
    public var close: String
    public var minimize: String
    public var quit: String

    public init(close: String = "w", minimize: String = "m", quit: String = "q") {
        self.close = Self.normalizeKey(close)
        self.minimize = Self.normalizeKey(minimize)
        self.quit = Self.normalizeKey(quit)
    }

    public static func normalizeKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count == 1 else { return "" }
        return trimmed
    }
}

/// Appearance, placement, timing, and action settings for the switcher HUD (`[ui.picker]`).
nonisolated public struct PickerUIConfig: Equatable, Sendable {
    public static let defaultShowDelayMs = 120

    public var size: PickerSize
    public var appearance: PickerAppearance
    public var truncation: TitleTruncation
    public var screen: PickerScreen
    public var position: PickerPosition
    public var showDelayMs: Int
    public var actions: PickerActionsConfig

    public init(
        size: PickerSize = .regular,
        appearance: PickerAppearance = .system,
        truncation: TitleTruncation = .middle,
        screen: PickerScreen = .cursor,
        position: PickerPosition = .center,
        showDelayMs: Int = PickerUIConfig.defaultShowDelayMs,
        actions: PickerActionsConfig = PickerActionsConfig()
    ) {
        self.size = size
        self.appearance = appearance
        self.truncation = truncation
        self.screen = screen
        self.position = position
        self.showDelayMs = min(max(showDelayMs, 0), 1_000)
        self.actions = actions
    }
}

/// A single application shortcut entry (`[[keybindings]]`).
nonisolated public struct KeybindingConfig: Identifiable, Equatable, Sendable {
    /// Ephemeral UI identity; excluded from `Equatable` and TOML serialization.
    public let id: UUID
    public var name: String
    public var bundleId: String
    public var shortcut: [String]
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        bundleId: String,
        shortcut: [String],
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.bundleId = bundleId
        self.shortcut = shortcut
        self.enabled = enabled
    }

    public static func == (lhs: KeybindingConfig, rhs: KeybindingConfig) -> Bool {
        return lhs.name == rhs.name
            && lhs.bundleId == rhs.bundleId
            && lhs.shortcut == rhs.shortcut
            && lhs.enabled == rhs.enabled
    }

    public var parsedShortcut: ParsedShortcut? {
        ParsedShortcut(tokens: shortcut)
    }
}
