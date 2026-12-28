import AppKit
import CoreGraphics
import Foundation

/// Modifier keys supported in `centerd` shortcuts.
nonisolated public struct ShortcutModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// Mask covering only the four standard modifier bits on `CGEventFlags`.
    public static let significantCGMask: CGEventFlags = [
        .maskControl,
        .maskAlternate,
        .maskShift,
        .maskCommand,
    ]

    public init(cgFlags: CGEventFlags) {
        var result: ShortcutModifiers = []
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        self = result
    }

    public init(nsFlags: NSEvent.ModifierFlags) {
        var result: ShortcutModifiers = []
        if nsFlags.contains(.control) { result.insert(.control) }
        if nsFlags.contains(.option) { result.insert(.option) }
        if nsFlags.contains(.shift) { result.insert(.shift) }
        if nsFlags.contains(.command) { result.insert(.command) }
        self = result
    }

    public var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.command) { flags.insert(.maskCommand) }
        return flags
    }

    /// Canonical TOML tokens in macOS display order (`control`, `option`, `shift`, `command`).
    public var tokens: [String] {
        var result: [String] = []
        if contains(.control) { result.append("control") }
        if contains(.option) { result.append("option") }
        if contains(.shift) { result.append("shift") }
        if contains(.command) { result.append("command") }
        return result
    }

    /// Standard macOS keycap modifier symbols (`⌃`, `⌥`, `⇧`, `⌘`).
    public var symbols: [String] {
        var result: [String] = []
        if contains(.control) { result.append("⌃") }
        if contains(.option) { result.append("⌥") }
        if contains(.shift) { result.append("⇧") }
        if contains(.command) { result.append("⌘") }
        return result
    }
}

/// A validated shortcut chord consisting of at least one modifier plus a normalized main key.
///
/// Modifier-less shortcuts are explicitly rejected so a binding can never hijack regular typing.
nonisolated public struct ParsedShortcut: Hashable, Sendable {
    public let modifiers: ShortcutModifiers

    /// Lowercased canonical key identifier (single printable char such as `"b"` or `"1"`, or a
    /// named key token such as `"space"`, `"tab"`, `"return"`, `"f5"`, `"up"`).
    public let key: String

    private static let namedKeyAliases: [String: String] = [
        "space": "space",
        "tab": "tab",
        "return": "return",
        "enter": "return",
        "escape": "escape",
        "esc": "escape",
        "delete": "delete",
        "backspace": "delete",
        "up": "up",
        "down": "down",
        "left": "left",
        "right": "right",
        "f1": "f1",
        "f2": "f2",
        "f3": "f3",
        "f4": "f4",
        "f5": "f5",
        "f6": "f6",
        "f7": "f7",
        "f8": "f8",
        "f9": "f9",
        "f10": "f10",
        "f11": "f11",
        "f12": "f12",
        "f13": "f13",
        "f14": "f14",
        "f15": "f15",
        "f16": "f16",
        "f17": "f17",
        "f18": "f18",
        "f19": "f19",
        "f20": "f20",
    ]

    private static let keyDisplayLabels: [String: String] = [
        "space": "Space",
        "tab": "⇥",
        "return": "↩",
        "escape": "⎋",
        "delete": "⌫",
        "up": "↑",
        "down": "↓",
        "left": "←",
        "right": "→",
    ]

    public init?(modifiers: ShortcutModifiers, key: String) {
        guard !modifiers.isEmpty, let normalized = Self.normalizeKey(key) else { return nil }
        self.modifiers = modifiers
        self.key = normalized
    }

    /// Parses tokens such as `["control", "shift", "b"]` or `["option", "1"]`.
    public init?(tokens: [String]) {
        guard tokens.count >= 2, let rawKey = tokens.last else { return nil }

        var parsedModifiers: ShortcutModifiers = []
        for token in tokens.dropLast() {
            switch token.trimmingCharacters(in: .whitespaces).lowercased() {
            case "control", "ctrl":
                parsedModifiers.insert(.control)
            case "option", "opt", "alt":
                parsedModifiers.insert(.option)
            case "shift":
                parsedModifiers.insert(.shift)
            case "command", "cmd":
                parsedModifiers.insert(.command)
            default:
                return nil
            }
        }

        guard !parsedModifiers.isEmpty, let normalizedKey = Self.normalizeKey(rawKey) else {
            return nil
        }

        self.modifiers = parsedModifiers
        self.key = normalizedKey
    }

    public static func normalizeKey(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let alias = namedKeyAliases[lower] {
            return alias
        }
        guard lower.count == 1 else { return nil }
        return lower
    }

    /// Canonical TOML tokens, e.g. `["control", "shift", "b"]`.
    public var tokens: [String] {
        modifiers.tokens + [key]
    }

    /// Keycap labels for UI display, e.g. `["⌃", "⇧", "B"]`.
    public var displayParts: [String] {
        let keyLabel = Self.keyDisplayLabels[key] ?? key.uppercased()
        return modifiers.symbols + [keyLabel]
    }

    public var displayString: String {
        displayParts.joined(separator: " ")
    }

    public func matches(cgFlags: CGEventFlags) -> Bool {
        return ShortcutModifiers(cgFlags: cgFlags) == modifiers
    }

    /// Returns `true` when `cgFlags` equals this shortcut's modifiers plus `.shift` (used for
    /// Shift reverse-cycling when the binding itself does not include `.shift`).
    public func matchesReverseCycle(cgFlags: CGEventFlags) -> Bool {
        guard !modifiers.contains(.shift) else { return false }
        return ShortcutModifiers(cgFlags: cgFlags) == modifiers.union(.shift)
    }
}

