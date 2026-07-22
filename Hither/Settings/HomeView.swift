import SwiftUI

/// The Home pane — the app's landing surface, so the window reads as a real app rather than a bare
/// settings sheet. A status hero that surfaces the single most important next step, an adaptive
/// setup checklist, at-a-glance counts, and a friendly "most switched" insight. Purely reflective of
/// `SettingsStore` + the process's Accessibility trust; it never mutates windows.
struct HomeView: View {

    @ObservedObject var settings: SettingsStore
    @ObservedObject private var stats = SwitchStats.shared
    /// Navigates the sidebar to the Shortcuts pane (owned by `SettingsView`, which holds the selection).
    var goToShortcuts: (() -> Void)? = nil

    /// Re-checked when the window becomes active (the user may grant permission in System Settings and
    /// come back). `AXIsProcessTrusted()` is the Accessibility gate the switcher needs to function.
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    private var appCount: Int {
        settings.config.applications.values.filter {
            $0.enabled && ParsedShortcut(tokens: $0.shortcut) != nil
        }.count
    }
    private var spaceCount: Int {
        settings.config.spaces.filter {
            $0.enabled && ParsedShortcut(tokens: $0.shortcut) != nil
        }.count
    }
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
    }

    // The onboarding steps, in order, with their completion state.
    private var steps: [(done: Bool, title: String)] {
        [
            (accessibilityTrusted, "Grant Accessibility"),
            (appCount > 0, "Add your first shortcut"),
            (settings.config.options.launchAtLogin, "Launch at login"),
        ]
    }
    private var isSetUp: Bool { steps.allSatisfy(\.done) }

    var body: some View {
        // Evaluate the top-apps list ONCE per render (each call resolves app URLs + icons via
        // NSWorkspace); reuse it for both the presence check and the card.
        let top = stats.topApps(limit: 5)
        return ScrollView {
            // Inter-card spacing = .xl, matching every SettingsCard-based pane (General, Search
            // Switcher, Appearance); Home was the outlier at .xxl.
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                hero
                if !isSetUp { setupChecklist }
                statCards
                if !top.isEmpty { mostSwitched(top) }
                Text("Hither \(appVersion)")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            // Symmetric vertical inset, matching every other pane's ScrollView (Appearance, General,
            // Search Switcher all use .vertical, .xl) — Home was the outlier with top .md / bottom .xxl.
            .padding(.vertical, DesignSystem.Spacing.xl)
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in accessibilityTrusted = AXIsProcessTrusted() }
    }

    // MARK: - Hero

    /// A prominent status header that leads with the single biggest next step (or "active" when ready).
    private var hero: some View {
        // "Active" only when the switcher can actually do something: permission granted AND a shortcut
        // bound. Otherwise the hero leads with the single next step and offers the matching action.
        let ok = accessibilityTrusted && appCount > 0
        return HStack(spacing: DesignSystem.Spacing.lg) {
            Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 34))
                .foregroundStyle(ok ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(ok ? "Hither is active" : "Finish setup")
                    .font(.title2.weight(.semibold))
                Text(heroSubtitle)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !accessibilityTrusted {
                Button("Open Settings") { openAccessibilitySettings() }
                    .buttonStyle(.primaryGradient)
            } else if appCount == 0 {
                Button("Add Shortcut") { goToShortcuts?() }
                    .buttonStyle(.primaryGradient)
            }
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                .fill((ok ? Color.green : Color.orange).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                .strokeBorder((ok ? Color.green : Color.orange).opacity(0.25), lineWidth: 1))
    }

    private var heroSubtitle: String {
        if !accessibilityTrusted {
            return "Grant Accessibility so Hither can switch windows for you."
        }
        if appCount == 0 {
            return "Add your first app shortcut to start jumping between windows."
        }
        if settings.config.palette.enabled,
            let key = ParsedShortcut.displayString(for: settings.config.palette.shortcut)
        {
            return "Your shortcuts are armed and ready. Hold a chord, or press \(key) to search."
        }
        return "Your shortcuts are armed and ready. Hold a chord to jump between windows."
    }

    // MARK: - Setup checklist

    private var setupChecklist: some View {
        let done = steps.filter(\.done).count
        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack {
                Text("Getting started").font(.headline)
                Spacer()
                Text("\(done) of \(steps.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            checklistRow(
                done: accessibilityTrusted, "Grant Accessibility",
                "Lets Hither read windows and switch them.",
                actionTitle: "Open", action: openAccessibilitySettings)
            checklistRow(
                done: appCount > 0, "Add your first shortcut",
                "Bind a keyboard shortcut to an app you switch to often.",
                actionTitle: "Add", action: { goToShortcuts?() })
            checklistRow(
                done: settings.config.options.launchAtLogin, "Launch at login",
                "Keep Hither running every time you log in.",
                actionTitle: "Enable",
                action: { settings.update { $0.options.launchAtLogin = true } })
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func checklistRow(
        done: Bool, _ title: String, _ subtitle: String, actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(done ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(done, color: .secondary)
                    .foregroundStyle(done ? .secondary : .primary)
                if !done {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: DesignSystem.Spacing.md)
            if !done {
                Button(actionTitle, action: action).buttonStyle(.primaryGradient).controlSize(.small)
            }
        }
    }

    // MARK: - Stats

    private var statCards: some View {
        HStack(spacing: DesignSystem.Spacing.lg) {
            StatCard(
                symbol: "keyboard.fill", tint: .blue, value: appCount,
                label: appCount == 1 ? "App shortcut" : "App shortcuts")
            StatCard(
                symbol: "rectangle.split.3x1.fill", tint: .purple, value: spaceCount,
                label: spaceCount == 1 ? "Desktop shortcut" : "Desktop shortcuts")
            StatCard(
                symbol: "bolt.fill", tint: .orange, value: stats.total,
                label: stats.total == 1 ? "Switch" : "Switches")
        }
    }

    /// The apps you jump to most — a friendly, local usage insight.
    private func mostSwitched(
        _ top: [(bundleId: String, name: String, icon: NSImage?, count: Int)]
    ) -> some View {
        let max = top.first?.count ?? 1
        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack {
                Text("Most switched").font(.headline)
                Spacer()
                Button("Reset") { stats.reset() }
                    .buttonStyle(.borderless).font(.caption)
            }
            ForEach(top, id: \.bundleId) { app in
                HStack(spacing: DesignSystem.Spacing.md) {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "app.dashed").frame(width: 22, height: 22)
                    }
                    Text(app.name).lineLimit(1)
                    Spacer(minLength: DesignSystem.Spacing.md)
                    Capsule().fill(Color.accentColor.gradient)
                        .frame(width: 60 * CGFloat(app.count) / CGFloat(max), height: 6)
                    Text("\(app.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func openAccessibilitySettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A compact count card for the Home overview: a colored icon chip, a big number, and a caption.
struct StatCard: View {

    let symbol: String
    let tint: Color
    let value: Int
    let label: String

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.lg) {
            AccentTile(symbol: symbol, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(value)")
                    .font(.title.weight(.bold).monospacedDigit())
                    // Scale a large count (e.g. a heavy user's total switches) down rather than clip it
                    // at the narrow window; a single integer token never wraps, so this only engages on
                    // overflow. Pairs with the label's own lineLimit/minimumScaleFactor below.
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // Keep the label on ONE line: without this it wraps to two lines as the window
                    // narrows, which grew the card's height (and shrank it again on widening) — so the
                    // three cards visibly changed height on resize. Scale down slightly rather than
                    // truncate at the narrowest widths.
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}
