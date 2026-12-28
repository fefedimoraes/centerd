import XCTest

@testable import centerd

final class ShortcutTests: XCTestCase {

    func testParsesModifierAliasesDigitsAndNamedKeys() {
        let chrome = ParsedShortcut(tokens: ["ctrl", "shift", "b"])
        XCTAssertNotNil(chrome)
        XCTAssertEqual(chrome?.modifiers, [.control, .shift])
        XCTAssertEqual(chrome?.key, "b")
        XCTAssertEqual(chrome?.tokens, ["control", "shift", "b"])
        XCTAssertEqual(chrome?.displayParts, ["⌃", "⇧", "B"])

        let digit = ParsedShortcut(tokens: ["alt", "1"])
        XCTAssertNotNil(digit)
        XCTAssertEqual(digit?.modifiers, [.option])
        XCTAssertEqual(digit?.key, "1")
        XCTAssertEqual(digit?.tokens, ["option", "1"])

        let enter = ParsedShortcut(tokens: ["cmd", "enter"])
        XCTAssertNotNil(enter)
        XCTAssertEqual(enter?.key, "return")
        XCTAssertEqual(enter?.displayParts, ["⌘", "↩"])
    }

    func testRejectsModifierLessAndInvalidShortcuts() {
        XCTAssertNil(ParsedShortcut(tokens: []))
        XCTAssertNil(ParsedShortcut(tokens: ["b"]))
        XCTAssertNil(ParsedShortcut(tokens: ["1"]))
        XCTAssertNil(ParsedShortcut(tokens: ["super", "b"]))
        XCTAssertNil(ParsedShortcut(tokens: ["control", "ab"]))
        XCTAssertNil(ParsedShortcut(modifiers: [], key: "b"))
    }

    func testMatchesReverseCycleOnlyWhenShiftNotInBinding() {
        let noShift = ParsedShortcut(tokens: ["control", "b"])!
        XCTAssertTrue(noShift.matches(cgFlags: [.maskControl]))
        XCTAssertTrue(noShift.matchesReverseCycle(cgFlags: [.maskControl, .maskShift]))
        XCTAssertFalse(noShift.matchesReverseCycle(cgFlags: [.maskControl]))

        let withShift = ParsedShortcut(tokens: ["control", "shift", "b"])!
        XCTAssertFalse(withShift.matchesReverseCycle(cgFlags: [.maskControl, .maskShift]))
    }

    func testConflictAnalyzerDetectsDuplicatesShiftOverlapsAndSystemShortcuts() {
        let chromeId = UUID()
        let safariId = UUID()
        let disabledId = UUID()

        let bindings = [
            KeybindingConfig(id: chromeId, name: "Google Chrome", bundleId: "com.google.Chrome", shortcut: ["control", "b"], enabled: true),
            KeybindingConfig(id: safariId, name: "Safari", bundleId: "com.apple.Safari", shortcut: ["control", "shift", "b"], enabled: true),
            KeybindingConfig(id: disabledId, name: "Disabled App", bundleId: "com.example.Disabled", shortcut: ["control", "b"], enabled: false),
        ]

        // Exact duplicate of enabled Chrome binding (ignores disabled binding).
        let dupWarnings = ShortcutConflictAnalyzer.warnings(
            for: ParsedShortcut(tokens: ["control", "b"])!,
            in: bindings,
            excludingId: nil
        )
        XCTAssertTrue(dupWarnings.contains(.duplicate(otherApp: "Google Chrome")))
        XCTAssertTrue(dupWarnings.contains(.reverseCycleOverlap(otherApp: "Safari")))
        XCTAssertFalse(dupWarnings.contains(.duplicate(otherApp: "Disabled App")))

        // Excluding Chrome itself should only flag Safari Shift reverse-cycle overlap.
        let editChromeWarnings = ShortcutConflictAnalyzer.warnings(
            for: ParsedShortcut(tokens: ["control", "b"])!,
            in: bindings,
            excludingId: chromeId
        )
        XCTAssertEqual(editChromeWarnings, [.reverseCycleOverlap(otherApp: "Safari")])

        // Reserved macOS system shortcut warning.
        let systemWarnings = ShortcutConflictAnalyzer.warnings(
            for: ParsedShortcut(tokens: ["command", "q"])!,
            in: bindings
        )
        XCTAssertTrue(systemWarnings.contains(.systemShortcut(description: "Quit Application")))
    }
}
