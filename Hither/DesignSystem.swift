import SwiftUI

/// The shared visual vocabulary for Hither's three surfaces — the Settings window, the menu-bar
/// dropdown, and the floating switcher HUD. Everything here is deliberately small: a token set, one
/// canonical shortcut renderer, a couple of chrome primitives. The point is that a change made here
/// (a radius, the badge fill, how a keycap looks) propagates to all three surfaces at once, so they
/// keep reading as one app rather than three views that happened to ship together.
///
/// Design stance: lean on the system. Materials, `Color.accentColor`, `.secondary`, and
/// `controlBackgroundColor` do the heavy lifting; no hex is hardcoded. Liquid Glass is used when the
/// OS offers it (`if #available(macOS 26.0, *)`) and falls back to a material or a flat fill below
/// that — the app must build and run on a single macOS 26 toolchain without *requiring* 26 at runtime.
enum DesignSystem {

    // MARK: - Spacing

    /// A short, opinionated spacing scale. Most gaps in the app already land on these values
    /// (2 / 4 / 6 / 8 / 10 / 14 / 18); naming them keeps rows, cards, and the HUD on one rhythm.
    /// Values are point sizes at 100% scale — multiply by the HUD's `appearance.scale` where needed.
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 10
        static let xl: CGFloat = 14
        static let xxl: CGFloat = 18
        /// The leading inset macOS grouped `Form`s use — the value pane headers and list subtitles
        /// align to so the left edge doesn't jog when switching panes.
        static let page: CGFloat = 20
    }

    // MARK: - Corner radius

    /// The corner-radius scale, matched to what the app already draws: `sm` is the badge/keycap
    /// radius, `md` a selectable row, `lg` a card/popover, `xl` the switcher card. `.continuous`
    /// everywhere gives the smoother "squircle" curvature macOS uses for its own surfaces.
    enum Radius {
        static let sm: CGFloat = 5
        static let md: CGFloat = 9
        static let lg: CGFloat = 12
        static let xl: CGFloat = 18
    }

    // MARK: - Layout

    /// Page-level layout metrics for the Settings window.
    enum Layout {
        /// Fraction of the detail column a pane's content occupies. ~0.82 keeps panes elastic (they grow
        /// with the window) without stretching Forms/lists edge-to-edge, and without the dead gutters a
        /// small fixed cap left on a wide window.
        static let paneWidthFraction: CGFloat = 0.82
        /// Floor for the proportional width — applied as a `frame(maxWidth:)` ceiling, so on a narrow
        /// column content simply fills it (never forced wider, no over-constraint).
        static let paneContentMinWidth: CGFloat = 480
        /// The centered content width for a given detail-column width — the fraction, floored at the
        /// minimum. No upper cap: content keeps growing with the window.
        static func paneCap(for available: CGFloat) -> CGFloat {
            max(available * paneWidthFraction, paneContentMinWidth)
        }

        /// Fixed leading label-column width for `LabeledContent`/`Picker` rows in a `SettingsCard`.
        /// Fixing it (never measuring) makes every slider, value read-out, dropdown, and color well begin
        /// at the same x across rows — the grouped-Form two-column look — with no GeometryReader/@State,
        /// so it can't hit the measure→state→layout trap. Sized to fit the widest label in use
        /// ("Background (gradient)", "Current-window marker"); bump if a longer label appears.
        static let settingsLabelColumn: CGFloat = 180
    }

    // MARK: - Colors

    /// The semantic palette — roles, not swatches. `accent` follows the user's system accent;
    /// `warning`/`positive` are the orange/green already used for invalid shortcuts and the
    /// "current window" marker; the fills are the translucent grays every existing badge draws.
    enum Colors {
        static let warning = Color.orange
        static let positive = Color.green

        /// The default translucent fill for neutral badges and keycaps
        /// (matches the existing `Color.secondary.opacity(0.15)` used across the settings tabs).
        static let fill = Color.secondary.opacity(0.15)
        /// A tinted fill for accent-colored badges (e.g. the current desktop's position badge).
        static let accentFill = Color.accentColor.opacity(0.18)
        /// A tinted fill for warnings (invalid shortcuts).
        static let warningFill = Color.orange.opacity(0.15)

        /// A hairline separator/stroke color that reads on both light and dark.
        static let hairline = Color.primary.opacity(0.08)
    }

    // MARK: - Control accent

    /// The app's signature control gradient — indigo→purple. It fills the primary buttons and the "on"
    /// track of the app's switch so those controls read as one distinctive family instead of flat
    /// system blue. This is a DELIBERATE fixed hue (chosen over the system accent, which read as "meh"
    /// blue); `controlSolid` is its solid anchor for outlined/secondary controls where a gradient on
    /// text and thin borders would read poorly.
    enum Gradients {
        static let control = LinearGradient(
            colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
        static let controlSolid = Color.indigo

        /// The app-icon's signature pill gradient — magenta→pink→orange, the exact stops from
        /// `icon/icon.svg` (#B51E9F → #E0567A → #F98838). Reserved for the BRAND mark (the menu
        /// dropdown's icon tile), tying it directly to the app icon; distinct from `control`
        /// (indigo→purple), which owns the interactive controls.
        static let brand = LinearGradient(
            colors: [
                Color(red: 0xB5 / 255, green: 0x1E / 255, blue: 0x9F / 255),
                Color(red: 0xE0 / 255, green: 0x56 / 255, blue: 0x7A / 255),
                Color(red: 0xF9 / 255, green: 0x88 / 255, blue: 0x38 / 255),
            ],
            startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - HUD tint

extension HUDTint {

    /// The concrete color for this tint, or `nil` to follow the system accent (resolved by the
    /// consumer to `Color.accentColor` at render time, so a live System-accent change still tracks).
    var color: Color? {
        switch self {
        case .system: return nil
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .green: return .green
        case .graphite: return Color(nsColor: .systemGray)
        }
    }

    /// The swatch shown in the picker (resolves `.system` to the live accent).
    var swatch: Color { color ?? .accentColor }

    var label: String {
        switch self {
        case .system: return "Follow System"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .green: return "Green"
        case .graphite: return "Graphite"
        }
    }
}

// MARK: - Keycaps

/// The single, canonical way to display a keyboard shortcut anywhere in Hither — Settings rows,
/// the Help examples, and the HUD footer all route through this. Each token (⌃ ⌥ ⇧ ⌘ and the main
/// key) renders as its own small rounded "cap", so a chord reads as physical keys rather than a run
/// of glyphs.
///
/// It accepts either config `tokens` (`["control","shift","b"]`) or an already-formatted display
/// string. In both cases the caps are derived from `ParsedShortcut.displayString(for:)` — the app's
/// existing source of truth — which yields glyph strings like `"⌃⌘A"`. Because the modifier glyphs
/// are each a single Unicode scalar and the main key is one character, splitting that string
/// per-`Character` gives exactly one segment per cap with no re-parsing. Invalid tokens surface as a
/// single orange "invalid" cap, matching how the settings badges already flag broken bindings.
struct KeyCapView: View {

    private let segments: [String]?
    private let scale: CGFloat
    private let isEnabled: Bool
    private let accent: Bool

    /// Renders from config tokens; shows the invalid state when they don't parse. `isEnabled`
    /// dims the caps for a disabled binding (matching the settings rows' enabled/disabled treatment).
    /// `accent` renders the caps in the accent color (used for Help examples / the recording state).
    init(tokens: [String], scale: CGFloat = 1, isEnabled: Bool = true, accent: Bool = false) {
        self.segments = KeyCapView.segments(from: ParsedShortcut.displayString(for: tokens))
        self.scale = scale
        self.isEnabled = isEnabled
        self.accent = accent
    }

    /// Renders from a pre-formatted glyph string such as `"⌃⇧B"`. A `nil`/empty string is invalid.
    init(display: String?, scale: CGFloat = 1, isEnabled: Bool = true, accent: Bool = false) {
        self.segments = KeyCapView.segments(from: display)
        self.scale = scale
        self.isEnabled = isEnabled
        self.accent = accent
    }

    /// Splits a glyph display string into one segment per cap, or `nil` when there's nothing valid to
    /// show. Leading modifier glyphs (⌃⌥⇧⌘) each become their own cap; the remainder — the main key —
    /// is a SINGLE cap even when multi-character (e.g. "Space"), so "⌥Space" renders as [⌥][Space]
    /// rather than [⌥][S][p][a][c][e]. Static so both initializers share the exact same rule.
    private static func segments(from display: String?) -> [String]? {
        guard let display, !display.isEmpty else { return nil }
        let modifierGlyphs: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var caps: [String] = []
        var mainKey = ""
        for ch in display {
            if mainKey.isEmpty, modifierGlyphs.contains(ch) {
                caps.append(String(ch))
            } else {
                mainKey.append(ch)
            }
        }
        if !mainKey.isEmpty { caps.append(mainKey) }
        return caps
    }

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xxs * scale) {
            if let segments {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, glyph in
                    KeyCap(
                        glyph: glyph, scale: scale,
                        tint: isEnabled ? (accent ? .accent : .neutral) : .disabled)
                }
            } else {
                KeyCap(glyph: "invalid", scale: scale, tint: .warning)
            }
        }
        .accessibilityElement(children: .ignore)
        // VoiceOver gets spoken key names ("Control Shift B"), not the raw glyph run ("⌃⇧B"),
        // which it pronounces unreliably.
        .accessibilityLabel(
            segments?.map(KeyCapView.spokenName(for:)).joined(separator: " ") ?? "invalid shortcut")
    }

    /// The spoken name for one cap's glyph, derived from the display glyphs themselves (kept local so
    /// this stays a presentation concern — `NamedKey` owns matching/display, not speech). Multi-character
    /// segments ("Space", "F1"–"F20") and ordinary keys already read fine, so they pass through.
    private static func spokenName(for glyph: String) -> String {
        switch glyph {
        case "⌃": return "Control"
        case "⌥": return "Option"
        case "⇧": return "Shift"
        case "⌘": return "Command"
        case "⏎": return "Return"
        case "⌤": return "Enter"
        case "⎋": return "Escape"
        case "⇥": return "Tab"
        case "⌫": return "Delete"
        case "⌦": return "Forward Delete"
        case "←": return "Left Arrow"
        case "→": return "Right Arrow"
        case "↑": return "Up Arrow"
        case "↓": return "Down Arrow"
        case "↖": return "Home"
        case "↘": return "End"
        case "⇞": return "Page Up"
        case "⇟": return "Page Down"
        default: return glyph
        }
    }
}

