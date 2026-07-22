import AppKit
import CoreGraphics
import Testing

@testable import Hither

@Suite struct ModifiersTests {

    // MARK: - Round-trips

    @Test func tokensSerializeInCanonicalOrderAndLowercase() {
        let tokens = ParsedShortcut.tokens(modifiers: [.shift, .control], key: "B")
        #expect(tokens == ["control", "shift", "b"])
    }

    @Test func tokensParseAndDisplayRoundTrip() {
        let tokens = ParsedShortcut.tokens(modifiers: [.control, .shift], key: "b")
        let parsed = ParsedShortcut(tokens: tokens)
        #expect(parsed != nil)
        #expect(parsed?.key == "b")
        #expect(parsed?.displayModifiers == [.control, .shift])
        #expect(ParsedShortcut.displayString(for: tokens) == "⌃⇧B")
    }

    @Test func allFourModifiersDisplayInGlyphOrder() {
        let tokens = ParsedShortcut.tokens(modifiers: [.command, .option, .control, .shift], key: "k")
        #expect(ParsedShortcut.displayString(for: tokens) == "⌃⌥⇧⌘K")
    }

    @Test func namedKeyRoundTripsThroughDisplayString() {
        #expect(ParsedShortcut.displayString(for: ["option", "space"]) == "⌥Space")
        #expect(ParsedShortcut.displayString(for: ["control", "f1"]) == "⌃F1")
        #expect(ParsedShortcut.displayString(for: ["command", "left"]) == "⌘←")
    }

    @Test func modifierAliasesParse() {
        for alias in [["ctrl", "b"], ["cmd", "b"], ["opt", "b"], ["alt", "b"]] {
            #expect(ParsedShortcut(tokens: alias) != nil, "\(alias) should parse")
        }
    }

    // MARK: - Rejection

    @Test func modifierLessBindingIsRejected() {
        #expect(ParsedShortcut(tokens: ["b"]) == nil)
        #expect(ParsedShortcut(tokens: []) == nil)
        #expect(ParsedShortcut(tokens: ["escape"]) == nil)
    }

    @Test func unknownModifierIsRejected() {
        #expect(ParsedShortcut(tokens: ["hyper", "b"]) == nil)
    }

    @Test func multiCharacterUnnamedKeyIsRejected() {
        #expect(ParsedShortcut(tokens: ["control", "abc"]) == nil)
        #expect(ParsedShortcut.displayString(for: ["control", "abc"]) == nil)
    }

    // MARK: - Flag matching

    @Test func matchesIgnoresInsignificantFlags() {
        let parsed = ParsedShortcut(tokens: ["control", "shift", "b"])!
        let exact: CGEventFlags = [.maskControl, .maskShift]
        #expect(parsed.matches(flags: exact))
        // Caps lock is outside the significant mask and must not break matching.
        #expect(parsed.matches(flags: exact.union(.maskAlphaShift)))
        // An extra significant modifier is a different chord.
        #expect(!parsed.matches(flags: exact.union(.maskCommand)))
        #expect(!parsed.matches(flags: [.maskControl]))
    }

    // MARK: - NamedKey table

    @Test func namedKeyTokenAndGlyphMapping() {
        #expect(NamedKey.character(for: "space") == " ")
        #expect(NamedKey.character(for: "spacebar") == " ")  // documented alias
        #expect(NamedKey.character(for: "f1") == "\u{F704}")
        #expect(NamedKey.character(for: "nosuchkey") == nil)
        #expect(NamedKey.glyph(for: " ") == "Space")
        #expect(NamedKey.glyph(for: "\u{F702}") == "←")
        #expect(NamedKey.glyph(for: "b") == nil)  // ordinary printable key has no glyph
        #expect(NamedKey.token(forKeyCode: 49) == "space")
        #expect(NamedKey.token(forKeyCode: 122) == "f1")
        #expect(NamedKey.token(forKeyCode: 0) == nil)  // 'a' is not a named key
    }

    @Test func everyTableEntryRoundTripsToItsGlyph() {
        for (token, entry) in NamedKey.table {
            #expect(NamedKey.character(for: token) == entry.character, "token \(token)")
            #expect(NamedKey.glyph(for: entry.character) == entry.glyph, "token \(token)")
        }
    }

}
