import Cocoa
import CoreGraphics

/// A shortcut parsed into a set of modifier flags plus a single main key.
///
/// The main key is matched against the *typed character* the keyboard event produces
/// for the current layout (rather than a fixed physical keycode), so bindings behave
/// correctly across non-US layouts.
nonisolated public struct ParsedShortcut: Hashable, Sendable {

    /// The modifier keys that must be held, as `CGEventFlags`, for matching tap events.
    let modifiers: CGEventFlags

    /// The lowercased main key character (e.g. `"b"`).
    let key: Character

    /// The same modifiers expressed as `NSEvent.ModifierFlags`, for display/debugging.
    let displayModifiers: NSEvent.ModifierFlags

    public static func == (lhs: ParsedShortcut, rhs: ParsedShortcut) -> Bool {
        return lhs.modifiers == rhs.modifiers && lhs.key == rhs.key
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(modifiers.rawValue)
        hasher.combine(key)
    }

}

/// The named non-printable keys Hither can bind — function keys, navigation, and editing keys that
/// have no readable single character. Each canonical token maps to the CHARACTER that
/// `charactersIgnoringModifiers` reports for that key (so the tap's existing typed-character matching
/// keeps working with no change) and to a readable display glyph. This is the single source of truth
/// shared by parsing, display, and the recorder.
nonisolated enum NamedKey {

    /// token → (character `charactersIgnoringModifiers` produces, display glyph).
    static let table: [String: (character: Character, glyph: String)] = [
        "space": (" ", "Space"),
        "tab": ("\u{0009}", "⇥"),
        "return": ("\u{000D}", "⏎"),
        "enter": ("\u{0003}", "⌤"),  // keypad enter
        "escape": ("\u{001B}", "⎋"),
        "delete": ("\u{007F}", "⌫"),  // backspace
        "forwarddelete": ("\u{F728}", "⌦"),
        "left": ("\u{F702}", "←"),
        "right": ("\u{F703}", "→"),
        "up": ("\u{F700}", "↑"),
        "down": ("\u{F701}", "↓"),
        "home": ("\u{F729}", "↖"),
        "end": ("\u{F72B}", "↘"),
        "pageup": ("\u{F72C}", "⇞"),
        "pagedown": ("\u{F72D}", "⇟"),
        "f1": ("\u{F704}", "F1"), "f2": ("\u{F705}", "F2"), "f3": ("\u{F706}", "F3"),
        "f4": ("\u{F707}", "F4"), "f5": ("\u{F708}", "F5"), "f6": ("\u{F709}", "F6"),
        "f7": ("\u{F70A}", "F7"), "f8": ("\u{F70B}", "F8"), "f9": ("\u{F70C}", "F9"),
        "f10": ("\u{F70D}", "F10"), "f11": ("\u{F70E}", "F11"), "f12": ("\u{F70F}", "F12"),
        "f13": ("\u{F710}", "F13"), "f14": ("\u{F711}", "F14"), "f15": ("\u{F712}", "F15"),
        "f16": ("\u{F713}", "F16"), "f17": ("\u{F714}", "F17"), "f18": ("\u{F715}", "F18"),
        "f19": ("\u{F716}", "F19"), "f20": ("\u{F717}", "F20"),
    ]

    /// Hardware key code → canonical token, used by the recorder to store a clean, readable token
    /// (e.g. `"f1"`, `"tab"`) instead of the raw non-printable character.
    static let tokenByKeyCode: [Int64: String] = [
        49: "space", 48: "tab", 36: "return", 76: "enter", 51: "delete", 117: "forwarddelete",
        123: "left", 124: "right", 126: "up", 125: "down",
        115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
        101: "f9", 109: "f10", 103: "f11", 111: "f12", 105: "f13", 107: "f14", 113: "f15",
        106: "f16", 64: "f17", 79: "f18", 80: "f19", 90: "f20",
    ]

    /// The matching character for a canonical token (`"spacebar"` aliases `"space"`), or `nil`.
    static func character(for token: String) -> Character? {
        table[token == "spacebar" ? "space" : token]?.character
    }

    /// The display glyph for a key character (reverse lookup), or `nil` for an ordinary printable key.
    static func glyph(for key: Character) -> String? {
        table.values.first { $0.character == key }?.glyph
    }

    /// The canonical token for a hardware key code, or `nil` if it isn't a named key.
    static func token(forKeyCode code: Int64) -> String? { tokenByKeyCode[code] }
}

