import SwiftUI

/// The command palette UI: a search field over a scrolling list of windows (app icon + title + app
/// name), themed via the same `ResolvedTheme` seam as the switcher HUD so the two match. Selection,
/// navigation, and commit are driven by the controller via `PaletteSearchField` + the view model.
struct PaletteView: View {

    @ObservedObject var model: PaletteViewModel
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onPick: (Int) -> Void
    var onQueryChanged: () -> Void
    /// When `true` (the settings live preview), the view does NOT apply `preferredColorScheme` — that
    /// preference bubbles up to the hosting window and would flip the entire settings window (and app
    /// chrome) to the palette's light/dark theme. The preview scopes the scheme via `.environment`
    /// instead. Mirrors `SwitcherView.isPreview`.
    var isPreview: Bool = false

    @Namespace private var glassNamespace

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Adjusted for Reduce Transparency / Increase Contrast (a custom color theme can't honor those on
    /// its own; the Follow-System glass path already adapts). Resolved once per `body` evaluation.
    private var theme: ResolvedTheme {
        model.appearance.resolved.adjustedForAccessibility(
            reduceTransparency: reduceTransparency, increaseContrast: colorSchemeContrast == .increased)
    }
    /// Search Switch honors its own appearance's size + transparency (independent of the switcher HUD).
    private var scale: CGFloat { CGFloat(model.appearance.scale) }

    var body: some View {
        Group {
            if theme.usesSystemGlass {
                if #available(macOS 26.0, *) {
                    GlassEffectContainer { animatedContent.glassEffect(.regular, in: .rect(cornerRadius: 16 * scale)) }
                } else {
                    // Unlike the switcher, PalettePanel has no NSVisualEffectView backing — supply a
                    // material card here so the palette isn't bare text over the desktop on macOS < 26.
                    animatedContent.background(materialCard)
                }
            } else if theme.showsThroughBacking {
                // Translucent theme or user transparency: on macOS 26 tinted glass; below, a tinted veil
                // over a material so it frosts (not just fades to desktop).
                if #available(macOS 26.0, *) {
                    // See-through is driven by FADING the themed card over untinted `.regular` glass,
                    // not by the glass tint alpha (which barely changes perceived transparency because
                    // `.regular` glass density is fixed). The panel is clear over the desktop, so as
                    // `cardFillOpacity` falls the frosted glass (blurred wallpaper) shows through more —
                    // monotonic with the slider, and continuous with the opaque card at transparency≈0.
                    GlassEffectContainer {
                        animatedContent
                            .background(card.opacity(theme.cardFillOpacity))
                            .glassEffect(.regular, in: .rect(cornerRadius: 16 * scale))
                    }
                } else {
                    animatedContent.background(materialCard.overlay(card.opacity(theme.cardFillOpacity)))
                }
            } else {
                animatedContent.background(card)
            }
        }
        .frame(width: 640 * scale)
        .preferredColorScheme(isPreview ? nil : theme.preferredScheme)
        .onChange(of: model.query) { onQueryChanged() }
    }

    /// The card's inner content, springing in on present. Kept SEPARATE from the glass/background (the
    /// entrance transform lives INSIDE the glass wrap, not around it) so the glass composites OPAQUE and
    /// static at order-front — paying its one-time Liquid Glass Metal-shader/backdrop cost on the first
    /// static frame instead of mid-spring. `prewarm()`'s detached hosting view never composites to a
    /// drawable, so the glass would otherwise first rasterize during the very first open's entrance — the
    /// one-time hitch users saw. `scaleEffect`/`opacity` don't affect layout, so the glass frame and the
    /// window's `fittingSize` stay identical; only the content inside visibly scales/fades.
    /// Reduce-motion users get opacity only, no scale — mirrors `SwitcherView`.
    private var animatedContent: some View {
        content
            .scaleEffect(reduceMotion ? 1 : (model.isPresented ? 1 : 0.98))
            .opacity(model.isPresented ? 1 : 0)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.24, dampingFraction: 0.86),
                value: model.isPresented
            )
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
            .fill(theme.cardGradient)
            .overlay(
                RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                    .strokeBorder(theme.borderGradient, lineWidth: theme.borderWidth))
    }

    /// A blurred material card — the pre-macOS-26 backing the palette panel doesn't otherwise provide.
    private var materialCard: some View {
        RoundedRectangle(cornerRadius: 16 * scale, style: .continuous).fill(.regularMaterial)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar
            Rectangle().fill(theme.border).frame(height: 1)
            list
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchBar: some View {
        HStack(spacing: 10 * scale) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16 * scale, weight: .medium))
                .foregroundStyle(theme.textSecondary)
            PaletteSearchField(
                text: $model.query, fontSize: 18 * scale, autoFocus: !isPreview,
                onMoveUp: onMoveUp, onMoveDown: onMoveDown, onCommit: onCommit, onCancel: onCancel)
        }
        .padding(.horizontal, 18 * scale)
        .padding(.vertical, 16 * scale)
    }

    /// Always occupies a constant height (loading, empty, and loaded), so the panel is sized correctly
    /// at present time and the list doesn't get clipped when windows finish loading a moment later.
    @ViewBuilder
    private var list: some View {
        if model.items.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: model.isLoading ? "hourglass" : "macwindow")
                Text(model.isLoading ? "Loading windows…" : "No matching windows")
            }
            .font(.system(size: 13 * scale))
            .foregroundStyle(theme.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .frame(height: 360 * scale)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2 * scale) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            row(item, selected: index == model.selection)
                                .id(index)
                                .contentShape(Rectangle())
                                .onTapGesture { onPick(index) }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(
                                    item.windowTitle.isEmpty
                                        ? item.appName : "\(item.windowTitle), \(item.appName)"
                                )
                                .accessibilityAddTraits(
                                    index == model.selection ? [.isButton, .isSelected] : .isButton
                                )
                                .accessibilityAction { onPick(index) }
                        }
                    }
                    .padding(8 * scale)
                }
                .frame(height: 360 * scale)
                // nil anchor = minimal scroll (a no-op when the row is already visible), so arrowing
                // through visible rows doesn't re-center the list on every step.
                .onChange(of: model.selection) {
                    if reduceMotion {
                        proxy.scrollTo(model.selection)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(model.selection) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: PaletteViewModel.Item, selected: Bool) -> some View {
        let label = HStack(spacing: 10 * scale) {
            if let icon = item.icon {
                Image(nsImage: icon).resizable().frame(width: 26 * scale, height: 26 * scale)
            } else {
                Image(systemName: "macwindow").frame(width: 26 * scale, height: 26 * scale)
            }
            VStack(alignment: .leading, spacing: 1) {
                titleText(item.windowTitle.isEmpty ? item.appName : item.windowTitle, selected: selected)
                Text(item.appName)
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(selected ? theme.accentText.opacity(0.8) : theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8 * scale)
            if selected {
                Image(systemName: "return").font(.system(size: 11 * scale, weight: .semibold))
                    .foregroundStyle(theme.accentText.opacity(0.9))
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 8 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)

        if selected {
            label.background(
                RoundedRectangle(cornerRadius: 9 * scale, style: .continuous).fill(theme.accent.gradient))
        } else {
            label
        }
    }

    /// Middle truncation preserves the distinguishing suffix (the macOS convention); honors the
    /// appearance's truncation toggle the same way `SwitcherView.titleText` does.
    @ViewBuilder
    private func titleText(_ title: String, selected: Bool) -> some View {
        let text = Text(title)
            .font(.system(size: 14 * scale, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? theme.accentText : theme.text)
        if model.appearance.truncateTitles {
            text.lineLimit(1).truncationMode(.middle)
        } else {
            text.lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 14 * scale) {
            hint(["↑", "↓"], "Navigate")
            hint(["⏎"], "Switch")
            hint(["esc"], "Close")
            Spacer()
            Text("\(model.items.count)")
                .font(.system(size: 11 * scale, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.horizontal, 18 * scale)
        .padding(.vertical, 10 * scale)
        .overlay(alignment: .top) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    private func hint(_ glyphs: [String], _ label: String) -> some View {
        HStack(spacing: 5 * scale) {
            HStack(spacing: 3 * scale) {
                ForEach(glyphs, id: \.self) { g in
                    Text(g)
                        .font(.system(size: 10 * scale, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 5 * scale).padding(.vertical, 1.5 * scale)
                        .background(
                            RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                                .fill(theme.border.opacity(0.6)))
                }
            }
            Text(label).font(.system(size: 10.5 * scale, weight: .medium))
                .foregroundStyle(theme.textSecondary)
        }
        // One spoken element per hint (keycaps + label together) instead of per-keycap glyph fragments.
        .accessibilityElement(children: .combine)
    }
}