/// A single keycap: one glyph on a rounded translucent tile. Sized off `Radius.sm` so it stays
/// consistent with the badges and scales with the HUD.
private struct KeyCap: View {

    enum Tint { case neutral, disabled, warning, accent }

    let glyph: String
    var scale: CGFloat = 1
    var tint: Tint = .neutral

    var body: some View {
        Text(glyph)
            .font(.system(size: 12 * scale, weight: .medium, design: .rounded))
            .foregroundStyle(foreground)
            .frame(minWidth: 18 * scale)
            .padding(.horizontal, DesignSystem.Spacing.sm * scale)
            .padding(.vertical, DesignSystem.Spacing.xxs * scale)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm * scale, style: .continuous)
                    .fill(fill)
            )
    }

    private var foreground: Color {
        switch tint {
        case .neutral: return .primary
        case .disabled: return .secondary
        case .warning: return DesignSystem.Colors.warning
        case .accent: return .accentColor
        }
    }

    private var fill: Color {
        switch tint {
        case .warning: return DesignSystem.Colors.warningFill
        case .accent: return DesignSystem.Colors.accentFill
        default: return DesignSystem.Colors.fill
        }
    }
}

// MARK: - Chip

/// A compact label pill: an optional SF Symbol plus text on a rounded fill. This is the shape behind
/// the switcher's window-count/filter indicators and any small status marker. Three semantic tints
/// cover the app's needs; anything fancier is a sign the surface wants a real control, not a chip.
struct Chip: View {

