import AppKit
import SwiftUI

// MARK: - Color hex / luminance / blend helpers

extension Color {

    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` (leading `#` optional). Returns nil on anything else,
    /// so callers fall back tolerantly. sRGB — matching how theme hex is authored/shared.
    init?(hex raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard let v = UInt64(s, radix: 16) else { return nil }
        let r: Double
        let g: Double
        let b: Double
        let a: Double
        switch s.count {
        case 6:
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
            a = 1
        case 8:
            r = Double((v >> 24) & 0xFF) / 255
            g = Double((v >> 16) & 0xFF) / 255
            b = Double((v >> 8) & 0xFF) / 255
            a = Double(v & 0xFF) / 255
        default: return nil
        }
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// `#RRGGBB` in sRGB (alpha dropped; themes are opaque). Components are clamped to [0,255] because
    /// `usingColorSpace(.sRGB)` is colorimetric and can return out-of-gamut values (<0 or >1) for
    /// wide-gamut (Display P3) source colors, which would otherwise format as a malformed hex string.
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func byte(_ c: CGFloat) -> Int { Int(min(max((c * 255).rounded(), 0), 255)) }
        return String(
            format: "#%02X%02X%02X",
            byte(ns.redComponent), byte(ns.greenComponent), byte(ns.blueComponent))
    }

