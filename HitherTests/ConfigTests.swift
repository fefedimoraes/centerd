import Foundation
import Testing

@testable import Hither

@Suite struct ConfigTests {

    private func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    // MARK: - Full valid document

    @Test func fullValidDocumentDecodes() throws {
        let config = try decode(
            """
            {
              "options": {
                "center-mouse-cursor": false,
                "launch-application": false,
                "hot-reload-config": false,
                "launch-at-login": true,
                "include-minimized-windows": false,
                "reverse-cycle-with-shift": false,
                "hud-display-delay-ms": 350,
                "hud-placement": "menu-bar-screen",
                "appearance": {
                  "scale": 1.2,
                  "theme": "dark",
                  "truncate-titles": false,
                  "accent": "purple",
                  "theme-preset": "tokyo-night",
                  "transparency": 0.3
                },
                "actions": { "close-window": "w", "minimize-window": "m", "quit-app": "q" },
                "check-for-updates": false
              },
              "applications": {
                "Google Chrome": {
                  "bundle-id": "com.google.Chrome",
                  "shortcut": ["control", "shift", "b"]
                },
                "Terminal": {
                  "bundle-id": "com.apple.Terminal",
                  "shortcut": ["option", "t"],
                  "enabled": false
                }
              },
              "spaces": [
                { "position": 1, "shortcut": ["control", "command", "1"] }
              ],
              "palette": {
                "enabled": true,
                "shortcut": ["option", "space"],
                "placement": "menu-bar-screen",
                "excluded-bundle-ids": ["com.apple.finder"],
                "sort-order": "most-used",
                "match-scope": "title-only",
                "max-results": 25
              }
            }
            """)

        #expect(config.options.centerMouseCursor == false)
        #expect(config.options.launchAtLogin == true)
        #expect(config.options.hudDisplayDelayMs == 350)
        #expect(config.options.hudPlacement == .menuBarScreen)
        #expect(config.options.appearance.scale == 1.2)
        #expect(config.options.appearance.theme == .dark)
        #expect(config.options.appearance.accent == .purple)
        #expect(config.options.appearance.themePreset == .tokyoNight)
        #expect(config.options.appearance.transparency == 0.3)
        #expect(config.options.actions.closeWindow == "w")
        #expect(config.options.checkForUpdates == false)
        #expect(config.applications.count == 2)
        #expect(config.applications["Google Chrome"]?.bundleId == "com.google.Chrome")
        #expect(config.applications["Google Chrome"]?.enabled == true)  // defaults on
        #expect(config.applications["Terminal"]?.enabled == false)
        #expect(config.spaces == [SpaceBinding(position: 1, shortcut: ["control", "command", "1"])])
        #expect(config.palette.sortOrder == .mostUsed)
        #expect(config.palette.matchScope == .titleOnly)
        #expect(config.palette.maxResults == 25)
        #expect(config.palette.excludedBundleIds == ["com.apple.finder"])
    }

    // MARK: - Tolerance

    @Test func unknownKeysAreTolerated() throws {
        let config = try decode(
            """
            {
              "future-top-level-key": {"whatever": true},
              "options": { "center-mouse-cursor": false, "some-new-option": 42 },
              "applications": {}
            }
            """)
        #expect(config.options.centerMouseCursor == false)
        // Every unmentioned option keeps its default.
        #expect(config.options.launchApplication == Options.default.launchApplication)
    }

    @Test func emptyDocumentDecodesToDefaults() throws {
        let config = try decode("{}")
        #expect(config.options == .default)
        #expect(config.applications.isEmpty)
        #expect(config.spaces.isEmpty)
        #expect(config.palette == .default)
    }

    @Test func oneCorruptApplicationEntryDoesNotSinkTheRest() throws {
        let config = try decode(
            """
            {
              "applications": {
                "Good": { "bundle-id": "com.example.good", "shortcut": ["control", "g"] },
                "Broken": { "bundleid-typo": "com.example.broken" },
                "AlsoGood": { "bundle-id": "com.example.also", "shortcut": ["option", "a"] }
              }
            }
            """)
        #expect(config.applications.count == 2)
        #expect(config.applications["Good"] != nil)
        #expect(config.applications["AlsoGood"] != nil)
        #expect(config.applications["Broken"] == nil)
    }

    @Test func oneCorruptSpaceEntryDoesNotSinkTheRest() throws {
        let config = try decode(
            """
            {
              "spaces": [
                { "position": 1, "shortcut": ["control", "command", "1"] },
                { "shortcut": ["control", "command", "2"] },
                { "position": 3, "shortcut": ["control", "command", "3"] }
              ]
            }
            """)
        #expect(config.spaces.map(\.position) == [1, 3])
    }

    @Test func wrongTypedOptionFallsBackToDefault() throws {
        let config = try decode(
            """
            { "options": { "hud-display-delay-ms": "soon", "center-mouse-cursor": "yes" } }
            """)
        #expect(config.options.hudDisplayDelayMs == Options.default.hudDisplayDelayMs)
        #expect(config.options.centerMouseCursor == Options.default.centerMouseCursor)
    }

    @Test func unknownEnumRawValueFallsBackToDefault() throws {
        let config = try decode(
            """
            {
              "options": {
                "hud-placement": "third-screen-of-five",
                "appearance": { "theme": "sepia", "accent": "chartreuse", "theme-preset": "no-such-theme" }
              }
            }
            """)
        #expect(config.options.hudPlacement == Options.default.hudPlacement)
        #expect(config.options.appearance.theme == Appearance.default.theme)
        #expect(config.options.appearance.accent == Appearance.default.accent)
        #expect(config.options.appearance.themePreset == Appearance.default.themePreset)
    }

    // MARK: - Clamping

    @Test func appearanceScaleClampsOnDecode() throws {
        let tooBig = try decode(#"{ "options": { "appearance": { "scale": 42 } } }"#)
        #expect(tooBig.options.appearance.scale == 3.0)
        let tooSmall = try decode(#"{ "options": { "appearance": { "scale": -1 } } }"#)
        #expect(tooSmall.options.appearance.scale == 0.5)
        let zero = try decode(#"{ "options": { "appearance": { "scale": 0 } } }"#)
        #expect(zero.options.appearance.scale == 0.5)
        let wrongType = try decode(#"{ "options": { "appearance": { "scale": "big" } } }"#)
        #expect(wrongType.options.appearance.scale == Appearance.default.scale)
    }

    @Test func transparencyClampsOnDecode() throws {
        let config = try decode(#"{ "options": { "appearance": { "transparency": 5 } } }"#)
        #expect(config.options.appearance.transparency == 0.7)
    }

    @Test func paletteMaxResultsClampsOnDecode() throws {
        #expect(try decode(#"{ "palette": { "max-results": 0 } }"#).palette.maxResults == 0)  // unlimited
        #expect(try decode(#"{ "palette": { "max-results": -3 } }"#).palette.maxResults == 0)
        #expect(try decode(#"{ "palette": { "max-results": 2 } }"#).palette.maxResults == 5)
        #expect(try decode(#"{ "palette": { "max-results": 9999 } }"#).palette.maxResults == 100)
    }

}