    enum Style { case neutral, accent, warning }

    let text: String
    var systemImage: String?
    var style: Style = .neutral
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xs * scale) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10 * scale, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11.5 * scale, weight: .medium))
                .monospacedDigit()  // keep counts from reflowing as the number width changes
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, DesignSystem.Spacing.sm * scale)
        .padding(.vertical, DesignSystem.Spacing.xxs * scale)
        .background(Capsule().fill(fill))
    }

    private var foreground: Color {
        switch style {
        case .neutral: return .secondary
        case .accent: return .accentColor
        case .warning: return DesignSystem.Colors.warning
        }
    }

    private var fill: Color {
        switch style {
        case .neutral: return DesignSystem.Colors.fill
        case .accent: return DesignSystem.Colors.accentFill
        case .warning: return DesignSystem.Colors.warningFill
        }
    }
}

// MARK: - View modifiers

extension View {

    /// Backs a view with the app's card surface: Liquid Glass on macOS 26+, a `.regularMaterial`
    /// fill with a hairline stroke below that. The single place the "what is a floating surface made
    /// of" decision lives, so cards, popovers, and the HUD stay identical.
    func glassCard(cornerRadius: CGFloat = DesignSystem.Radius.lg, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    /// The app's FLAT card surface — a rounded `Colors.fill` rectangle. The single shared primitive for
    /// every settings-content card (SettingsCard's row group, HomeView's cards, HelpView's cards), so
    /// they read as one family instead of each hand-rolling the same `RoundedRectangle.fill(...)`. Use
    /// this (not `glassCard`) inside the Settings window, whose content cards are flat, not glass.
    func cardSurface(cornerRadius: CGFloat = DesignSystem.Radius.lg) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(DesignSystem.Colors.fill))
    }

}