    /// WCAG relative luminance (sRGB) — for contrast guardrails and auto light/dark selection.
    var relativeLuminance: Double {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func lin(_ c: CGFloat) -> Double {
            let c = Double(c)
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(ns.redComponent) + 0.7152 * lin(ns.greenComponent)
            + 0.0722 * lin(ns.blueComponent)
    }

    /// WCAG contrast ratio against another color (1…21).
    func contrastRatio(to other: Color) -> Double {
        let (hi, lo) = (max(relativeLuminance, other.relativeLuminance), min(relativeLuminance, other.relativeLuminance))
        return (hi + 0.05) / (lo + 0.05)
    }

    /// An OPAQUE blend toward `other` by `t` (0…1), computed in sRGB. Alpha-safe: the result is
    /// opaque, so it survives a `hexString` / share-code round-trip (unlike `.opacity`, whose alpha is
    /// silently dropped by `hexString` — the root of the old "secondary text collapses to primary" bug).
    func blended(toward other: Color, by t: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .black
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .black
        let f = CGFloat(min(max(t, 0), 1))
        return Color(
            .sRGB,
            red: Double(a.redComponent + (b.redComponent - a.redComponent) * f),
            green: Double(a.greenComponent + (b.greenComponent - a.greenComponent) * f),
            blue: Double(a.blueComponent + (b.blueComponent - a.blueComponent) * f),
            opacity: 1)
    }

    /// The sRGB byte triple (for the compact share code). Main-actor safe: `NSColor(Color)` on main.
    var sRGBBytes: [UInt8] {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return [ns.redComponent, ns.greenComponent, ns.blueComponent].map {
            UInt8(min(max(($0 * 255).rounded(), 0), 255))
        }
    }

    init(sRGB r: UInt8, _ g: UInt8, _ b: UInt8) {
        self = Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
}

// MARK: - Theme seed (the shareable, canonical unit)

/// The minimal description of a theme — the handful of colors a user actually chooses. All eight
/// `Theme` roles are DERIVED from this (Slack-style "compute the palette from a couple of colors"),
/// which keeps the share code tiny and makes it structurally lossless: because the editor only ever
/// edits a seed, encode→decode always reproduces exactly what was authored.
struct ThemeSeed: Equatable {
    var background: Color
    var accent: Color
    /// The "current window" marker; derived (a tuned green) when nil.
    var marker: Color?
    /// A tinted-glass / semi-transparent card over the desktop instead of an opaque one.
    var translucent: Bool
    /// 0…3 points at 100% scale.
    var borderWidth: CGFloat
}

// MARK: - Theme

/// The concrete eight-role palette the HUD renders from, derived from a `ThemeSeed`. Persisted (in
/// `Appearance.customThemeCode`) and shared as a compact `ctd1_` token (`shareCode`).
struct Theme: Equatable {

    var background: Color  // card gradient top/leading (dominant surface)
    var backgroundSecondary: Color  // card gradient bottom/trailing
    var accent: Color  // selection highlight base
    var accentText: Color  // text/glyph drawn ON the selection
    var text: Color  // primary text
    var textSecondary: Color  // de-emphasized text
    var border: Color  // card border + hairlines
    var marker: Color  // the "current window" dot
    var borderWidth: CGFloat  // 0…3, points at 100% scale
    /// Whether the card is drawn translucent (tinted glass / blurred veil) rather than opaque.
    var translucent: Bool

    init(
        background: Color, backgroundSecondary: Color, accent: Color, accentText: Color,
        text: Color, textSecondary: Color, border: Color, marker: Color,
        borderWidth: CGFloat, translucent: Bool = false
    ) {
        self.background = background
        self.backgroundSecondary = backgroundSecondary
        self.accent = accent
        self.accentText = accentText
        self.text = text
        self.textSecondary = textSecondary
        self.border = border
        self.marker = marker
        self.borderWidth = borderWidth
        self.translucent = translucent
    }

    /// The default marker for a background of the given darkness — a pleasant success-green tuned so
    /// it reads on both dark and light cards.
    static func defaultMarker(darkBackground: Bool) -> Color {
        darkBackground ? Color(hex: "#34D399")! : Color(hex: "#0E9F6E")!
    }

    /// The text/glyph color to draw ON a selection of `accent`. Prefers WHITE whenever white still
    /// clears WCAG-AA (the native macOS / Raycast look — white on a saturated accent), and only falls
    /// to black for genuinely light accents where white would be unreadable. Black-on-a-deep-blue
    /// (what max-contrast alone produced) reads cheap, so this bias matters for how premium it looks.
    static func selectionText(on accent: Color) -> Color {
        if accent.contrastRatio(to: .white) >= 4.5 { return .white }
        return accent.contrastRatio(to: .white) >= accent.contrastRatio(to: .black) ? .white : .black
    }

    /// Derives the full eight-role palette from a seed. Text, secondary text, border, and the
    /// secondary background are OPAQUE blends off the background (so they survive share-code
    /// round-trips); the selection text is whichever of black/white contrasts better with the accent
    /// (robust for mid-tone accents, where a fixed luminance cutoff misclassifies). Legibility is
    /// therefore guaranteed by construction for any background + accent the user picks.
    init(seed: ThemeSeed) {
        let bg = seed.background
        let dark = bg.relativeLuminance < 0.5
        // Text ink is whichever of white/black contrasts BETTER with the background — the actual
        // black/white crossover is at luminance ≈ 0.18, not 0.5, so a `dark`-based pick would give a
        // mid-tone custom background unreadable white text. `dark` still drives the secondary
        // background shade and the preferred scheme, where the 0.5 split is the right call.
        let ink: Color = bg.contrastRatio(to: .white) >= bg.contrastRatio(to: .black) ? .white : .black

        let text = ink.blended(toward: bg, by: 0.06)  // softened ink, still very high contrast
        let textSecondary = text.blended(toward: bg, by: 0.40)  // opaque de-emphasis
        let border = bg.blended(toward: ink, by: 0.20)  // hairline that reads on the card
        let bgSecondary = bg.blended(toward: dark ? .black : .white, by: 0.28)
        let accentText = Theme.selectionText(on: seed.accent)
        let marker = seed.marker ?? Theme.defaultMarker(darkBackground: dark)

        self.init(
            background: bg, backgroundSecondary: bgSecondary,
            accent: seed.accent, accentText: accentText,
            text: text, textSecondary: textSecondary,
            border: border, marker: marker,
            borderWidth: seed.borderWidth, translucent: seed.translucent)
    }

    /// The seed this theme reduces to (for re-encoding). The marker is omitted when it equals the
    /// derived default, keeping the code short.
    var seed: ThemeSeed {
        let dark = background.relativeLuminance < 0.5
        let defaultMarker = Theme.defaultMarker(darkBackground: dark)
        let m: Color? = marker.hexString == defaultMarker.hexString ? nil : marker
        return ThemeSeed(
            background: background, accent: accent, marker: m,
            translucent: translucent, borderWidth: borderWidth)
    }
}

// MARK: - Shareable code

// The `ctd1_`/`ctd2_` prefixes predate the Hither rename — a wire format; changing them would break
// every previously shared theme code.
extension Theme {

    /// The single-token share code. Uses the short seed form (`ctd1_`) when the palette is exactly
    /// what the seed would derive (every built-in preset), and the full form (`ctd2_`) when roles have
    /// been hand-edited beyond the seed — so a hand-tuned theme shares all eight colors losslessly.
    var shareCode: String {
        self == Theme(seed: seed) ? seed.compactCode : fullCode
    }

    /// Tolerant paste: a full `ctd2_` token, else a seed `ctd1_` token, else the legacy comma-separated
    /// `#RRGGBB` code (so older shared codes / configs still work). Returns nil if none parse.
    init?(pasteCode raw: String) {
        if let full = Theme(fullCode: raw) {
            self = full
            return
        }
        if let seed = ThemeSeed(compactCode: raw) {
            self.init(seed: seed)
            return
        }
        if let legacy = Theme(legacyShareCode: raw) {
            self = legacy
            return
        }
        return nil
    }

    /// Legacy decoder: eight `#RRGGBB` colors in role order, comma-separated, with an optional trailing
    /// numeric border-width token. Retained only for backward compatibility on paste / old configs.
    init?(legacyShareCode raw: String) {
        let tokens = raw.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let colors = tokens.compactMap { Color(hex: $0) }
        guard colors.count >= 4 else { return nil }
        let base = Theme.midnight
        func at(_ i: Int, _ fallback: Color) -> Color { i < colors.count ? colors[i] : fallback }
        let width: CGFloat
        if let last = tokens.last, Color(hex: last) == nil, let w = Double(last) {
            width = CGFloat(min(max(w, 0), 3))
        } else {
            width = 1
        }
        self.init(
            background: at(0, base.background), backgroundSecondary: at(1, base.backgroundSecondary),
            accent: at(2, base.accent), accentText: at(3, base.accentText),
            text: at(4, base.text), textSecondary: at(5, base.textSecondary),
            border: at(6, base.border), marker: at(7, base.marker),
            borderWidth: width, translucent: false)
    }

    /// Returns a copy nudged to stay legible: text-on-background and text-on-accent are forced to a
    /// reasonable WCAG contrast by flipping to black/white when the authored color falls short, and
    /// secondary text is rebuilt as an OPAQUE blend (never `.opacity`, whose alpha is dropped on
    /// encode). Seed-derived themes are legible by construction; this only matters for pasted legacy
    /// codes with hand-authored roles.
    func legibilized() -> Theme {
        var t = self
        if t.text.contrastRatio(to: t.background) < 4.5 {
            t.text =
                t.background.contrastRatio(to: .white) >= t.background.contrastRatio(to: .black)
                ? .white : .black
        }
        if t.accentText.contrastRatio(to: t.accent) < 4.5 {
            t.accentText = Theme.selectionText(on: t.accent)
        }
        if t.textSecondary.contrastRatio(to: t.background) < 3 {
            t.textSecondary = t.text.blended(toward: t.background, by: 0.35)
        }
        // Low selection visibility: push the accent toward the card's ink until it stands off the
        // background, then re-fit the selection text to the adjusted accent.
        if t.accent.contrastRatio(to: t.background) < 1.5 {
            let ink: Color = t.background.relativeLuminance < 0.5 ? .white : .black
            t.accent = t.accent.blended(toward: ink, by: 0.5)
            t.accentText = Theme.selectionText(on: t.accent)
        }
        return t
    }

    var isLegible: Bool {
        text.contrastRatio(to: background) >= 4.5
            && accentText.contrastRatio(to: accent) >= 4.5
            // The selection must also stand out from the card, or the highlight is invisible.
            && accent.contrastRatio(to: background) >= 1.5
    }
}

// MARK: - Compact code encode / decode

extension ThemeSeed {

    /// A compact, single-token, versioned share code, e.g. `ctd1_AQ8SFh1Ov…`. Packs flags + border
    /// width + background + accent (+ optional marker) as sRGB bytes, base64url without padding.
    var compactCode: String {
        var bytes: [UInt8] = []
        var flags: UInt8 = 0
        if marker != nil { flags |= 0b0000_0001 }
        if translucent { flags |= 0b0000_0010 }
        bytes.append(flags)
        bytes.append(UInt8(min(max((Double(borderWidth) * 4).rounded(), 0), 12)))
        bytes += background.sRGBBytes
        bytes += accent.sRGBBytes
        if let marker { bytes += marker.sRGBBytes }
        return "ctd1_" + ThemeSeed.base64url(Data(bytes))
    }

    /// Decodes a `ctd1_` token. Everything not encoded is derived by `Theme(seed:)`.
    init?(compactCode raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("ctd1_"),
            let data = ThemeSeed.base64urlDecode(String(s.dropFirst(5))),
            data.count >= 8
        else { return nil }
        let b = [UInt8](data)
        let hasMarker = b[0] & 0b0000_0001 != 0
        self.translucent = b[0] & 0b0000_0010 != 0
        self.borderWidth = min(max(CGFloat(b[1]) / 4, 0), 3)
        self.background = Color(sRGB: b[2], b[3], b[4])
        self.accent = Color(sRGB: b[5], b[6], b[7])
        self.marker = (hasMarker && b.count >= 11) ? Color(sRGB: b[8], b[9], b[10]) : nil
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64urlDecode(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t.append("=") }
        return Data(base64Encoded: t)
    }
}

// MARK: - Full-palette code (for hand-edited custom themes)

extension Theme {

    /// A single-token code for a fully explicit 8-role palette — used when a custom theme has been
    /// hand-edited beyond what a seed can express. `ctd2_` prefix, then flags + border width + all
    /// eight roles as sRGB bytes, base64url. Longer than the seed `ctd1_` code but still one token.
    var fullCode: String {
        var bytes: [UInt8] = []
        bytes.append(translucent ? 0b0000_0001 : 0)
        bytes.append(UInt8(min(max((Double(borderWidth) * 4).rounded(), 0), 12)))
        for c in [background, backgroundSecondary, accent, accentText, text, textSecondary, border, marker] {
            bytes += c.sRGBBytes
        }
        return "ctd2_" + ThemeSeed.base64url(Data(bytes))
    }

    init?(fullCode raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("ctd2_"),
            let data = ThemeSeed.base64urlDecode(String(s.dropFirst(5))),
            data.count >= 26
        else { return nil }
        let b = [UInt8](data)
        let translucent = b[0] & 0b0000_0001 != 0
        let bw = min(max(CGFloat(b[1]) / 4, 0), 3)
        func col(_ i: Int) -> Color { Color(sRGB: b[2 + i * 3], b[3 + i * 3], b[4 + i * 3]) }
        self.init(
            background: col(0), backgroundSecondary: col(1), accent: col(2), accentText: col(3),
            text: col(4), textSecondary: col(5), border: col(6), marker: col(7),
            borderWidth: bw, translucent: translucent)
    }
}

// MARK: - Presets

extension Theme {

    // A high-variety set spanning many background hues (indigo, teal, green-gray, warm charcoal,
    // violet-ink, mocha, plum, creams) and accent hues (blue, teal, sage, yellow, coral, lavender,
    // orange, magenta, purple, cyan) so no two read as "the same dark card with a blue bar". Each is
    // WCAG-AA legible by construction; the rest of the palette derives from the seed.

    // Dark
    static let tokyoNight = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#1A1B26")!, accent: Color(hex: "#7AA2F7")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let catppuccinMocha = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#1E1E2E")!, accent: Color(hex: "#CBA6F7")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let gruvbox = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#282828")!, accent: Color(hex: "#FE8019")!,
            marker: nil, translucent: false, borderWidth: 1))

