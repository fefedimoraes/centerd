import SwiftUI

/// The branded header shown at the top of the status-bar menu, hosted inside the native `NSMenu`
/// via an `NSMenuItem.view` (`NSHostingView`). It is purely informational — an icon tile, the app
/// name, a live status line (Active / Needs permissions) with a colored dot, the number of
/// configured shortcuts, and the app version.
///
/// It intentionally uses only semantic SwiftUI styling (`.secondary`, `Color.accentColor`, system
/// green/orange) so it adapts to the menu's effective appearance, which is frequently the dark
/// "vibrant" menu appearance even while the system is in Light mode.
struct MenuHeaderView: View {

    /// Whether every required permission is granted and the tap is (or can be) armed.
    let isActive: Bool

    /// The number of enabled shortcut bindings (apps + spaces) currently installed.
    let shortcutCount: Int

    /// The user-facing app version, e.g. `1.4.0`.
    let version: String

    /// The fixed width of the header, which also sets the minimum width of the whole menu. Chosen
    /// to comfortably fit the status line without making the native text items below feel sparse.
    static let width: CGFloat = 260

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.lg) {
            iconTile
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                Text("Hither")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(isActive ? DesignSystem.Colors.positive : DesignSystem.Colors.warning)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: DesignSystem.Spacing.md)
            Text("v\(version)")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, DesignSystem.Spacing.xl)
        .padding(.vertical, DesignSystem.Spacing.lg)
        .frame(width: Self.width, alignment: .leading)
    }

    private var iconTile: some View {
        AccentTile(
            symbol: "rectangle.center.inset.filled",
            tint: isActive ? .accentColor : DesignSystem.Colors.warning, size: 30)
    }

    private var statusText: String {
        guard isActive else { return "Needs permissions" }
        let noun = shortcutCount == 1 ? "shortcut" : "shortcuts"
        return "Active · \(shortcutCount) \(noun)"
    }
}