/// Backing implementation for `glassCard`. `body` is `@ViewBuilder` so the availability branch can
/// return the glass and non-glass variants as distinct view types.
private struct GlassCardModifier: ViewModifier {

    let cornerRadius: CGFloat
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: .rect(cornerRadius: cornerRadius))
            } else {
                content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            }
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(DesignSystem.Colors.hairline, lineWidth: 1)
                )
        }
    }
}

// MARK: - Settings chrome

/// A consistent pane scaffold for the list-style settings panes (Applications, Desktops): an
/// optional one-line explainer under the toolbar, the content, and a thin footer bar. Keeps both
/// list panes visually identical in chrome so they teach one mental model.
/// A grouped-Form-style section card that FILLS its container width — the wide replacement for the
/// `Form(.grouped)` sections Hither used to use (macOS caps grouped-Form content at ~670pt and centers
/// it, with no public modifier to widen it). Optional header above a rounded fill of label-left /
/// control-right rows separated by hairlines, optional footer below. Matches the HomeView/HelpView cards.
///
/// Each top-level view in `content` becomes one row; a `Divider` is inserted between rows (never after
/// the last), mirroring a grouped Form's separators. `_VariadicView` is compile-time SwiftUI SPI — no
/// runtime private-API lookup, no measurement, no `@State` — so it stays crash-safe (it ships in
/// App-Store apps such as Ice). `.toggleStyle(.gradientSwitch)` (the app's on/off switch) is baked in.
struct SettingsCard<Content: View, Footer: View>: View {