    // Green accent collides with the default green marker — pin Everforest's gold.
    static let everforest = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#2D353B")!, accent: Color(hex: "#A7C080")!,
            marker: Color(hex: "#DBBC7F")!, translucent: false, borderWidth: 1))

    static let kanagawa = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#1F1F28")!, accent: Color(hex: "#FF5D62")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let monokaiPro = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#2D2A2E")!, accent: Color(hex: "#FFD866")!,
            marker: nil, translucent: false, borderWidth: 1))

    // Teal accent sits near the emerald marker in hue — pin Solarized yellow so the "current" dot stays distinct.
    static let solarizedDark = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#002B36")!, accent: Color(hex: "#2AA198")!,
            marker: Color(hex: "#B58900")!, translucent: false, borderWidth: 1))

    // Vibrant
    static let synthwave = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#241B2F")!, accent: Color(hex: "#FF7EDB")!,
            marker: nil, translucent: false, borderWidth: 1))

    // Translucent glass
    static let frostglass = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#1E2A33")!, accent: Color(hex: "#38BDF8")!,
            marker: nil, translucent: true, borderWidth: 1))

    static let emberglass = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#2A1E1C")!, accent: Color(hex: "#FB923C")!,
            marker: nil, translucent: true, borderWidth: 1))

    static let nightglass = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#171A21")!, accent: Color(hex: "#A78BFA")!,
            marker: nil, translucent: true, borderWidth: 1))

    // Light
    static let catppuccinLatte = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#EFF1F5")!, accent: Color(hex: "#8839EF")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let rosePineDawn = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#FAF4ED")!, accent: Color(hex: "#B4637A")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let solarizedLight = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#FDF6E3")!, accent: Color(hex: "#268BD2")!,
            marker: nil, translucent: false, borderWidth: 1))

    static let gruvboxLight = Theme(
        seed: ThemeSeed(
            background: Color(hex: "#FBF1C7")!, accent: Color(hex: "#AF3A03")!,
            marker: nil, translucent: false, borderWidth: 1))

    /// The base a legacy comma-hex code fills missing roles from.
    static let midnight = tokyoNight
}

