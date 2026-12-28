import SwiftUI

/// Alt-Tab-style floating window picker HUD.
///
/// Renders Liquid Glass with morphing row highlights on macOS 26+, falling back cleanly on
/// macOS 14–25. Respects HUD size, truncation, Differentiate Without Color, type-to-filter, and
/// configurable action-key hints.
struct SwitcherView: View {

    let viewModel: SwitcherViewModel

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Namespace private var glassNamespace

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                cardContent
                    .glassEffect(.clear, in: .rect(cornerRadius: 16))
            }
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        let config = viewModel.pickerConfig
        return VStack(alignment: .leading, spacing: 8) {
            header(size: config.size)

            if viewModel.isFilterPinned || !viewModel.filterQuery.isEmpty {
                filterBar
            }

            if viewModel.items.isEmpty {
                Text("No matching windows")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                        row(item: item, selected: index == viewModel.selection, config: config)
                    }
                }
            }

            if let hints = actionHintItems(config.actions), !hints.isEmpty {
                actionLegend(hints: hints, pinned: viewModel.isFilterPinned)
            }
        }
        .padding(14)
        .frame(width: config.size.panelWidth, alignment: .leading)
    }

    private func header(size: PickerSize) -> some View {
        HStack(spacing: 8) {
            if let icon = viewModel.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.iconSize, height: size.iconSize)
            }

            Text(viewModel.appName)
                .font(size == .large ? .title3.weight(.semibold) : .headline)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text("\(viewModel.items.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
        .padding(.bottom, 2)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            if viewModel.filterQuery.isEmpty {
                Text("Type to filter…")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                Text(viewModel.filterQuery)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if viewModel.isFilterPinned {
                Text("⏎ Switch · ⎋ Cancel")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        )
    }

    @ViewBuilder
    private func row(item: SwitcherRowItem, selected: Bool, config: PickerUIConfig) -> some View {
        let label = HStack(spacing: 7) {
            currentWindowIndicator(isCurrent: item.isCurrentWindow, selected: selected)

            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(rowFont(for: config.size))
                .lineLimit(1)
                .truncationMode(truncationMode(for: config.truncation))
                .foregroundStyle(rowForeground(selected: selected, minimized: item.isMinimized))

            Spacer(minLength: 4)

            if item.isMinimized {
                Image(systemName: "minus.circle")
                    .font(.caption)
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, config.size.verticalPadding)

        if #available(macOS 26.0, *) {
            if selected {
                label
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(0.5))
                    )
                    .glassEffect(.regular.tint(.accentColor), in: .rect(cornerRadius: 7))
                    .glassEffectID("selection", in: glassNamespace)
            } else {
                label
            }
        } else {
            label
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.clear)
                )
        }
    }

    @ViewBuilder
    private func currentWindowIndicator(isCurrent: Bool, selected: Bool) -> some View {
        if isCurrent {
            if differentiateWithoutColor {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(selected ? Color.white : Color.green)
                    .frame(width: 10)
            } else {
                Circle()
                    .fill(selected ? Color.white : Color.green)
                    .frame(width: 7, height: 7)
                    .frame(width: 10)
            }
        } else {
            Color.clear
                .frame(width: 10, height: 7)
        }
    }

    private func actionLegend(hints: [(key: String, label: String)], pinned: Bool) -> some View {
        HStack(spacing: 10) {
            if !pinned {
                ForEach(hints, id: \.label) { hint in
                    HStack(spacing: 3) {
                        Text(hint.key.uppercased())
                            .font(.caption2.weight(.semibold).monospaced())
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.primary.opacity(0.1))
                            )
                        Text(hint.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if !pinned {
                Text("/ Filter")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 4)
    }

    private func actionHintItems(_ actions: PickerActionsConfig) -> [(key: String, label: String)]? {
        var result: [(key: String, label: String)] = []
        if !actions.close.isEmpty { result.append((actions.close, "Close")) }
        if !actions.minimize.isEmpty { result.append((actions.minimize, "Minimize")) }
        if !actions.quit.isEmpty { result.append((actions.quit, "Quit")) }
        return result
    }

    private func rowFont(for size: PickerSize) -> Font {
        switch size {
        case .compact: return .callout
        case .regular: return .body
        case .large: return .body.weight(.medium)
        }
    }

    private func rowForeground(selected: Bool, minimized: Bool) -> Color {
        if selected {
            return .white
        }
        return minimized ? .secondary : .primary
    }

    private func truncationMode(for truncation: TitleTruncation) -> Text.TruncationMode {
        switch truncation {
        case .head: return .head
        case .middle: return .middle
        case .tail: return .tail
        }
    }
}