    var header: LocalizedStringKey? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            if let header {
                Text(header)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, DesignSystem.Spacing.xs)
            }
            _VariadicView.Tree(SettingsCardRows()) { content }
                // Outside a Form, Toggle/Picker/value-LabeledContent hug their labels (control sits right
                // next to the label). These styles restore the grouped-Form two-column look: label left,
                // control pushed to the trailing edge. Greedy content (a slider with maxWidth:.infinity)
                // still fills because the Spacer collapses to its minimum.
                .toggleStyle(CardRowToggleStyle())
                .labeledContentStyle(CardRowLabeledContentStyle())
                // Give every BARE button in a card the filled indigo→purple gradient look (matching the
                // onboarding buttons), so Export…, Check for Updates, Exclude an App…, etc. all read as
                // one control family. A descendant `.buttonStyle` wins over this, so buttons that opt into
                // `.plain`/`.borderless` (icon-only pencil/trash/minus) keep their look.
                .buttonStyle(.primaryGradient)
                .padding(.horizontal, DesignSystem.Spacing.xl)
                .padding(.vertical, DesignSystem.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                        .fill(DesignSystem.Colors.fill))
            footer
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, DesignSystem.Spacing.xs)
        }
    }
}

extension SettingsCard where Footer == EmptyView {
    /// No-footer convenience (`EmptyView` contributes no height/spacing).
    init(header: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.header = header
        self.content = content()
        self.footer = EmptyView()
    }
}

/// Toggle rendered as a grouped-Form row: label on the left, switch pushed to the trailing edge.
private struct CardRowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: DesignSystem.Spacing.md)
            Toggle("", isOn: configuration.$isOn).labelsHidden().toggleStyle(.gradientSwitch)
        }
    }
}

/// LabeledContent rendered as a grouped-Form row: label left, value/control at the trailing edge.
/// (Pickers compose through LabeledContent on macOS, so this trailing-aligns them too.)
private struct CardRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            // A fixed leading label column so sliders, value read-outs, dropdowns, and color wells all
            // begin at the same x across rows (the grouped-Form two-column look); the content fills the
            // trailing column so greedy content (sliders, pickers) is uniform width and right-anchored.
            configuration.label
                .frame(width: DesignSystem.Layout.settingsLabelColumn, alignment: .leading)
            configuration.content
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// Lays a `SettingsCard`'s children out as rows with a hairline `Divider` between each (none trailing).
private struct SettingsCardRows: _VariadicView_UnaryViewRoot {
    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ForEach(children) { child in
                child.frame(maxWidth: .infinity, alignment: .leading)
                if child.id != last { Divider() }
            }
        }
    }
}

// MARK: - Buttons

