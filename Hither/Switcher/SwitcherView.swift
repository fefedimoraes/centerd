import SwiftUI

/// The Alt-Tab-style HUD: an app header above a vertical list of window titles, with the currently
/// selected row highlighted and the active window marked, plus a quiet keyboard-hint footer.
///
/// The whole look is driven by `model.appearance.resolved` (a `ResolvedTheme`). In **Follow System**
/// mode the card and selection use Liquid Glass on macOS 26 (`glassEffect`) — an `NSVisualEffectView`
/// backing on earlier systems — with semantic text, reproducing the native look. In a **color theme**
/// mode the card is an explicit opaque gradient + border and the selection is a solid accent gradient,
/// so the user's colors render at full fidelity over any desktop (adaptive glass alone washes a tint
/// out over a bright wallpaper — the reason a tint could look right in Settings but not on the live HUD).
///
/// Sizes derive from `appearance.scale`. The entrance/exit (a subtle scale + fade) is driven by
/// `model.isPresented`, which the hosting panel flips.
struct SwitcherView: View {

    @ObservedObject var model: SwitcherViewModel

    /// When `true` (the settings live preview), the view does NOT apply `preferredColorScheme` — that
    /// preference would flow up and flip the ENTIRE settings window's appearance. The preview scopes
    /// the theme to its own subtree via `.environment(\.colorScheme,)` instead.
    var isPreview: Bool = false

    @Namespace private var glassNamespace

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var scale: CGFloat { CGFloat(model.appearance.scale) }
    private var cardRadius: CGFloat { DesignSystem.Radius.xl * scale }
    private var rowRadius: CGFloat { DesignSystem.Radius.md * scale }

    /// The resolved palette + derivations for the current appearance (Follow System vs a color theme),
    /// adjusted for Reduce Transparency / Increase Contrast (a custom color theme can't honor those on
    /// its own; Follow-System glass already adapts). Resolved once per `body` evaluation.
    private var theme: ResolvedTheme {
        model.appearance.resolved.adjustedForAccessibility(
            reduceTransparency: reduceTransparency, increaseContrast: colorSchemeContrast == .increased)
    }