extension ThemePreset {

    /// The built-in palette for this preset, or `nil` for Follow System / Custom.
    var builtIn: Theme? {
        switch self {
        case .tokyoNight: return .tokyoNight
        case .catppuccinMocha: return .catppuccinMocha
        case .gruvbox: return .gruvbox
        case .everforest: return .everforest
        case .kanagawa: return .kanagawa
        case .monokaiPro: return .monokaiPro
        case .solarizedDark: return .solarizedDark
        case .synthwave: return .synthwave
        case .frostglass: return .frostglass
        case .emberglass: return .emberglass
        case .nightglass: return .nightglass
        case .catppuccinLatte: return .catppuccinLatte
        case .rosePineDawn: return .rosePineDawn
        case .solarizedLight: return .solarizedLight
        case .gruvboxLight: return .gruvboxLight
        case .followSystem, .custom: return nil
        }
    }

    var label: String {
        switch self {
        case .followSystem: return "Follow System"
        case .tokyoNight: return "Tokyo Night"
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .gruvbox: return "Gruvbox"
        case .everforest: return "Everforest"
        case .kanagawa: return "Kanagawa"
        case .monokaiPro: return "Monokai Pro"
        case .solarizedDark: return "Solarized Dark"
        case .synthwave: return "Synthwave"
        case .frostglass: return "Frostglass"
        case .emberglass: return "Emberglass"
        case .nightglass: return "Nightglass"
        case .catppuccinLatte: return "Catppuccin Latte"
        case .rosePineDawn: return "Rosé Pine Dawn"
        case .solarizedLight: return "Solarized Light"
        case .gruvboxLight: return "Gruvbox Light"
        case .custom: return "Custom"
        }
    }
}