/// Hither's secondary button — an indigo-TINTED capsule (indigo label + faint indigo fill + a
/// hairline indigo border), sharing the primaries' indigo→purple hue so every button in the app reads
/// as one family: prominence is fill-vs-outline, not color-vs-grey. Uses the solid anchor of the
/// control gradient (`DesignSystem.Gradients.controlSolid`) rather than a gradient, since a gradient on
/// tinted text / a thin border is imperceptible. Honors `controlSize` (`.small` shrinks it for inline
/// rows) and `isEnabled` (dims to secondary), and animates its press state.
struct SecondaryAccentButtonStyle: ButtonStyle {

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let compact = controlSize == .small || controlSize == .mini
        let radius = DesignSystem.Radius.md
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let tint = DesignSystem.Gradients.controlSolid  // solid indigo — the legible label ink
        let gradient = DesignSystem.Gradients.control  // indigo→purple — the fill + hairline
        return configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(isEnabled ? tint : Color.secondary)  // solid indigo label (a gradient on 12pt text reads muddy)
            .padding(.horizontal, compact ? DesignSystem.Spacing.lg : DesignSystem.Spacing.xl)
            .padding(.vertical, compact ? DesignSystem.Spacing.xs : DesignSystem.Spacing.sm)
            .background(
                shape.fill(
                    gradient.opacity(  // faint indigo→purple fill — stays secondary
                        !isEnabled ? 0.07 : (configuration.isPressed ? 0.24 : 0.13)))
            )
            .overlay(
                shape.strokeBorder(  // gradient hairline — the load-bearing first-paint identity cue
                    gradient.opacity(isEnabled ? 0.5 : 0.12), lineWidth: 1)
            )
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SecondaryAccentButtonStyle {
    /// The app's secondary button (indigo-tinted capsule). See `SecondaryAccentButtonStyle`.
    static var secondaryAccent: SecondaryAccentButtonStyle { .init() }
}

/// Hither's PRIMARY button — a filled indigo→purple GRADIENT capsule with a white label.
/// `.borderedProminent` takes only a flat `Color` tint (never a gradient), so this is the smallest
/// custom style that gives the ~4 primaries the same subtle depth the gradient family carries. NO
/// colored drop shadow — native macOS filled buttons cast none, and the card fill already separates the
/// button; a same-hue glow reads webby. TRADEOFF: on the macOS 26 SDK `.borderedProminent` adopts
/// Liquid Glass; this style intentionally trades that glass for the requested gradient on the primaries
/// (a gradient fill and a tinted-glass material are mutually exclusive). ONE flat-gradient path on all
/// OS versions — no availability branch. None of the call sites carried `.keyboardShortcut`, so no
/// Return/default-button behavior is lost. Honors `controlSize` (`.small` shrinks it) and `isEnabled`.
struct PrimaryGradientButtonStyle: ButtonStyle {

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let compact = controlSize == .small || controlSize == .mini
        let shape = RoundedRectangle(cornerRadius: DesignSystem.Radius.md, style: .continuous)
        return configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? DesignSystem.Spacing.lg : DesignSystem.Spacing.xl)
            .padding(.vertical, compact ? DesignSystem.Spacing.xs : DesignSystem.Spacing.sm)
            .background(shape.fill(DesignSystem.Gradients.control))
            .opacity(isEnabled ? (configuration.isPressed ? 0.9 : 1) : 0.5)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryGradientButtonStyle {
    /// The app's filled primary button (indigo→purple gradient capsule). See `PrimaryGradientButtonStyle`.
    static var primaryGradient: PrimaryGradientButtonStyle { .init() }
}

/// The app's on/off switch, drawn so the "on" track is the indigo→purple GRADIENT (the system `.switch`
/// on-color takes only a flat `Color`, no gradient hook). Pure fixed-frame geometry — a `Capsule` track
/// and a white knob moved with `.offset`, animated on the bool — so it CANNOT reintroduce the
/// GeometryReader→PreferenceKey→@State→scaleEffect measure loop that caused the SIGTRAP crash. Wrapping
/// the visual in a `Button` keeps keyboard focus + Space/Return activation; `.accessibilityRepresentation`
/// hands VoiceOver a real `Toggle` (switch trait + on/off value). That representation `Toggle` is pinned
/// to `.switch` — a PRIMITIVE style resolved WITHOUT environment lookup — so it does NOT re-resolve to
/// this style and recurse infinitely while the a11y tree builds. DO NOT REMOVE THE `.toggleStyle(.switch)`
/// PIN.
/// SWITCH-ONLY CONTRACT: this style never renders `configuration.label`. Apply it ONLY where the label is
/// drawn separately (inside `CardRowToggleStyle`) or where the toggle passes an empty label (the two
/// inline List panes). Applying it to a LABELED `Toggle` in a `.formStyle(.grouped)` Form would silently
/// drop the visible label. Drops the system switch's drag-to-slide (click/keyboard only). Honors
/// `controlSize` (`.small` matches the inline List switches) and `isEnabled`.
struct GradientSwitchToggleStyle: ToggleStyle {

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let compact = controlSize == .small || controlSize == .mini
        let width: CGFloat = compact ? 30 : 38
        let height: CGFloat = compact ? 18 : 22
        let knob: CGFloat = height - 4
        let travel = (width - knob) / 2 - 2
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { configuration.isOn.toggle() }
        } label: {
            ZStack {
                Capsule()
                    .fill(
                        configuration.isOn
                            ? AnyShapeStyle(DesignSystem.Gradients.control)
                            : AnyShapeStyle(Color(nsColor: .tertiaryLabelColor)))
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .offset(x: configuration.isOn ? travel : -travel)
            }
            .frame(width: width, height: height)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

extension ToggleStyle where Self == GradientSwitchToggleStyle {
    /// The app's gradient on/off switch. See `GradientSwitchToggleStyle`.
    static var gradientSwitch: GradientSwitchToggleStyle { .init() }
}

struct SettingsListScaffold<Content: View, Footer: View>: View {

    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        // The footer + divider are PINNED as a bottom safe-area inset on the scrolling `content`, rather
        // than stacked in a VStack. That keeps `content` the pane's TOP-LEVEL ScrollView, so the detail
        // column's `.safeAreaPadding(.horizontal,)` lands directly on a scroll view: its scroll/hit area
        // stays full-width (scroll/trackpad works over the side gutters) while the content — and this
        // footer — are capped and centered, exactly like AppearanceSettingsView's pinned top preview.
        // First-paint-correct: the safe-area inset is a synchronous layout input, not a deferred
        // NSScrollView content inset (the old bug, which was 0 on frame 0).
        // The `.background(.bar)` is LOAD-BEARING: a bottom safeAreaInset accessory only reserves resting
        // space, so scroll content passes BEHIND it while scrolling. Without an opaque material the list
        // rows would ghost through the footer text + divider — the same reason AppearanceSettingsView's
        // pinned preview (`previewStage`) uses `.background(.bar)`. The ancestor safeAreaPadding insets
        // this accessory to the cap, so the bar covers exactly the capped column where content scrolls
        // (the gutters never hold content). `.bar` is macOS 12+.
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    footer
                        .padding(.horizontal, DesignSystem.Spacing.page)
                        .padding(.vertical, DesignSystem.Spacing.md)
                }
                .background(.bar)
            }
    }
}