nonisolated extension ParsedShortcut {

    /// The subset of `CGEventFlags` we consider significant when matching events.
    /// Other bits (caps lock, numeric pad, device-dependent flags) are ignored.
    static let significantMask: CGEventFlags = [.maskControl, .maskShift, .maskCommand, .maskAlternate]

    /// Parses shortcut tokens such as `["control", "shift", "b"]` into a `ParsedShortcut`.
    ///
    /// All but the last token are treated as modifiers; the last token is the main key.
    /// Returns `nil` if there is no main key, an unknown modifier token, the main key is not a
    /// single character, or there are **no modifiers**. A modifier-less binding is rejected on
    /// purpose: it would match a bare key press anywhere in the system, swallowing that key
    /// globally and (for multi-window apps) leaving the switcher stuck open until Escape.
    init?(tokens: [String]) {
        guard let rawKey = tokens.last, tokens.count >= 2 else { return nil }

        var cgFlags: CGEventFlags = []
        var nsFlags: NSEvent.ModifierFlags = []
        for token in tokens.dropLast() {
            switch token.lowercased() {
            case "control", "ctrl":
                cgFlags.insert(.maskControl)
                nsFlags.insert(.control)
            case "shift":
                cgFlags.insert(.maskShift)
                nsFlags.insert(.shift)
            case "command", "cmd":
                cgFlags.insert(.maskCommand)
                nsFlags.insert(.command)
            case "option", "opt", "alt":
                cgFlags.insert(.maskAlternate)
                nsFlags.insert(.option)
            default:
                return nil
            }
        }

        guard !cgFlags.isEmpty else { return nil }

        // Resolve the main key to the CHARACTER `charactersIgnoringModifiers` reports, so the tap's
        // typed-character matching works uniformly. A named token (`space`, `tab`, `f1`, `left`, …)
        // maps via `NamedKey`; otherwise the token must be a single character (an ordinary printable
        // key, or a legacy config that stored the raw non-printable character directly — still count 1).
        let lowerKey = rawKey.lowercased()
        let resolvedKey: Character
        if let named = NamedKey.character(for: lowerKey) {
            resolvedKey = named
        } else if lowerKey.count == 1, let c = lowerKey.first {
            resolvedKey = c
        } else {
            return nil
        }

        self.modifiers = cgFlags
        self.key = resolvedKey
        self.displayModifiers = nsFlags
    }

    /// Returns `true` if the given event flags match this shortcut's modifiers exactly,
    /// ignoring flags outside `significantMask`.
    func matches(flags: CGEventFlags) -> Bool {
        return flags.intersection(Self.significantMask) == modifiers
    }

    /// Serializes a captured chord into config tokens in a canonical modifier order, e.g.
    /// `⌃⇧B` → `["control", "shift", "b"]`. The main key is lowercased.
    static func tokens(modifiers: NSEvent.ModifierFlags, key: String) -> [String] {
        var tokens: [String] = []
        if modifiers.contains(.control) { tokens.append("control") }
        if modifiers.contains(.option) { tokens.append("option") }
        if modifiers.contains(.shift) { tokens.append("shift") }
        if modifiers.contains(.command) { tokens.append("command") }
        tokens.append(key.lowercased())
        return tokens
    }

    /// A human-readable representation of shortcut tokens using the standard modifier glyphs,
    /// e.g. `["control", "shift", "b"]` → `"⌃⇧B"`. Returns `nil` when the tokens are invalid.
    static func displayString(for tokens: [String]) -> String? {
        guard let parsed = ParsedShortcut(tokens: tokens) else { return nil }
        var result = ""
        if parsed.displayModifiers.contains(.control) { result += "⌃" }
        if parsed.displayModifiers.contains(.option) { result += "⌥" }
        if parsed.displayModifiers.contains(.shift) { result += "⇧" }
        if parsed.displayModifiers.contains(.command) { result += "⌘" }
        // A named key (space, tab, F1, arrows, …) renders as its readable glyph; an ordinary key
        // uppercases. This also fixes legacy bindings that stored the raw non-printable character,
        // since the reverse lookup maps that character back to a glyph.
        result += NamedKey.glyph(for: parsed.key) ?? String(parsed.key).uppercased()
        return result
    }

}