// MARK: - Resolved theme (the seam the HUD renders from)

/// The concrete, ready-to-draw palette + derivations the HUD renders from, resolved from `Appearance`
/// once. `usesSystemGlass == true` means "lean on the OS" (Liquid Glass / materials + semantic text) —
/// the Follow System path; `false` means the user's `Theme` colors drive the card, either opaque or
/// (when `translucent`) a tinted glass / blurred veil over the desktop.
struct ResolvedTheme {
    var cardTop: Color
    var cardBottom: Color
    var border: Color
    var borderWidth: CGFloat
    var accent: Color
    var accentText: Color
    var text: Color
    var textSecondary: Color
    var marker: Color
    var preferredScheme: ColorScheme?
    var usesSystemGlass: Bool
    /// A color theme drawn translucent (tinted glass / blurred veil) rather than opaque. Always false
    /// on the Follow-System path (`usesSystemGlass` owns that look).
    var translucent: Bool

    /// User see-through amount `0…0.7` applied on top of the theme (independent of `translucent`).
    var transparency: Double

    /// Whether the card should be drawn over a blurred backing / as glass (translucent theme OR the
    /// user dialed in transparency). Follow System already owns its glass via `usesSystemGlass`.
    var showsThroughBacking: Bool { translucent || transparency > 0.001 }

    /// The window appearance an overlay panel is pinned to, so its AppKit backing (pre-26
    /// `NSVisualEffectView` material, macOS-26 glass, key-window text-field chrome) renders in the
    /// theme's own scheme instead of tracking the OS — a dark/translucent theme then stays dark in
    /// Light mode. `nil` ONLY on Follow-System + System (`preferredScheme == nil`), so that window keeps
    /// following the OS as required. `.aqua`/`.darkAqua` predate macOS 26, so no `#available` guard.
    var panelAppearance: NSAppearance? {
        guard let scheme = preferredScheme else { return nil }
        return NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    }