/// The app's signature "colored icon chip": a white SF Symbol on a rounded, accent-tinted tile.
/// This is the one motif shared by the menu-bar header, the settings sidebar rows, each pane header,
/// and the Help cards — so a tint chosen once reads as the same object on every surface (the System
/// Settings sidebar idiom). Geometry derives from `size` (30pt is the menu-bar tile), so all instances
/// stay proportional. Uses semantic color + `Color.gradient` (a subtle same-hue shade) — no hardcoded
/// swatches — so it adapts to light/dark and vibrancy.
struct AccentTile: View {

    let symbol: String
    var tint: Color = .accentColor
    /// Edge length in points. 20 ≈ sidebar row, 30 ≈ menu bar, 38 ≈ pane header.
    var size: CGFloat = 30

    private var cornerRadius: CGFloat { size * (7.0 / 30.0) }
    private var glyphSize: CGFloat { size * 0.5 }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: glyphSize, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: tint.opacity(0.25), radius: size * 0.10, y: size * 0.04)
            .accessibilityHidden(true)  // decorative; the adjacent label carries meaning
    }
}

/// The brand mark: two nested rounded windows — an outlined back window with a filled front window
/// brought forward — matching the menu-bar icon (`AppDelegate.brandImage`). Drawn with a `Canvas` so it
/// can knock out a gap around the front window with a `.clear` blend (exactly as the AppKit bitmap
/// does), which reads as a clean separation between the two windows rather than the notch artifacts an
/// even-odd single-path fill would produce in the overlap. Renders in `ink` (default white, since it
/// normally sits on a colored tile). Coordinates are a normalized 18×15 space scaled to fit, so every
/// surface's mark stays identical at any size.
struct NestedWindowsGlyph: View {