/// A resolved runtime binding pairing an enabled application entry with its parsed shortcut.
nonisolated public struct ShortcutBinding: Equatable, Sendable {
    public let displayName: String
    public let bundleId: String
    public let shortcut: ParsedShortcut

    public init(displayName: String, bundleId: String, shortcut: ParsedShortcut) {
        self.displayName = displayName
        self.bundleId = bundleId
        self.shortcut = shortcut
    }
}

/// Conflict diagnostics surfaced in the Settings UI and binding editor.
nonisolated public enum ShortcutWarning: Equatable, Identifiable, Sendable {
    case duplicate(otherApp: String)
    case reverseCycleOverlap(otherApp: String)
    case systemShortcut(description: String)

    public var id: String {
        switch self {
        case .duplicate(let app): return "dup:\(app)"
        case .reverseCycleOverlap(let app): return "rev:\(app)"
        case .systemShortcut(let desc): return "sys:\(desc)"
        }
    }

    public var isError: Bool {
        if case .duplicate = self { return true }
        return false
    }

    public var message: String {
        switch self {
        case .duplicate(let app):
            return "Duplicates the shortcut already assigned to \(app)."
        case .reverseCycleOverlap(let app):
            return "Overlaps with Shift reverse-cycling for \(app)."
        case .systemShortcut(let description):
            return "Conflicts with macOS shortcut (\(description))."
        }
    }
}

/// Analyzes shortcut collisions across bindings and well-known macOS system chords.
nonisolated public enum ShortcutConflictAnalyzer {

    private static let reservedSystemShortcuts: [ParsedShortcut: String] = {
        let entries: [([String], String)] = [
            (["command", "tab"], "App Switcher"),
            (["command", "shift", "tab"], "Reverse App Switcher"),
            (["command", "space"], "Spotlight"),
            (["command", "q"], "Quit Application"),
            (["command", "w"], "Close Window"),
            (["command", "h"], "Hide Application"),
            (["command", "m"], "Minimize Window"),
            (["command", "c"], "Copy"),
            (["command", "v"], "Paste"),
            (["command", "x"], "Cut"),
            (["command", "z"], "Undo"),
            (["command", "a"], "Select All"),
            (["command", "shift", "3"], "Screenshot"),
            (["command", "shift", "4"], "Selection Screenshot"),
            (["command", "shift", "5"], "Screenshot & Recording"),
            (["control", "command", "q"], "Lock Screen"),
            (["command", "option", "escape"], "Force Quit"),
        ]
        var map: [ParsedShortcut: String] = [:]
        for (tokens, description) in entries {
            if let shortcut = ParsedShortcut(tokens: tokens) {
                map[shortcut] = description
            }
        }
        return map
    }()

    /// Evaluates warnings for `shortcut` against all other enabled bindings (excluding `excludingId`).
    public static func warnings(
        for shortcut: ParsedShortcut,
        in bindings: [KeybindingConfig],
        excludingId: UUID? = nil
    ) -> [ShortcutWarning] {
        var warnings: [ShortcutWarning] = []

        for other in bindings where other.id != excludingId && other.enabled {
            guard let otherShortcut = other.parsedShortcut else { continue }
            if otherShortcut == shortcut {
                warnings.append(.duplicate(otherApp: other.name))
            } else if otherShortcut.key == shortcut.key {
                let isShiftPair =
                    (!shortcut.modifiers.contains(.shift) && shortcut.modifiers.union(.shift) == otherShortcut.modifiers)
                    || (!otherShortcut.modifiers.contains(.shift)
                        && otherShortcut.modifiers.union(.shift) == shortcut.modifiers)
                if isShiftPair {
                    warnings.append(.reverseCycleOverlap(otherApp: other.name))
                }
            }
        }

        if let description = reservedSystemShortcuts[shortcut] {
            warnings.append(.systemShortcut(description: description))
        }

        return warnings
    }
}