    /// The card fill opacity after applying the translucent base and the user's transparency, clamped
    /// so text always stays readable.
    var cardFillOpacity: Double {
        let base = translucent ? 0.62 : 1.0
        return min(max(base - transparency, 0.25), 1.0)
    }

    var cardGradient: LinearGradient {
        LinearGradient(colors: [cardTop, cardBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    var borderGradient: LinearGradient {
        LinearGradient(
            colors: [border.opacity(0.9), border.opacity(0.5)], startPoint: .top, endPoint: .bottom)
    }

    /// Applies the system accessibility preferences a custom color theme can't honor on its own. The
    /// Follow-System glass path already adapts automatically (the OS material/`.glassEffect` respects
    /// these settings), so this only meaningfully changes the color-theme card:
    /// - **Reduce Transparency** → draw the card fully opaque (drop the translucent veil + user
    ///   transparency), so a themed HUD/palette isn't see-through when the user asked for solid fills.
    /// - **Increase Contrast** → thicken the border rim so the card edge doesn't rely on a subtle
    ///   hairline that a low-contrast custom palette can make nearly invisible.
    /// A no-op when neither is enabled, so the default look is unchanged.
    func adjustedForAccessibility(reduceTransparency: Bool, increaseContrast: Bool) -> ResolvedTheme {
        guard reduceTransparency || increaseContrast else { return self }
        var t = self
        if reduceTransparency {
            t.translucent = false
            t.transparency = 0
        }
        if increaseContrast {
            t.borderWidth = max(t.borderWidth, 1) + 1
        }
        return t
    }
}

extension HUDTheme {
    var colorScheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
}

/// Main-actor: these build `Theme`/`ResolvedTheme` (SwiftUI-colored, main-actor by the module default)
/// and are only ever read on the main actor — the switcher view and the settings pane.
@MainActor extension Appearance {

    /// The full 8-role `Theme` the custom editor edits: the decoded custom code (full, seed, or
    /// legacy), else the currently-selected preset's palette (so "Custom" starts from what you were
    /// looking at), else Obsidian. Editing any of the eight roles pins it (persisted via `fullCode`).
    var editingTheme: Theme {
        if let code = customThemeCode, let t = Theme(pasteCode: code) { return t }
        return themePreset.builtIn ?? .tokyoNight
    }

    /// The `Theme` in effect when a color theme is active (built-in preset, or the decoded custom
    /// code, falling back to Obsidian). `nil` in Follow System mode.
    var activeTheme: Theme? {
        switch themePreset {
        case .followSystem: return nil
        case .custom: return customThemeCode.flatMap(Theme.init(pasteCode:)) ?? .tokyoNight
        default: return themePreset.builtIn
        }
    }

    /// Resolves the palette for rendering — the single composition point. Follow System reproduces the
    /// native look verbatim; any color theme drives the card (opaque or translucent).
    var resolved: ResolvedTheme {
        // Render output may be nudged (`legibilized`) to keep text ≥4.5:1 — hand-authored ctd2/legacy
        // codes can otherwise ship sub-AA contrast. No-op for seed-derived themes; the editor and the
        // share code still carry the user's raw colors.
        guard let t = activeTheme?.legibilized() else {
            // Selection-text color is whichever of black/white contrasts better with the tint — so a
            // light tint (orange/green/yellow) gets readable dark text while saturated blue/red/purple
            // keep white. More robust than a fixed luminance cutoff, which mis-classified orange/green.
            let selection = accent.color ?? .accentColor
            let onSelection: Color =
                selection.contrastRatio(to: .white) >= selection.contrastRatio(to: .black) ? .white : .black
            return ResolvedTheme(
                cardTop: .clear, cardBottom: .clear,
                border: DesignSystem.Colors.hairline, borderWidth: 1,
                accent: selection, accentText: onSelection,
                text: .primary, textSecondary: .secondary,
                marker: DesignSystem.Colors.positive,
                preferredScheme: theme.colorScheme, usesSystemGlass: true, translucent: false,
                transparency: transparency)
        }
        return ResolvedTheme(
            cardTop: t.background, cardBottom: t.backgroundSecondary,
            border: t.border, borderWidth: t.borderWidth,
            accent: t.accent, accentText: t.accentText,
            text: t.text, textSecondary: t.textSecondary, marker: t.marker,
            preferredScheme: t.background.relativeLuminance < 0.5 ? .dark : .light,
            usesSystemGlass: false, translucent: t.translucent, transparency: transparency)
    }
}