    var ink: Color = .white

    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / 18
            let sy = size.height / 15
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                // Flip y: the shared design space is bottom-left origin (AppKit); Canvas is top-left.
                CGRect(x: x * sx, y: (15 - y - h) * sy, width: w * sx, height: h * sy)
            }
            let corner = CGSize(width: 2.4 * sx, height: 2.4 * sy)
            // Back window: a stroked rounded rect sitting behind and to the lower-left.
            let back = r(2.2, 2.4, 10.4, 8.6)
            ctx.stroke(
                Path(roundedRect: back, cornerSize: corner), with: .color(ink), lineWidth: 1.4 * sx)
            // Knock out a thin gap where the front window sits, so the back outline stays clean.
            let front = r(6.6, 4.4, 9.2, 8.2)
            var clearCtx = ctx
            clearCtx.blendMode = .clear
            clearCtx.fill(
                Path(
                    roundedRect: front.insetBy(dx: -1.1 * sx, dy: -1.1 * sy),
                    cornerSize: CGSize(width: 3.1 * sx, height: 3.1 * sy)),
                with: .color(ink))
            // Front window: a filled rounded rect brought to the front.
            ctx.fill(Path(roundedRect: front, cornerSize: corner), with: .color(ink))
        }
    }
}

/// The app's BRAND tile: the `NestedWindowsGlyph` (same mark as the menu-bar icon) centered on a rounded
/// tile filled with the app-icon's magenta→orange `Gradients.brand`. The single reusable brand mark for
/// the menu dropdown header, onboarding, and the Settings header, so all three agree with the app icon.
/// Pass a `tint` gradient to override (e.g. a solid warning fill for a needs-permission state).
struct BrandTile: View {

    /// Edge length in points. 30 ≈ menu dropdown, 34–38 ≈ onboarding / settings header.
    var size: CGFloat = 30
    /// The tile fill; defaults to the app-icon brand gradient.
    var fill: AnyShapeStyle = AnyShapeStyle(DesignSystem.Gradients.brand)
    /// The shadow tint under the tile.
    var shadowColor: Color = DesignSystem.Colors.warning

    private var cornerRadius: CGFloat { size * (7.0 / 30.0) }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fill)
            .frame(width: size, height: size)
            .overlay {
                NestedWindowsGlyph()
                    .frame(width: size * 0.56, height: size * 0.5)
            }
            .shadow(color: shadowColor.opacity(0.22), radius: size * 0.10, y: size * 0.04)
            .accessibilityHidden(true)  // decorative; the adjacent label carries meaning
    }
}

/// The colorful title block at the top of every settings detail pane: the pane's `AccentTile`, a
/// large title, and a one-line subtitle. Rendered in-content (not via `navigationTitle`) so it has a
/// constant size — sidestepping macOS 26's scroll-driven large-title collapse, which made the window's
/// automatic title resize on scroll and pane switches. Identical structure on all panes.
struct PaneHeader<Trailing: View>: View {

    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    /// An optional trailing accessory (e.g. an "Add" button), right-aligned on the title row. This is
    /// where per-pane primary actions live now that the window has no NSToolbar — the toolbar band was
    /// what made macOS 26 render (and scroll-collapse) the window title. See `SettingsWindowController`.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xl) {
            AccentTile(symbol: symbol, tint: tint, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.largeTitle.weight(.bold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DesignSystem.Spacing.lg)
            trailing
        }
        .padding(.horizontal, DesignSystem.Spacing.page)
        .padding(.top, DesignSystem.Spacing.xxl)
        .padding(.bottom, DesignSystem.Spacing.lg)
    }
}

extension PaneHeader where Trailing == EmptyView {
    /// Convenience for panes with no primary action.
    init(symbol: String, tint: Color, title: String, subtitle: String) {
        self.init(symbol: symbol, tint: tint, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A polished empty state: large hierarchical glyph, title, one-line explanation, optional CTA.
/// Replaces the near-identical bespoke empty states the settings panes each hand-rolled.
struct SettingsEmptyState<Action: View>: View {

    let symbol: String
    let title: String
    let message: String
    /// Tints the large glyph (per-pane accent). Defaults to the neutral secondary look.
    var tint: Color = .secondary
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.lg) {
            Image(systemName: symbol)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            action.padding(.top, DesignSystem.Spacing.sm)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
