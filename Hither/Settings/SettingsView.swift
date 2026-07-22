import SwiftUI

/// The root of the settings window: a grouped source-list sidebar over the shared `SettingsStore`.
///
/// The layout is a plain `HStack`: a fixed-width (224pt) grouped source-list sidebar + a static
/// `Divider` + the detail column — deliberately NOT a `NavigationSplitView`, so the sidebar is
/// structurally non-collapsible (no split divider to drag it to zero) and there are no split-view
/// sizing/toggle/style modifiers. The visible per-pane title is rendered by `PaneHeader` in the content,
/// NOT via `navigationTitle`, because on macOS 26 a detail-column navigation title becomes a
/// scroll-driven large title that resizes on scroll and pane switches. The sidebar is grouped so the two
/// switching surfaces (the app-switcher HUD and Search Switcher) each own their behavior AND appearance.
struct SettingsView: View {

    /// A settings destination.
    private enum Pane: String, CaseIterable, Identifiable {
        case home, general
        case switcherBehavior, shortcuts, switcherAppearance
        case desktops
        case searchSwitchBehavior, searchSwitchAppearance
        case help, support
        var id: Self { self }

        var title: String {
            switch self {
            case .home: return "Home"
            case .general: return "General"
            case .switcherBehavior: return "Behavior"
            case .shortcuts: return "Shortcuts"
            case .switcherAppearance: return "Appearance"
            case .desktops: return "Desktops"
            case .searchSwitchBehavior: return "Behavior"
            case .searchSwitchAppearance: return "Appearance"
            case .help: return "Help"
            case .support: return "About"
            }
        }

        /// The filled glyph shown in the colored `AccentTile`. Every pane has a DISTINCT symbol, and each
        /// switching surface leads with its own identity glyph (App Switcher → a window, Desktop Switcher
        /// → the split row, Search Switcher → the magnifier), so the three surfaces are told apart by
        /// shape as well as by their per-surface tint.
        var symbol: String {
            switch self {
            case .home: return "house.fill"
            case .general: return "gearshape.fill"
            case .switcherBehavior: return "macwindow.on.rectangle"
            case .shortcuts: return "keyboard.fill"
            case .switcherAppearance: return "paintpalette.fill"
            case .desktops: return "rectangle.split.3x1.fill"
            case .searchSwitchBehavior: return "magnifyingglass"
            case .searchSwitchAppearance: return "paintbrush.fill"
            case .help: return "questionmark.circle.fill"
            case .support: return "info.circle.fill"
            }
        }

        /// The pane's decorative accent — chrome only (sidebar tile, header tile), never controls.
        /// Each surface has ONE tint reused across its panes, so tint = surface identity.
        var tint: Color {
            switch self {
            case .home: return .accentColor
            case .general: return Color(nsColor: .systemGray)
            case .switcherBehavior, .shortcuts, .switcherAppearance: return .blue
            case .desktops: return .purple
            case .searchSwitchBehavior, .searchSwitchAppearance: return .teal
            case .help: return .green
            case .support: return .pink
            }
        }

        var subtitle: String {
            switch self {
            case .home: return "Your switcher at a glance."
            case .general: return "Config file, launch at login, and updates."
            case .switcherBehavior: return "How the switcher resolves, animates, and where it appears."
            case .shortcuts: return "Bind a keyboard shortcut to jump straight to an app."
            case .switcherAppearance: return "Theme, size, and transparency of the switcher overlay."
            case .desktops: return "Jump to a desktop or fullscreen app by its left-to-right position (1 = leftmost)."
            case .searchSwitchBehavior: return "Search every window across all apps and jump to it."
            case .searchSwitchAppearance: return "Theme, size, and transparency of the Search Switcher palette."
            case .help: return "How shortcuts work and how to build them."
            case .support: return "Report a bug, request a feature, or support development."
            }
        }
    }

    /// The sidebar layout: grouped so each switching surface owns its Behavior + Appearance
    /// symmetrically (App Switcher also has its Shortcuts bindings list).
    private struct Group: Identifiable {
        let header: String?
        let panes: [Pane]
        var id: String { header ?? panes.first?.rawValue ?? "" }
    }
    private static let groups: [Group] = [
        Group(header: nil, panes: [.home, .general]),
        Group(header: "App Switcher", panes: [.switcherBehavior, .shortcuts, .switcherAppearance]),
        Group(header: "Desktop Switcher", panes: [.desktops]),
        Group(header: "Search Switcher", panes: [.searchSwitchBehavior, .searchSwitchAppearance]),
        Group(header: "Help & About", panes: [.help, .support]),
    ]

    @ObservedObject private var settings = SettingsStore.shared
    @State private var selection: Pane? = .home
    @State private var addAppRequested = false
    @State private var refreshSpacesRequested = false

