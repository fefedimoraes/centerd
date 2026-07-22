import SwiftUI

/// The Appearance pane: a live preview of the switcher HUD, a gallery of theme pills (Follow System,
/// built-in color presets, and Custom), a full per-role color editor for custom themes, a clean share
/// code row, and the size / truncation controls. Everything reflects in the preview instantly.
struct AppearanceSettingsView: View {

    /// Which switching surface this pane styles — decides the live preview shape and which controls
    /// apply (the palette has no current-window marker and never truncates titles).
    enum Surface { case switcher, searchSwitch }

    @ObservedObject var settings: SettingsStore
    /// Which `Appearance` in the config this pane edits — the switcher HUD (`\.options.appearance`) or
    /// the Search Switch palette (`\.palette.appearance`). Lets one view drive two independent looks.
    var appearanceKeyPath: WritableKeyPath<Config, Appearance> = \.options.appearance
    var surface: Surface = .switcher

    @State private var justCopied = false
    @State private var pasteError: String?

    private var appearance: Appearance { settings.config[keyPath: appearanceKeyPath] }
    private var isCustom: Bool { appearance.themePreset == .custom }
    private var isFollowSystem: Bool { appearance.themePreset == .followSystem }

    /// A binding to one sub-property of the edited appearance, persisting on change.
    private func appBinding<V>(_ sub: WritableKeyPath<Appearance, V>) -> Binding<V> {
        Binding(
            get: { settings.config[keyPath: appearanceKeyPath][keyPath: sub] },
            set: { v in settings.update { $0[keyPath: appearanceKeyPath][keyPath: sub] = v } })
    }

    /// The card OPACITY (100% = fully opaque), surfaced instead of the raw `transparency` value. Persists
    /// as `transparency = 1 - opacity`, clamped so the card never drops below 40% opacity (readable text).
    private var opacityBinding: Binding<Double> {
        Binding(
            get: { 1 - settings.config[keyPath: appearanceKeyPath].transparency },
            set: { newOpacity in
                let transparency = min(max(1 - newOpacity, 0), 0.6)
                settings.update { $0[keyPath: appearanceKeyPath].transparency = transparency }
            })
    }