    var body: some View {
        Group {
            if theme.usesSystemGlass {
                if #available(macOS 26.0, *) {
                    GlassEffectContainer {
                        animatedContent.glassEffect(.regular, in: .rect(cornerRadius: cardRadius))
                    }
                } else {
                    animatedContent  // pre-26 Follow System: the panel's NSVisualEffectView supplies the blur
                }
            } else if theme.showsThroughBacking {
                // Translucent theme OR user-dialed transparency: a tinted glass card over the desktop.
                // On macOS 26 the tint rides Liquid Glass; below that the panel's NSVisualEffectView
                // supplies the blur and we paint a semi-transparent tinted veil on top (see
                // `SwitcherPanel.syncBackingRadius`).
                if #available(macOS 26.0, *) {
                    // Drive see-through by FADING the tinted `veilCard` (its fill opacity is already
                    // `cardFillOpacity`) over untinted `.regular` glass, rather than by the glass tint
                    // alpha — `.regular` glass density is fixed, so tint changes barely move perceived
                    // transparency. On macOS 26 the panel skips the NSVisualEffectView and is clear over
                    // the desktop, so lowering the veil reveals the frosted wallpaper monotonically, and
                    // it stays continuous with the opaque card at transparency≈0.
                    GlassEffectContainer {
                        animatedContent
                            .background(veilCard)
                            .glassEffect(.regular, in: .rect(cornerRadius: cardRadius))
                    }
                } else {
                    animatedContent.background(veilCard)
                }
            } else {
                animatedContent.background(themedCard)  // color theme: explicit opaque gradient card
            }
        }
        .preferredColorScheme(isPreview ? nil : theme.preferredScheme)
    }

    /// The card's inner content, springing in on present. Kept SEPARATE from the glass/background (the
    /// entrance transform lives INSIDE the glass wrap, not around it) so the glass composites opaque and
    /// static at order-front — paying its one-time Liquid Glass shader/backdrop cost on the first static
    /// frame instead of mid-spring. `scaleEffect`/`opacity` don't affect layout, so the glass frame and
    /// the window's `fittingSize` stay identical; only the content inside visibly scales/fades. The
    /// window's own alpha fade (see `SwitcherPanel`) carries the drop shadow and the card itself.
    /// Reduce-motion users get opacity only, no scale — mirrors `PaletteView`.
    private var animatedContent: some View {
        content
            .scaleEffect(reduceMotion ? 1 : (model.isPresented ? 1 : 0.96))
            .opacity(model.isPresented ? 1 : 0)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.26, dampingFraction: 0.82),
                value: model.isPresented
            )
    }

    /// The opaque themed card for color-theme mode: a gradient fill, a gradient border rim, and a soft
    /// top specular highlight so a flat gradient still reads as a physical card.
    private var themedCard: some View {
        let shape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        // Additive specular scaled by the card's darkness — subtle on dark themes, near-zero on a
        // light custom card (where a strong `.plusLighter` white would blow out the top edge).
        let specular = 0.10 * (1 - theme.cardTop.relativeLuminance)
        return shape.fill(theme.cardGradient)
            .overlay(shape.strokeBorder(theme.borderGradient, lineWidth: theme.borderWidth * scale))
            .overlay(
                shape.fill(
                    LinearGradient(colors: [.white.opacity(specular), .clear], startPoint: .top, endPoint: .center)
                )
                .blendMode(.plusLighter)
            )
            .compositingGroup()
    }

    /// The see-through themed card for pre-macOS-26 systems (translucent theme and/or user
    /// transparency): a semi-transparent tinted gradient veil over the panel's blurred backing, with
    /// the same gradient border rim as the opaque card. Fill opacity comes from `theme.cardFillOpacity`.
    private var veilCard: some View {
        let shape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        let o = theme.cardFillOpacity
        return shape.fill(
            LinearGradient(
                colors: [theme.cardTop.opacity(o), theme.cardBottom.opacity(o)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(shape.strokeBorder(theme.borderGradient, lineWidth: theme.borderWidth * scale))
        .compositingGroup()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg * scale) {
            header
            hairline
            rows
            hairline
            footer
        }
        .padding(DesignSystem.Spacing.xl * scale)
        .frame(width: 400 * scale, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: DesignSystem.Spacing.lg * scale) {
            if let icon = model.appIcon {
                icon
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30 * scale, height: 30 * scale)
            }

            Text(model.appName)
                .font(.system(size: 16 * scale, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignSystem.Spacing.md * scale)

            Chip(text: windowCountText, scale: scale)
        }
        .padding(.horizontal, DesignSystem.Spacing.xs * scale)
    }

    private var windowCountText: String {
        let n = model.items.count
        return "\(n) window\(n == 1 ? "" : "s")"
    }

    /// A hairline separator that reads on both the glass and the themed card.
    private var hairline: some View {
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
            .padding(.horizontal, DesignSystem.Spacing.xs * scale)
    }

    // MARK: - Rows

    @ViewBuilder
    private var rows: some View {
        if model.items.isEmpty {
            emptyState
        } else if needsScroll {
            // Many windows: cap the list to the screen's height budget and keep the selection in
            // view. Without this a plain VStack sizes the panel past `visibleFrame` and the
            // cycled-to selection can sit off-screen with no way to see it (mirrors `PaletteView`'s
            // capped list).
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    rowsStack
                }
                .frame(height: scrollAreaHeight)
                .onChange(of: model.selection) { _, newValue in
                    guard model.items.indices.contains(newValue) else { return }
                    // nil anchor = minimal scroll (no-op when the row is already visible).
                    if reduceMotion {
                        proxy.scrollTo(model.items[newValue].id)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(model.items[newValue].id) }
                    }
                }
                .onAppear {
                    // The default selection (index 1, Cmd+Tab-style) is normally near the top, but a
                    // re-present mid-session can start anywhere.
                    guard model.items.indices.contains(model.selection) else { return }
                    proxy.scrollTo(model.items[model.selection].id)
                }
            }
        } else {
            rowsStack
        }
    }

    private var rowsStack: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                row(item: item, selected: index == model.selection)
            }
        }
    }

    /// Single-line row height: the label's `minHeight` plus its vertical padding. Wrapped two-line
    /// titles (`truncateTitles` off) run taller than this estimate, so a list near the cap may start
    /// scrolling slightly early — the safe direction (the panel never outgrows the screen by more
    /// than the wrap slack, and the origin clamp keeps it on-screen regardless).
    private var rowHeight: CGFloat { (22 + 2 * DesignSystem.Spacing.sm) * scale }
    private var rowSpacing: CGFloat { DesignSystem.Spacing.xxs * scale }

    /// Height budget for the rows region: the panel's screen budget minus the card chrome (outer
    /// padding, header, hairlines, footer, stack gaps ≈ 120 × scale). Never below three rows so the
    /// list stays usable on absurdly small budgets.
    private var rowsAreaCap: CGFloat {
        max(rowHeight * 3 + rowSpacing * 2, model.maxPanelHeight - 120 * scale)
    }

    private var estimatedRowsHeight: CGFloat {
        let n = CGFloat(model.items.count)
        return n * rowHeight + max(0, n - 1) * rowSpacing
    }

    private var needsScroll: Bool { estimatedRowsHeight > rowsAreaCap }

    /// The scroll viewport height: the largest whole-row multiple that fits the cap, so the list
    /// never cuts a row in half at rest.
    private var scrollAreaHeight: CGFloat {
        let unit = rowHeight + rowSpacing
        let wholeRows = max(3, Int((rowsAreaCap + rowSpacing) / unit))
        return CGFloat(wholeRows) * unit - rowSpacing
    }

    /// Shown when there are no windows to list.
    private var emptyState: some View {
        HStack(spacing: DesignSystem.Spacing.md * scale) {
            Image(systemName: "macwindow")
                .font(.system(size: 13 * scale, weight: .regular))
                .foregroundStyle(theme.textSecondary)
            Text("No windows")
                .font(.system(size: 13 * scale))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignSystem.Spacing.lg * scale)
        .padding(.vertical, DesignSystem.Spacing.lg * scale)
    }

    @ViewBuilder
    private func row(item: SwitcherItem, selected: Bool) -> some View {
        let title = item.title.isEmpty ? "Untitled" : item.title
        let isCurrent = item.id == model.currentWindowId

        let label =
            HStack(spacing: DesignSystem.Spacing.md * scale) {
                currentMarker(isCurrent: isCurrent, selected: selected)
                titleText(title, selected: selected)
                Spacer(minLength: DesignSystem.Spacing.md * scale)
                // A return glyph on the selected row makes "⏎ activates *this*" self-evident.
                if selected {
                    Image(systemName: "return")
                        .font(.system(size: 10 * scale, weight: .semibold))
                        .foregroundStyle(theme.accentText.opacity(0.9))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 22 * scale, alignment: .leading)
            .padding(.horizontal, DesignSystem.Spacing.lg * scale)
            .padding(.vertical, DesignSystem.Spacing.sm * scale)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(isCurrent ? "\(title), current window" : title)
            .accessibilityAddTraits(selected ? .isSelected : [])

        if theme.usesSystemGlass, #available(macOS 26.0, *) {
            // An opaque accent gradient UNDER the glass so the selection reads on any desktop backdrop
            // (adaptive glass tint alone washes out over bright wallpaper). The glass supplies the
            // specular rim and the row-to-row morph (exactly one element holds the "selection" id).
            // NOTE: the accent fill + glass are applied as a `.background` on the SAME `label` that
            // unselected rows use — NOT a `ZStack { shape; label }`, whose greedy shape inflated the
            // selected row's height (the "selection bar is double size" bug).
            if selected {
                label
                    .background(
                        RoundedRectangle(cornerRadius: rowRadius, style: .continuous)
                            .fill(theme.accent.gradient)
                            .opacity(0.92)
                    )
                    .glassEffect(.regular.tint(theme.accent), in: .rect(cornerRadius: rowRadius))
                    .glassEffectID("selection", in: glassNamespace)
            } else {
                label
            }
        } else {
            // Color theme (any OS) or pre-26 Follow System: a solid accent gradient fill.
            label.background {
                if selected {
                    RoundedRectangle(cornerRadius: rowRadius, style: .continuous).fill(theme.accent.gradient)
                }
            }
        }
    }

    @ViewBuilder
    private func titleText(_ title: String, selected: Bool) -> some View {
        let text = Text(title)
            .font(.system(size: 13.5 * scale, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? theme.accentText : theme.text)
        if model.appearance.truncateTitles {
            text.lineLimit(1).truncationMode(.middle)
        } else {
            text.lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The "you are here" marker for the currently active window, in a fixed-width leading gutter so
    /// titles stay aligned. The theme's marker color (default green, orthogonal to the selection
    /// accent); a checkmark when the user prefers to differentiate without color. On the selected row
    /// it gains a contrasting ring so it stays visible even when the selection color matches it.
    @ViewBuilder
    private func currentMarker(isCurrent: Bool, selected: Bool) -> some View {
        Group {
            if isCurrent {
                if differentiateWithoutColor {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10 * scale, weight: .bold))
                        .foregroundStyle(selected ? theme.accentText : theme.marker)
                } else {
                    Circle()
                        .fill(theme.marker)
                        .frame(width: 7 * scale, height: 7 * scale)
                        .overlay {
                            if selected {
                                Circle().stroke(theme.accentText, lineWidth: 1.5 * scale).padding(-1 * scale)
                            }
                        }
                        .shadow(color: theme.marker.opacity(0.5), radius: 2 * scale)
                }
            } else {
                Color.clear
            }
        }
        .frame(width: 10 * scale, height: 10 * scale)
    }

    // MARK: - Footer

    /// A quiet keyboard legend — the switcher is modal and keyboard-only. Kept small and de-emphasized.
    private var footer: some View {
        HStack(spacing: DesignSystem.Spacing.lg * scale) {
            hint(glyphs: ["↑", "↓"], label: "Navigate")
            hint(glyphs: ["⏎"], label: "Switch")
            hint(glyphs: ["esc"], label: "Cancel")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DesignSystem.Spacing.xs * scale)
    }

    private func hint(glyphs: [String], label: String) -> some View {
        HStack(spacing: DesignSystem.Spacing.xs * scale) {
            HStack(spacing: DesignSystem.Spacing.xxs * scale) {
                ForEach(glyphs, id: \.self) { hintCap($0) }
            }
            Text(label)
                .font(.system(size: 10.5 * scale, weight: .medium))
                .foregroundStyle(theme.textSecondary)
        }
    }

    /// A small keycap for the footer legend. A single hint may be a multi-character label like `esc`,
    /// so each is drawn as one cap rather than split per character.
    private func hintCap(_ glyph: String) -> some View {
        Text(glyph)
            .font(.system(size: 10 * scale, weight: .medium, design: .rounded))
            .foregroundStyle(theme.textSecondary)
            .frame(minWidth: 15 * scale)
            .padding(.horizontal, DesignSystem.Spacing.xs * scale)
            .padding(.vertical, 1.5 * scale)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm * scale, style: .continuous)
                    .fill(theme.border.opacity(0.6))
            )
    }

}