    var body: some View {
        // A plain HStack instead of NavigationSplitView: a fixed-width source-list sidebar + a static
        // Divider (NOT a drag handle) + the detail column. This makes the sidebar structurally
        // non-collapsible — there's no split divider to drag it to zero — and drops the split-view
        // sizing/toggle/style modifiers. A `List(selection:)` drives the detail pane exactly as before.
        HStack(spacing: 0) {
            List(selection: $selection) {
                // App identity at the top of the sidebar: the shared brand mark + name + version. Placed
                // as the first (non-selectable, no `.tag`) row so it inherits the List's existing 28pt
                // traffic-light top inset and titlebar-bleed handling untouched — sitting cleanly below
                // the traffic lights without restructuring that load-bearing layout.
                brandHeader
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 10, trailing: 4))
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                ForEach(Self.groups) { group in
                    Section {
                        ForEach(group.panes) { pane in
                            HStack(spacing: DesignSystem.Spacing.md) {
                                AccentTile(symbol: pane.symbol, tint: pane.tint, size: 20)
                                Text(pane.title)
                            }
                            .padding(.vertical, DesignSystem.Spacing.xs)
                            .tag(pane)
                        }
                    } header: {
                        if let h = group.header { Text(h) }
                    }
                }
            }
            .listStyle(.sidebar)
            // Reserve the titlebar band as the sidebar List's OWN top inset so the first row clears the
            // traffic-light buttons, then bleed the whole column (material included) up under the
            // transparent titlebar (see SettingsWindowController) so there's no seam. ORDER IS
            // LOAD-BEARING — do not flip these two:
            //   1. `.safeAreaInset` FIRST (inner): injects a real 28pt spacer resolved on the FIRST layout
            //      pass, insetting the scrollable rows. (The old `.contentMargins(.top,…)` wrote a deferred
            //      NSScrollView inset that was 0 on frame 0, so rows overlapped the traffic lights until a
            //      pane was clicked.) Same scroll-view + safeAreaInset pattern as AppearanceSettingsView:128.
            //   2. `.ignoresSafeArea` SECOND (outer): cancels only the window's titlebar safe area, moving
            //      the List's frame + vibrant material to y=0 (material bleeds, no seam) while the inner
            //      safeAreaInset keeps the rows below the traffic lights. If these were flipped the List
            //      would escape the inset region and the rows would ride back up (the original bug).
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 28) }
            .ignoresSafeArea(.container, edges: .top)
            .frame(width: 224)

            Divider()

            detailColumn
        }
        .frame(minWidth: 720, idealWidth: 780, minHeight: 500, idealHeight: 600)
    }

    /// The app-identity block at the top of the sidebar: the shared `BrandTile` (nested-windows glyph on
    /// the app-icon gradient — matching the menu-bar icon, the menu dropdown, and onboarding), the app
    /// name, and the version. One consistent brand mark across every surface.
    private var brandHeader: some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            BrandTile(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hither")
                    .font(.system(size: 14, weight: .semibold))
                Text("v\(appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hither, version \(appVersion)")
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// The detail column: the pane header + body. Content is centered at a readable cap while the
    /// scrollable body spans the FULL width (so scrolling works over the side gutters). Read-only
    /// GeometryReader → static frames, so crash-safe.
    private var detailColumn: some View {
        let pane = selection ?? .home
        return GeometryReader { proxy in
            let available = proxy.size.width
            let cap = DesignSystem.Layout.paneCap(for: available)
            let inset = max(0, (available - cap) / 2)
            VStack(spacing: 0) {
                header(for: pane)
                    .frame(maxWidth: cap)
                    .frame(maxWidth: .infinity)
                detail(for: pane)
                    // One uniform inset for every pane. It lands on the pane's top-level ScrollView, so
                    // the scroll/hit area stays FULL-WIDTH (scroll/trackpad works over the side gutters)
                    // while the content is capped and centered at the same ~82% width as every other
                    // pane. Same mechanism the Appearance pane uses.
                    .safeAreaPadding(.horizontal, inset)
            }
            .frame(width: available, height: proxy.size.height, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The pane header, with a right-aligned primary action for the panes that have one.
    @ViewBuilder
    private func header(for pane: Pane) -> some View {
        switch pane {
        case .shortcuts:
            PaneHeader(symbol: pane.symbol, tint: pane.tint, title: pane.title, subtitle: pane.subtitle) {
                if !settings.sortedApplications.isEmpty {
                    Button {
                        addAppRequested = true
                    } label: {
                        Label("Add Shortcut", systemImage: "plus")
                    }
                    .help("Add an application shortcut")
                }
            }
        case .desktops:
            PaneHeader(symbol: pane.symbol, tint: pane.tint, title: pane.title, subtitle: pane.subtitle) {
                Button {
                    refreshSpacesRequested = true
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Re-read your current desktops")
            }
        default:
            PaneHeader(symbol: pane.symbol, tint: pane.tint, title: pane.title, subtitle: pane.subtitle)
        }
    }

    @ViewBuilder
    private func detail(for pane: Pane) -> some View {
        switch pane {
        case .home: HomeView(settings: settings, goToShortcuts: { selection = .shortcuts })
        case .general: GeneralSettingsView(settings: settings)
        case .switcherBehavior: AppSwitcherBehaviorView(settings: settings)
        case .shortcuts:
            ApplicationsSettingsView(settings: settings, addRequested: $addAppRequested)
        case .switcherAppearance:
            AppearanceSettingsView(settings: settings, appearanceKeyPath: \.options.appearance, surface: .switcher)
        case .desktops:
            SpacesSettingsView(settings: settings, refreshRequested: $refreshSpacesRequested)
        case .searchSwitchBehavior: SearchSwitchSettingsView(settings: settings)
        case .searchSwitchAppearance:
            AppearanceSettingsView(settings: settings, appearanceKeyPath: \.palette.appearance, surface: .searchSwitch)
        case .help: HelpView(settings: settings)
        case .support: SupportSettingsView()
        }
    }

}
