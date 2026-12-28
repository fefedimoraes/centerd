import XCTest

@testable import centerd

final class TOMLCodecTests: XCTestCase {

    func testParsesFullCenterdDocument() throws {
        let toml = """
            # Leading comment
            [general]
            center_mouse_cursor = false
            launch_application = true
            hot_reload_config = true
            launch_at_login = true
            include_minimized_windows = false

            [ui.picker]
            size = "large"
            appearance = "dark"
            truncation = "tail"
            screen = "focused"
            position = "top"
            show_delay_ms = 250 # trailing comment

            [ui.picker.actions]
            close = "x"
            minimize = "h"
            quit = ""

            [[keybindings]]
            name = "Google Chrome"
            bundle_id = "com.google.Chrome"
            shortcut = [
                "control",
                "shift",
                "b", # trailing comma allowed
            ]
            enabled = true

            [[keybindings]]
            name = 'Visual Studio "Code"'
            bundle_id = "com.microsoft.VSCode"
            shortcut = ["option", "1"]
            enabled = false
            """

        let doc = try TOMLDocument.parse(toml)
        let config = CenterdConfig(document: doc)

        XCTAssertFalse(config.general.centerMouseCursor)
        XCTAssertTrue(config.general.launchAtLogin)
        XCTAssertFalse(config.general.includeMinimizedWindows)

        XCTAssertEqual(config.ui.picker.size, .large)
        XCTAssertEqual(config.ui.picker.appearance, .dark)
        XCTAssertEqual(config.ui.picker.truncation, .tail)
        XCTAssertEqual(config.ui.picker.screen, .focused)
        XCTAssertEqual(config.ui.picker.position, .top)
        XCTAssertEqual(config.ui.picker.showDelayMs, 250)
        XCTAssertEqual(config.ui.picker.actions, PickerActionsConfig(close: "x", minimize: "h", quit: ""))

        XCTAssertEqual(config.keybindings.count, 2)
        XCTAssertEqual(config.keybindings[0].name, "Google Chrome")
        XCTAssertEqual(config.keybindings[0].bundleId, "com.google.Chrome")
        XCTAssertEqual(config.keybindings[0].shortcut, ["control", "shift", "b"])
        XCTAssertTrue(config.keybindings[0].enabled)

        XCTAssertEqual(config.keybindings[1].name, "Visual Studio \"Code\"")
        XCTAssertEqual(config.keybindings[1].bundleId, "com.microsoft.VSCode")
        XCTAssertEqual(config.keybindings[1].shortcut, ["option", "1"])
        XCTAssertFalse(config.keybindings[1].enabled)
    }

    func testRoundTripSerializationPreservesConfig() throws {
        let original = CenterdConfig(
            general: GeneralConfig(
                centerMouseCursor: false,
                launchApplication: true,
                hotReloadConfig: false,
                launchAtLogin: true,
                includeMinimizedWindows: false
            ),
            ui: UIConfig(
                picker: PickerUIConfig(
                    size: .compact,
                    appearance: .light,
                    truncation: .head,
                    screen: .primary,
                    position: .bottom,
                    showDelayMs: 80,
                    actions: PickerActionsConfig(close: "w", minimize: "", quit: "q")
                )
            ),
            keybindings: [
                KeybindingConfig(
                    name: "Arc \"Browser\" \\ Main",
                    bundleId: "company.thebrowser.Browser",
                    shortcut: ["control", "option", "a"],
                    enabled: true
                ),
                KeybindingConfig(
                    name: "Ghostty",
                    bundleId: "com.mitchellh.ghostty",
                    shortcut: ["command", "shift", "t"],
                    enabled: false
                ),
            ]
        )

        let encoded = TOMLWriter.encode(original)
        let reparsed = try TOMLDocument.parse(encoded)
        let decoded = CenterdConfig(document: reparsed)

        XCTAssertEqual(decoded, original)
    }

    func testParsesEscapesDottedKeysAndUnderscoredIntegers() throws {
        let toml = """
            ui.picker.show_delay_ms = 1_000
            [general]
            title_escape = "hello\\n\\t\\"world\\" \\u0041"
            """
        let doc = try TOMLDocument.parse(toml)
        XCTAssertEqual(doc.table(at: "ui", "picker")?["show_delay_ms"]?.intValue, 1_000)
        XCTAssertEqual(doc.table(at: "general")?["title_escape"]?.stringValue, "hello\n\t\"world\" A")
    }

    func testReportsLineAndColumnOnMalformedInput() {
        let broken = """
            [general]
            center_mouse_cursor = true
            broken_line_without_equals
            """
        XCTAssertThrowsError(try TOMLDocument.parse(broken)) { error in
            guard let parseError = error as? TOMLParseError else {
                XCTFail("Expected TOMLParseError, got \(error)")
                return
            }
            XCTAssertEqual(parseError.line, 3)
        }
    }

    func testRejectsDuplicateKeysInSameTable() {
        let duplicate = """
            [general]
            launch_at_login = true
            launch_at_login = false
            """
        XCTAssertThrowsError(try TOMLDocument.parse(duplicate))
    }
}
