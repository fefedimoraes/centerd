import SwiftUI

/// The Alt-Tab-style HUD: an app header above a vertical list of window titles, with the
/// currently selected row highlighted.
///
/// On macOS 26+ the card and the selection highlight use Liquid Glass (`glassEffect`), and the
/// highlight morphs between rows as the selection cycles. On earlier systems it falls back to the
/// classic accent-color highlight (the panel supplies an `NSVisualEffectView` backing there).
///
/// Sizes derive from `appearance.scale`, so the whole HUD grows or shrinks with the user's setting,
/// and `appearance.theme` pins the color scheme.
struct SwitcherView: View {

    @ObservedObject var model: SwitcherViewModel

    @Namespace private var glassNamespace

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var scale: CGFloat { CGFloat(model.appearance.scale) }
    private var baseWidth: CGFloat { 360 * scale }
    private var iconSize: CGFloat { 24 * scale }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer {
                    content
                        .glassEffect(.clear, in: .rect(cornerRadius: 16 * scale))
                }
            } else {
                content
            }
        }
        .preferredColorScheme(colorScheme)
    }

    private var colorScheme: ColorScheme? {
        switch model.appearance.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            HStack(spacing: 8 * scale) {
                if let icon = model.appIcon {
                    icon
                        .resizable()
                        .frame(width: iconSize, height: iconSize)
                }
                Text(model.appName)
                    .font(.system(size: 15 * scale, weight: .semibold))
                    .lineLimit(1)

                if !model.filter.isEmpty {
                    Spacer(minLength: 8 * scale)
                    Label(model.filter, systemImage: "magnifyingglass")
                        .font(.system(size: 12 * scale))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.bottom, 2 * scale)

            if model.items.isEmpty {
                Text("No matching windows")
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8 * scale)
                    .padding(.vertical, 4 * scale)
            } else {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    row(item: item, selected: index == model.selection)
                }
            }
        }
        .padding(16 * scale)
        .frame(width: baseWidth, alignment: .leading)
    }

    @ViewBuilder
    private func row(item: SwitcherItem, selected: Bool) -> some View {
        let title = item.title.isEmpty ? "Untitled" : item.title
        let isCurrent = item.id == model.currentWindowId

        let label =
            HStack(spacing: 6 * scale) {
                currentMarker(isCurrent: isCurrent, selected: selected)
                titleText(title, selected: selected)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 4 * scale)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(isCurrent ? "\(title), current window" : title)

        if #available(macOS 26.0, *) {
            // Only the selected row carries a glass highlight; non-selected rows are plain text.
            // Because exactly one element ever holds the "selection" glassEffectID, the highlight
            // morphs from row to row as the selection moves.
            if selected {
                // The glass tint alone is too faint to read as "selected" over busy backdrops,
                // so back it with a translucent accent fill (close to the native switcher's
                // highlight). The shared glassEffectID keeps the highlight morphing between rows.
                label
                    .background(
                        RoundedRectangle(cornerRadius: 6 * scale)
                            .fill(Color.accentColor.opacity(0.5))
                    )
                    .glassEffect(.regular.tint(.accentColor), in: .rect(cornerRadius: 6 * scale))
                    .glassEffectID("selection", in: glassNamespace)
            } else {
                label
            }
        } else {
            label
                .background(
                    RoundedRectangle(cornerRadius: 6 * scale)
                        .fill(selected ? Color.accentColor : Color.clear)
                )
        }
    }

    @ViewBuilder
    private func titleText(_ title: String, selected: Bool) -> some View {
        let text = Text(title)
            .font(.system(size: 13 * scale))
            .foregroundStyle(selected ? Color.white : Color.primary)
        if model.appearance.truncateTitles {
            text.lineLimit(1).truncationMode(.middle)
        } else {
            text.lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The "you are here" marker for the currently active window, in a fixed-width leading gutter so
    /// titles stay aligned. A green dot (orthogonal to the blue selection accent, legible on both a
    /// plain and a highlighted row); a checkmark when the user prefers to differentiate without color.
    @ViewBuilder
    private func currentMarker(isCurrent: Bool, selected: Bool) -> some View {
        Group {
            if isCurrent {
                if differentiateWithoutColor {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9 * scale, weight: .bold))
                        .foregroundStyle(selected ? Color.white : Color.green)
                } else {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 7 * scale, weight: .bold))
                        .foregroundStyle(.green)
                }
            } else {
                Color.clear
            }
        }
        .frame(width: 12 * scale, height: 12 * scale)
    }

}
