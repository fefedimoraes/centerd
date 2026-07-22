import SwiftUI
import Testing

@testable import Hither

@Suite struct ThemeTests {

    /// The role hexes that must survive an encode/decode round-trip.
    private func roleHexes(_ t: Theme) -> [String] {
        [
            t.background, t.backgroundSecondary, t.accent, t.accentText,
            t.text, t.textSecondary, t.border, t.marker,
        ].map(\.hexString)
    }

    // MARK: - Hex parse / format

    @Test func hexParseFormatRoundTrip() {
        #expect(Color(hex: "#1A2B3C")?.hexString == "#1A2B3C")
        #expect(Color(hex: "1A2B3C")?.hexString == "#1A2B3C")  // leading # optional
        #expect(Color(hex: "#ABC")?.hexString == "#AABBCC")  // 3-digit expands
        #expect(Color(hex: "#1A2B3C80")?.hexString == "#1A2B3C")  // alpha parsed, dropped on format
        #expect(Color(hex: "#12345") == nil)  // 5 digits is malformed
        #expect(Color(hex: "not-a-color") == nil)
        #expect(Color(hex: "") == nil)
    }

    // MARK: - Share-code round-trips

    @Test func seedDerivedThemeUsesCompactCodeAndRoundTrips() {
        let original = Theme.tokyoNight
        let code = original.shareCode
        #expect(code.hasPrefix("ctd1_"))  // seed-derived → short form
        let decoded = Theme(pasteCode: code)
        #expect(decoded != nil)
        #expect(decoded.map(roleHexes) == roleHexes(original))
        #expect(decoded?.borderWidth == original.borderWidth)
        #expect(decoded?.translucent == original.translucent)
    }

    @Test func pinnedMarkerSurvivesCompactCodeRoundTrip() {
        // Everforest pins a non-default marker, exercising the optional marker bytes.
        let original = Theme.everforest
        let decoded = Theme(pasteCode: original.shareCode)
        #expect(decoded?.marker.hexString == original.marker.hexString)
    }

    @Test func translucentFlagSurvivesCompactCodeRoundTrip() {
        let original = Theme.frostglass
        #expect(original.translucent)
        let decoded = Theme(pasteCode: original.shareCode)
        #expect(decoded?.translucent == true)
    }

    @Test func handEditedThemeUsesFullCodeAndRoundTrips() {
        // Nudge one role off its derived value so the palette is no longer seed-expressible.
        var edited = Theme.tokyoNight
        edited.textSecondary = Color(hex: "#FF00FF")!
        let code = edited.shareCode
        #expect(code.hasPrefix("ctd2_"))  // hand-edited → full form
        let decoded = Theme(pasteCode: code)
        #expect(decoded.map(roleHexes) == roleHexes(edited))
        #expect(decoded?.borderWidth == edited.borderWidth)
    }

    @Test func legacyCommaHexCodeStillParses() {
        let code = "#101010,#202020,#3B82F6,#FFFFFF,#F0F0F0,#A0A0A0,#404040,#34D399,2"
        let theme = Theme(pasteCode: code)
        #expect(theme != nil)
        #expect(theme?.background.hexString == "#101010")
        #expect(theme?.marker.hexString == "#34D399")
        #expect(theme?.borderWidth == 2)
    }

    @Test func garbagePasteCodeIsRejected() {
        #expect(Theme(pasteCode: "ctd1_!!!not base64!!!") == nil)
        #expect(Theme(pasteCode: "hello world") == nil)
        #expect(Theme(pasteCode: "") == nil)
    }

    // MARK: - Legibility

    @Test func legibilizedForcesTextContrastOnBadTheme() {
        // Deliberately awful: near-identical grays everywhere, accent invisible on the card.
        let bad = Theme(
            background: Color(hex: "#808080")!, backgroundSecondary: Color(hex: "#7A7A7A")!,
            accent: Color(hex: "#828282")!, accentText: Color(hex: "#7F7F7F")!,
            text: Color(hex: "#858585")!, textSecondary: Color(hex: "#818181")!,
            border: Color(hex: "#808080")!, marker: Color(hex: "#808080")!,
            borderWidth: 1)
        #expect(!bad.isLegible)
        let fixed = bad.legibilized()
        #expect(fixed.isLegible)
        #expect(fixed.text.contrastRatio(to: fixed.background) >= 4.5)
        #expect(fixed.accentText.contrastRatio(to: fixed.accent) >= 4.5)
        #expect(fixed.accent.contrastRatio(to: fixed.background) >= 1.5)
    }

    @Test func legibilizedIsANoOpForSeedDerivedThemes() {
        // Seed-derived palettes are legible by construction — legibilized must not touch them.
        for theme in [Theme.tokyoNight, .gruvbox, .catppuccinLatte, .solarizedDark] {
            #expect(theme.isLegible)
            #expect(theme.legibilized() == theme)
        }
    }

    @Test func selectionTextPrefersWhiteOnSaturatedAccents() {
        // White clears AA on a deep blue; a pale yellow needs black.
        #expect(Theme.selectionText(on: Color(hex: "#1D4ED8")!).hexString == "#FFFFFF")
        #expect(Theme.selectionText(on: Color(hex: "#FFE066")!).hexString == "#000000")
    }

    @Test func everyBuiltInPresetIsLegible() {
        for preset in ThemePreset.allCases {
            guard let theme = preset.builtIn else { continue }
            #expect(theme.isLegible, "\(preset.rawValue) must be WCAG-legible by construction")
        }
    }

}