    var body: some View {
        // The live preview is PINNED as a top safe-area inset, so the controls Form scrolls UNDER it
        // (with native inset scroll indicators + a scroll-edge separator) while the preview stays fixed
        // — editing custom colors/size/opacity always shows its effect without scrolling.
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                SettingsCard(header: "Theme") {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112, maximum: .infinity), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(ThemePreset.allCases, id: \.self) { preset in
                            let theme: Theme? =
                                preset == .custom ? appearance.editingTheme : preset.builtIn
                            ThemeSwatchCard(
                                title: preset.label, theme: theme,
                                selected: appearance.themePreset == preset,
                                surface: surface
                            ) {
                                selectPreset(preset)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }

                if isFollowSystem {
                    SettingsCard(header: "Follow System") {
                        Picker("Color scheme", selection: appBinding(\.theme)) {
                            ForEach(HUDTheme.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        Picker("Selection color", selection: appBinding(\.accent)) {
                            ForEach(HUDTint.allCases, id: \.self) { tint in
                                Label {
                                    Text(tint.label)
                                } icon: {
                                    Circle().fill(tint.swatch).frame(width: 12, height: 12)
                                }
                                .tag(tint)
                            }
                        }
                    }
                }

                if isCustom { customEditor }

                SettingsCard(header: "Size & Opacity") {
                    LabeledContent("Size") {
                        HStack {
                            Slider(value: appBinding(\.scale), in: 0.8...1.5, step: 0.1)
                                .frame(maxWidth: .infinity)
                            Text("\(Int((appearance.scale * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                    // Opacity (100% = fully opaque) drives the color-theme card only; Follow System owns
                    // its own glass, so it's hidden there. The 40% floor keeps text readable.
                    if !isFollowSystem {
                        LabeledContent("Opacity") {
                            HStack {
                                Slider(value: opacityBinding, in: 0.4...1.0, step: 0.05)
                                    .frame(maxWidth: .infinity)
                                Text("\(Int((opacityBinding.wrappedValue * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                    // Only the switcher HUD truncates titles; the palette always single-lines its rows.
                    if surface == .switcher {
                        Toggle("Truncate long window titles", isOn: appBinding(\.truncateTitles))
                    }
                }

                // Share code lives at the very end — an occasional export/import action, not a primary
                // control, so it shouldn't sit between the theme picker and the size/opacity sliders.
                if !isFollowSystem { shareCodeSection }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .top, spacing: 0) { previewStage }
        .modifier(SoftTopScrollEdge())
    }

    /// The pinned live-preview region. It sits in the Form's top safe-area inset (controls scroll under
    /// it); a "Live preview" caption + a `.bar` material + a bottom hairline make clear it is a fixed
    /// display, not a scrollable region.
    @ViewBuilder private var previewStage: some View {
        Group {
            switch surface {
            case .switcher: SwitcherPreview(appearance: appearance)
            case .searchSwitch: PalettePreview(appearance: appearance)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            Text("Live preview")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 6)
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: - Custom editor (all 8 roles)

    @ViewBuilder
    private var customEditor: some View {
        SettingsCard(header: "Colors") {
            ColorRow("Background", binding: role(\.background))
            ColorRow("Background (gradient)", binding: role(\.backgroundSecondary))
            ColorRow("Border", binding: role(\.border))
            ColorRow("Selection", binding: role(\.accent))
            ColorRow("Selection text", binding: role(\.accentText))
            // The palette has no "current window" marker dot — only the switcher HUD shows it.
            if surface == .switcher {
                ColorRow("Current-window marker", binding: role(\.marker))
            }
            ColorRow("Primary text", binding: role(\.text))
            ColorRow("Secondary text", binding: role(\.textSecondary))
            if !appearance.editingTheme.isLegible {
                LabeledContent {
                    Button("Fix Contrast") { setCustomTheme(appearance.editingTheme.legibilized()) }
                } label: {
                    Label("Low contrast", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        } footer: {
            Text("Edit any of the eight roles. “Auto-derive” rebuilds text, secondary, border and gradient from your background and selection.")
        }

        SettingsCard(header: "Card") {
            Toggle("Translucent (glass over desktop)", isOn: themeBinding(\.translucent))
            LabeledContent("Border width") {
                HStack {
                    Slider(value: borderWidthBinding, in: 0...3, step: 0.5).frame(maxWidth: .infinity)
                    Text(borderWidthLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            Button("Auto-derive from Background & Selection") {
                setCustomTheme(Theme(seed: appearance.editingTheme.seed))
            }
        }
    }

    // MARK: - Share code

    @ViewBuilder
    private var shareCodeSection: some View {
        SettingsCard(header: "Share Code") {
            HStack(spacing: 8) {
                Image(systemName: "number").font(.caption).foregroundStyle(.tertiary)
                Text(currentThemeCode)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().frame(height: 16)
                Button {
                    copyCurrentCode()
                    withAnimation { justCopied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        withAnimation { justCopied = false }
                    }
                } label: {
                    Label(
                        justCopied ? "Copied" : "Copy",
                        systemImage: justCopied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(justCopied ? Color.green : Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, DesignSystem.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md, style: .continuous)
                    .fill(Color.secondary.opacity(0.15)))

            HStack {
                Button {
                    applyClipboardCode()
                } label: {
                    Label("Paste code from clipboard", systemImage: "arrow.down.doc")
                }
                Spacer()
                if let pasteError {
                    Label(pasteError, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
        } footer: {
            Text("Copy this theme's code to share it, or paste one you've received.")
        }
    }

    private var currentThemeCode: String { appearance.activeTheme?.shareCode ?? "" }

    private var borderWidthLabel: String {
        let w = appearance.editingTheme.borderWidth
        return w == 0 ? "None" : String(format: "%.2gpt", Double(w))
    }

    // MARK: - Actions & bindings

    private func selectPreset(_ preset: ThemePreset) {
        let seedCode = appearance.editingTheme.shareCode
        settings.update {
            $0[keyPath: appearanceKeyPath].themePreset = preset
            // Seed the custom buffer from what the user was just looking at, so "Custom" starts there.
            if preset == .custom, $0[keyPath: appearanceKeyPath].customThemeCode == nil {
                $0[keyPath: appearanceKeyPath].customThemeCode = seedCode
            }
        }
    }

    /// A binding to any property of the editing theme. Writing pins that value (persisted via the
    /// theme's share code, which promotes to the full `ctd2_` form once it diverges from the seed).
    private func themeBinding<V>(_ keyPath: WritableKeyPath<Theme, V>) -> Binding<V> {
        Binding(
            get: { settings.config[keyPath: appearanceKeyPath].editingTheme[keyPath: keyPath] },
            set: { newValue in
                var theme = settings.config[keyPath: appearanceKeyPath].editingTheme
                theme[keyPath: keyPath] = newValue
                setCustomTheme(theme)
            })
    }

    /// A color-role binding (the color wells).
    private func role(_ keyPath: WritableKeyPath<Theme, Color>) -> Binding<Color> {
        themeBinding(keyPath)
    }

    private var borderWidthBinding: Binding<Double> {
        Binding(
            get: { Double(settings.config[keyPath: appearanceKeyPath].editingTheme.borderWidth) },
            set: { newValue in
                var theme = settings.config[keyPath: appearanceKeyPath].editingTheme
                theme.borderWidth = CGFloat(newValue)
                setCustomTheme(theme)
            })
    }

    private func setCustomTheme(_ theme: Theme) {
        let code = theme.shareCode
        settings.update {
            $0[keyPath: appearanceKeyPath].customThemeCode = code
            $0[keyPath: appearanceKeyPath].themePreset = .custom
        }
    }

    private func copyCurrentCode() {
        let code = currentThemeCode
        guard !code.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
    }

    private func applyClipboardCode() {
        let raw = NSPasteboard.general.string(forType: .string) ?? ""
        guard let theme = Theme(pasteCode: raw) else {
            withAnimation { pasteError = "Clipboard isn't a valid theme code." }
            return
        }
        withAnimation { pasteError = nil }
        setCustomTheme(theme)
    }
}

/// A settings row for one color role: a live swatch + label on the left, its hex + a color well on
/// the right. Consistent, readable, and shows the exact hex (useful when hand-editing all eight roles).
struct ColorRow: View {

    let label: String
    @Binding var color: Color

    init(_ label: String, binding: Binding<Color>) {
        self.label = label
        self._color = binding
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(color.hexString)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                ColorPicker("", selection: $color, supportsOpacity: false)
                    .labelsHidden()
            }
        } label: {
            HStack(spacing: DesignSystem.Spacing.md) {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm, style: .continuous)
                    .fill(color)
                    .frame(width: 20, height: 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(DesignSystem.Colors.hairline, lineWidth: 1))
                Text(label)
            }
        }
    }
}

/// One theme pill in the gallery: a real miniature of the surface it themes — a switcher HUD (faux
/// header + three window rows, the middle selected, the first carrying the current-window marker) for
/// the App Switcher, or a search palette (search field + result rows with app-icon tiles) for the
/// Search Switcher — plus a selected ring + checkmark and a hover lift. Fixed geometry so every pill is
/// identical, and the mini shape tells the two surfaces apart at a glance.
struct ThemeSwatchCard: View {

    let title: String
    /// The palette to preview; `nil` renders the live Follow-System material.
    let theme: Theme?
    let selected: Bool
    /// Which surface's miniature to draw inside the pill — HUD rows vs. a search palette.
    var surface: AppearanceSettingsView.Surface = .switcher
    let action: () -> Void

    @State private var hovering = false
    private let radius: CGFloat = DesignSystem.Radius.lg

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    cardBackground
                    switch surface {
                    case .switcher: miniHUD
                    case .searchSwitch: miniPalette
                    }
                }
                .frame(height: 74)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(ring)
                .overlay(alignment: .topTrailing) { if selected { checkBadge } }
                .shadow(
                    color: .black.opacity(hovering ? 0.18 : 0.10),
                    radius: hovering ? 7 : 3, y: hovering ? 3 : 1
                )
                .scaleEffect(hovering ? 1.025 : 1)

                Text(title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: hovering)
        .animation(.easeOut(duration: 0.14), value: selected)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if let theme {
            let g = LinearGradient(
                colors: [theme.background, theme.backgroundSecondary],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if theme.translucent {
                shape.fill(.regularMaterial)
                shape.fill(g).opacity(0.72)
            } else {
                shape.fill(g)
            }
        } else {
            shape.fill(.regularMaterial)  // Follow System
        }
    }

    private var miniHUD: some View {
        let ink = theme?.text ?? .primary
        let sub = theme?.textSecondary ?? .secondary
        let accent = theme?.accent ?? .accentColor
        let onAccent = theme?.accentText ?? .white
        let marker = theme?.marker ?? DesignSystem.Colors.positive

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Circle().fill(sub.opacity(0.9)).frame(width: 6, height: 6)
                Capsule().fill(ink.opacity(0.85)).frame(width: 34, height: 4)
            }
            .padding(.bottom, 1)

            row(fill: nil, line: ink.opacity(0.55), lineW: 40, dot: marker)  // current window
            row(fill: accent, line: onAccent, lineW: 30, dot: nil)  // selected
            row(fill: nil, line: ink.opacity(0.55), lineW: 24, dot: nil)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(fill: Color?, line: Color, lineW: CGFloat, dot: Color?) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dot ?? .clear).frame(width: 5, height: 5)
            Capsule().fill(line).frame(width: lineW, height: 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(height: 15)
        .background {
            if let fill {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill.gradient)
            }
        }
    }

    /// The Search-Switcher miniature: a faux search field (magnifier + query capsule) over result rows
    /// that each lead with a small rounded app-icon tile instead of the HUD's marker dot — visually
    /// distinct from `miniHUD` so the two surfaces' pills never look identical.
    private var miniPalette: some View {
        let ink = theme?.text ?? .primary
        let sub = theme?.textSecondary ?? .secondary
        let accent = theme?.accent ?? .accentColor
        let onAccent = theme?.accentText ?? .white

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 6, weight: .semibold))
                    .foregroundStyle(sub)
                Capsule().fill(ink.opacity(0.4)).frame(width: 28, height: 4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .frame(height: 13)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ink.opacity(0.10)))

            paletteRow(fill: accent, line: onAccent, lineW: 34, tile: onAccent.opacity(0.9))  // selected
            paletteRow(fill: nil, line: ink.opacity(0.55), lineW: 28, tile: sub.opacity(0.7))
            paletteRow(fill: nil, line: ink.opacity(0.55), lineW: 22, tile: sub.opacity(0.7))
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func paletteRow(fill: Color?, line: Color, lineW: CGFloat, tile: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tile).frame(width: 7, height: 7)
            Capsule().fill(line).frame(width: lineW, height: 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(height: 13)
        .background {
            if let fill {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill.gradient)
            }
        }
    }

    private var ring: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                selected ? Color.accentColor : DesignSystem.Colors.hairline,
                lineWidth: selected ? 2 : 1)
    }

    private var checkBadge: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white, Color.accentColor)
            .padding(5)
            .transition(.scale.combined(with: .opacity))
    }
}

/// A wallpaper-like stage backdrop for the Appearance previews. A flat window-gray gradient makes glass
/// frost invisible and card transparency look dead (there's no high-frequency detail to blur and no
/// off-card color to show through), so the Transparency slider appears to do nothing even when it
/// works. A subtle checkerboard under a color wash gives the preview real "desktop" to see through.
/// `Canvas`/`LinearGradient` have no intrinsic size, so this never affects the surrounding layout.
private struct PreviewBackdrop: View {
    var body: some View {
        Canvas { ctx, size in
            let tile: CGFloat = 22
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = 0
                while x < size.width {
                    let odd = (Int(x / tile) + Int(y / tile)) % 2 == 0
                    ctx.fill(
                        Path(CGRect(x: x, y: y, width: tile, height: tile)),
                        with: .color(odd ? Color(white: 0.30) : Color(white: 0.42)))
                    x += tile
                }
                y += tile
            }
        }
        .overlay(
            LinearGradient(
                colors: [.blue.opacity(0.45), .purple.opacity(0.45), .teal.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// A non-interactive, miniature rendering of the real switcher HUD for the Appearance pane. It drives
/// the production `SwitcherView` with a stub `SwitcherViewModel` seeded with sample windows, so the
/// preview is always faithful — any change to the HUD's real rendering shows up here for free.
struct SwitcherPreview: View {

    let appearance: Appearance

    @StateObject private var model = SwitcherPreview.makeModel()

    /// Compact pinned-header stage. `fitScale` below is height-aware, so a shorter stage scales the HUD
    /// DOWN rather than clipping it.
    private let stageHeight: CGFloat = 184
    private let stagePadding: CGFloat = 14

    /// The preview renders at a FIXED size. The Size slider resizes the LIVE switcher, not this preview
    /// — the scaled-down preview didn't represent size faithfully, so it's decoupled. Theme and opacity
    /// still flow through.
    private var previewAppearance: Appearance {
        var a = appearance
        a.scale = 1
        return a
    }

    var body: some View {
        // The stage size comes from the flexible backdrop (no intrinsic width), and the scaled HUD is
        // drawn as an `.overlay` — overlays never influence their parent's layout size, so the HUD's
        // unscaled `400·scale` width can't propagate up and widen the settings detail column when the
        // Size slider changes. A wallpaper-like backdrop also lets glass frost + transparency read.
        PreviewBackdrop()
            .frame(height: stageHeight)
            .frame(maxWidth: .infinity)
            .overlay {
                themedPreview
                    .scaleEffect(fitScale, anchor: .center)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                    .strokeBorder(DesignSystem.Colors.hairline, lineWidth: 1)
            )
            .onAppear {
                model.appearance = previewAppearance
                model.isPresented = true
            }
            .onChange(of: appearance) { model.appearance = previewAppearance }
    }

    /// The preview HUD, scoped to the theme's OWN scheme so it matches the live overlay. The real panel
    /// now pins its window appearance to `ResolvedTheme.panelAppearance` (keyed off `preferredScheme`),
    /// so a dark color theme stays dark regardless of the system appearance; the preview mirrors that by
    /// scoping the same scheme via `environment` (kept local so it never leaks to the settings window).
    /// `nil` (Follow System + System) applies no override, exactly like the panel — it follows the window.
    @ViewBuilder
    private var themedPreview: some View {
        let view = SwitcherView(model: model, isPreview: true)
        if let scheme = appearance.resolved.preferredScheme {
            view.environment(\.colorScheme, scheme)
        } else {
            view
        }
    }

    /// Fit the HUD card into the (compact) stage in both dimensions; never upscale. Height-aware so a
    /// short stage scales the HUD down instead of clipping it. `cardHeight` is an analytic over-estimate
    /// of the HUD (header + 3 rows + footer ≈ 224) — deliberately NOT measured, so no measure→state loop.
    private var fitScale: CGFloat {
        let s = CGFloat(previewAppearance.scale)
        let cardWidth = 400 * s + DesignSystem.Spacing.xl * 2 * s
        let cardHeight: CGFloat = 240 * s
        let availW: CGFloat = 440
        let availH = stageHeight - stagePadding * 2
        return min(1, availW / cardWidth, availH / cardHeight)
    }

    @MainActor
    private static func makeModel() -> SwitcherViewModel {
        let model = SwitcherViewModel()
        model.appName = "Safari"
        model.appIcon = Image(nsImage: NSWorkspace.shared.icon(forFile: "/Applications/Safari.app"))
        model.items = [
            SwitcherItem(id: 1, title: "Apple - Start Page"),
            SwitcherItem(id: 2, title: "Hither - window switching"),
            SwitcherItem(id: 3, title: "Downloads"),
        ]
        model.selection = 1  // highlight the middle row so the selection color is front-and-center
        model.currentWindowId = 1  // show the "current" dot on the first row
        model.isPresented = true
        return model
    }
}

/// A non-interactive miniature of the Search Switch palette for its Appearance pane — drives the real
/// `PaletteView` with a stub model so the preview is the actual palette shape, not the switcher HUD.
struct PalettePreview: View {

    let appearance: Appearance

    @StateObject private var model = PalettePreview.makeModel()

    /// The preview renders at a FIXED size (the Size slider resizes the live palette, not this preview).
    private var previewAppearance: Appearance {
        var a = appearance
        a.scale = 1
        return a
    }

    /// The preview stage's fixed height. Compact for the pinned header; the palette is height-bound so
    /// it scales down (never clips). `paletteHeight` stays the true intrinsic height below.
    private let stageHeight: CGFloat = 236
    /// Inset the stage leaves around the fitted palette so it never touches the rounded border.
    private let stagePadding: CGFloat = 16

    var body: some View {
        // Backdrop sizes the stage; the scaled palette is an `.overlay` so its unscaled `640·scale`
        // width never propagates up to widen the settings content when the Size slider changes.
        PreviewBackdrop()
            .frame(height: stageHeight)
            .frame(maxWidth: .infinity)
            .overlay {
                themedPreview
                    .scaleEffect(fitScale, anchor: .center)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                    .strokeBorder(DesignSystem.Colors.hairline, lineWidth: 1)
            )
            .onAppear {
                model.appearance = previewAppearance
                model.isPresented = true
            }
            .onChange(of: appearance) { model.appearance = previewAppearance }
    }

    /// The preview palette with its Light/Dark choice scoped to this subtree only (via `environment`)
    /// and `isPreview: true` so `PaletteView` suppresses `preferredColorScheme` — otherwise the palette's
    /// scheme would bubble up and flip the whole settings window. `.system` applies no override.
    @ViewBuilder
    private var themedPreview: some View {
        let palette = PaletteView(
            model: model,
            onMoveUp: {}, onMoveDown: {}, onCommit: {}, onCancel: {}, onPick: { _ in },
            onQueryChanged: {}, isPreview: true)
        // Scope to the theme's own scheme so the preview matches the live palette, which now pins its
        // window appearance to ResolvedTheme.panelAppearance (keyed off preferredScheme). nil (Follow
        // System + System) applies no override — follows the window, exactly like the panel.
        if let scheme = appearance.resolved.preferredScheme {
            palette.environment(\.colorScheme, scheme)
        } else {
            palette
        }
    }

    /// Fit the palette inside the stage in BOTH dimensions (never upscaling), using its ANALYTIC
    /// intrinsic size rather than a measured one. Measuring the live view (GeometryReader → PreferenceKey
    /// → @State) and feeding it back into `scaleEffect` recurses AppKit's update-constraints pass inside
    /// the settings window's `NSHostingView` and traps (SIGTRAP). The palette is `640·scale` wide, and
    /// its height is the search bar + a fixed `360·scale` list + footer + divider; `460·scale` is a
    /// deliberate slight over-estimate so the top of the search field is never clipped.
    private var fitScale: CGFloat {
        let s = CGFloat(previewAppearance.scale)
        let paletteWidth = 640 * s
        let paletteHeight = 460 * s  // close to the true intrinsic height so the fit isn't over-shrunk
        let availW: CGFloat = 620  // the stage spans the (capped) pane width
        let availH = stageHeight - stagePadding * 2
        return min(1, availW / paletteWidth, availH / paletteHeight)
    }

    @MainActor
    private static func makeModel() -> PaletteViewModel {
        let model = PaletteViewModel()
        model.query = ""
        // Enough sample rows to populate the fixed-height list so the preview card reads as a full
        // palette (not a mostly-empty box). Icons resolve for common apps; the rest fall back to the
        // generic window glyph, which is exactly what the live palette shows.
        func icon(_ path: String) -> NSImage { NSWorkspace.shared.icon(forFile: path) }
        model.items = [
            PaletteViewModel.Item(
                id: 1, pid: 0, windowTitle: "Apple - Start Page", appName: "Safari",
                icon: icon("/Applications/Safari.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 2, pid: 0, windowTitle: "Hither - window switching", appName: "Xcode",
                icon: icon("/Applications/Xcode.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 3, pid: 0, windowTitle: "Downloads", appName: "Finder",
                icon: icon("/System/Library/CoreServices/Finder.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 4, pid: 0, windowTitle: "Inbox - 3 unread", appName: "Mail",
                icon: icon("/System/Applications/Mail.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 5, pid: 0, windowTitle: "Design review", appName: "Notes",
                icon: icon("/System/Applications/Notes.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 6, pid: 0, windowTitle: "#general", appName: "Slack", icon: nil, bounds: nil),
            PaletteViewModel.Item(
                id: 7, pid: 0, windowTitle: "Release checklist", appName: "Reminders",
                icon: icon("/System/Applications/Reminders.app"), bounds: nil),
            PaletteViewModel.Item(
                id: 8, pid: 0, windowTitle: "Hither - main.swift", appName: "Terminal",
                icon: icon("/System/Applications/Utilities/Terminal.app"), bounds: nil),
        ]
        model.selection = 0
        model.isPresented = true
        return model
    }
}

/// Applies macOS 26's soft scroll-edge effect at the top of a scroll view, so content scrolling under
/// the pinned preview fades at the boundary. A single-type ViewModifier (no-op below macOS 26).
private struct SoftTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}
