import SwiftUI

/// The Desktops tab: bind a shortcut to a desktop or fullscreen app by its left-to-right Mission
/// Control position (1 = leftmost). Every row is grounded in the desktops that ACTUALLY exist right
/// now (via `SpaceManager.orderedSpaces()`), shows which one is current, and lets you attach a
/// shortcut inline.
///
/// Structured to mirror the Applications tab (`List` + trailing `Divider` + footer bar; inline
/// enable-toggle + trash; a compact shortcut badge that expands to a recorder only for the row being
/// edited) so the two tabs teach one mental model. The shortcut is shown EXACTLY ONCE per desktop —
/// the top strip is a read-only spatial map (position + current only), the list holds the editable
/// shortcut. Multi-display setups are grouped by display. Purely reads the window-server topology and
/// edits config — it never focuses or mutates a window, so it can't hit the focus-self crash class.
struct SpacesSettingsView: View {

    @ObservedObject var settings: SettingsStore
    /// Flipped by the pane header's "Refresh" button (the window has no toolbar); re-reads desktops.
    @Binding var refreshRequested: Bool

    /// The live, left-to-right ordered desktops, refreshed when the tab appears (desktops change
    /// outside the app, so we re-read rather than assume a fixed count).
    @State private var liveSpaces: [SpaceManager.SpaceInfo] = []

    /// The binding pending delete confirmation (nil = no dialog). Deletion has no undo, so both
    /// trash buttons route through the same confirmationDialog the Applications pane uses — the two
    /// list panes teach one mental model.
    @State private var deletionTarget: SpaceDeletionTarget?

    var body: some View {
        Group {
            if liveSpaces.isEmpty && settings.config.spaces.isEmpty {
                emptyState
            } else {
                SettingsListScaffold {
                    list
                } footer: {
                    footerContent
                }
            }
        }
        // "Refresh" lives in the in-content `PaneHeader`; it flips `refreshRequested`.
        .onChange(of: refreshRequested) {
            if refreshRequested {
                refresh()
                refreshRequested = false
            }
        }
        .onAppear { refresh() }
        // Keep the list live: re-read the desktop topology when the active Space changes or the app
        // is re-activated (e.g. the user added/removed a desktop in Mission Control and came back).
        // NOTE: activeSpaceDidChange is only on NSWorkspace's OWN notification center.
        // A plain desktop add/remove shows in the window-server topology immediately, but ENTERING full
        // screen creates its new Space via an animated transition that CGSCopyManagedDisplaySpaces only
        // reflects once the animation settles — the notification fires FIRST, so an immediate read alone
        // can miss the just-created fullscreen Space. Read now (instant changes) and once more after the
        // transition window, so a new fullscreen Space appears even if Settings stayed foregrounded (e.g.
        // on another display) and no later trigger fires.
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.activeSpaceDidChangeNotification)
        ) { _ in
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { refresh() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in refresh() }
        // The deterministic "the user is looking at this list now" trigger: re-read when the Settings
        // window comes to the foreground (becomes key). By then any fullscreen transition has long
        // settled, so this reliably cures a stale list on the common return path — where an accessory
        // app's didBecomeActive may not re-fire and no back Space-change re-fires activeSpaceDidChange.
        // Fires for any window becoming key (harmless: refresh() is a cheap off-main read).
        .onReceive(
            NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
        ) { _ in refresh() }
        .confirmationDialog(
            "Delete this shortcut?",
            isPresented: Binding(
                get: { deletionTarget != nil },
                set: { if !$0 { deletionTarget = nil } }
            ),
            presenting: deletionTarget
        ) { target in
            Button("Delete “\(target.name)”", role: .destructive) {
                settings.removeSpaceBinding(forPosition: target.position)
                deletionTarget = nil
            }
            Button("Cancel", role: .cancel) { deletionTarget = nil }
        } message: { target in
            Text("The shortcut binding for “\(target.name)” will be removed.")
        }
    }

    // MARK: - Spatial overview

    /// A slim, read-only, left-to-right strip — a miniature Mission Control that conveys "position 1 =
    /// leftmost" at a glance, grouped by display so a multi-monitor layout reads correctly. Shows only
    /// the position, the app/desktop icon, and an accent ring on the current desktop; the shortcut
    /// lives in the list below (shown once), so there is no duplication.
    private var mapHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(spacesByDisplay, id: \.displayIndex) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            if spacesByDisplay.count > 1 {
                                Text("Display \(group.displayIndex + 1)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 6) {
                                ForEach(group.spaces) { MiniTile(info: $0) }
                            }
                        }
                    }
                }
            }
        }
        // Only VERTICAL padding: the enclosing LazyVStack already applies `.padding(.horizontal, page)`,
        // so the map tiles' leading edge lines up with the rows below (all-edge `.padding(12)` here would
        // indent the strip ~12pt past the rows).
        .padding(.vertical, 12)
    }

    // MARK: - List

    // A ScrollView + LazyVStack (the same construction as AppearanceSettingsView / the Shortcuts pane)
    // rather than a `List`: a List's scroll/hit area is its frame, so it can't be both capped AND
    // gutter-scrollable. Here the ScrollView keeps its scroll area full-width under the detail column's
    // `.safeAreaPadding(.horizontal,)` while insetting only its content. The `List` Sections become
    // inline `sectionHeader`s + `Divider`s; the read-only map strip is now the first (scrolling) item.
    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !liveSpaces.isEmpty {
                    mapHeader
                    Divider()
                }

                if liveSpaces.isEmpty {
                    // Degraded read: we have saved bindings but the window-server read came back empty (a
                    // transient/ungranted read). Reassure the user their shortcuts are intact rather than
                    // rendering an empty list or — worse — flagging every binding as orphaned.
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                        Label(
                            "Couldn't read your desktops just now. Your saved shortcuts are still active — click Refresh or reopen this tab to see them.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        // App button family (this recovery button is outside a SettingsCard, so it
                        // doesn't inherit the card's baked style and would otherwise be system-default).
                        Button("Refresh") { refresh() }
                            .buttonStyle(.secondaryAccent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, DesignSystem.Spacing.sm)
                } else {
                    ForEach(spacesByDisplay, id: \.displayIndex) { group in
                        sectionHeader(spacesByDisplay.count > 1 ? "Display \(group.displayIndex + 1)" : "Desktops")
                        ForEach(group.spaces) { space in
                            desktopRow(space)
                            if space.id != group.spaces.last?.id { Divider() }
                        }
                    }
                }

                if !stalePositions.isEmpty {
                    sectionHeader("Unavailable positions")
                    ForEach(stalePositions, id: \.self) { position in
                        staleRow(position)
                        if position != stalePositions.last { Divider() }
                    }
                    Text("These bindings point to desktops that don't exist right now. Create the desktops in Mission Control, or remove the bindings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, DesignSystem.Spacing.xs)
                }
            }
            .padding(.horizontal, DesignSystem.Spacing.page)
            .padding(.vertical, DesignSystem.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.gradientSwitch)  // keep the per-row enable control a switch (List defaults to a checkbox)
    }

    /// A grouped-list-style section header for the `LazyVStack` (replacing the `List` Section headers):
    /// small, semibold, secondary, left-aligned, with rhythm above and below.
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, DesignSystem.Spacing.md)
            .padding(.bottom, DesignSystem.Spacing.xs)
    }

    // MARK: - Rows

    @ViewBuilder
    private func desktopRow(_ info: SpaceManager.SpaceInfo) -> some View {
        let bound = settings.spaceBinding(forPosition: info.position) != nil
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                positionBadge(info.position, isCurrent: info.isCurrent)

                icon(for: info)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: info))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if info.isCurrent {
                        Text("Current")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                shortcutControl(for: info.position)

                // Inline enable-toggle + clear-button, matching the Applications tab exactly (rather
                // than the old hidden ellipsis menu). They appear only once a shortcut is bound.
                if bound {
                    Toggle("", isOn: enabledBinding(info.position))
                        .labelsHidden()
                        .controlSize(.small)  // match the Applications pane's inline switch size
                        .help("Enable or disable this shortcut")
                        .accessibilityLabel("Enable shortcut for \(title(for: info))")

                    Button(role: .destructive) {
                        deletionTarget = SpaceDeletionTarget(position: info.position, name: title(for: info))
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Clear shortcut")
                    // Icon-only control: `.help` is a tooltip, not a VoiceOver label, so name the target.
                    .accessibilityLabel("Clear shortcut for \(title(for: info))")
                }
            }

            if let conflict = conflict(info.position) {
                Label(conflict, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    /// The single shortcut control for a row — the shared `InlineShortcutEditor`, identical to the
    /// Shortcuts tab: separated `KeyCapView` caps at rest, one click to record in place, a "Set
    /// Shortcut" link when empty. The editor owns its own recording state, so the tab keeps none.
    @ViewBuilder
    private func shortcutControl(for position: Int) -> some View {
        InlineShortcutEditor(
            tokens: shortcutBinding(position),
            isEnabled: settings.spaceBinding(forPosition: position)?.enabled ?? true)
    }

    /// Row leading icon: the real app icon for a fullscreen Space, else a desktop/window glyph.
    @ViewBuilder
    private func icon(for info: SpaceManager.SpaceInfo) -> some View {
        if info.isFullscreen, let bundleId = info.bundleId,
            let nsImage = AppIconProvider.icon(forBundleId: bundleId)
        {
            Image(nsImage: nsImage).resizable().frame(width: 24, height: 24)
        } else {
            Image(systemName: info.isFullscreen ? "macwindow" : "display")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
    }

    /// Row title: the fullscreen app's real name when resolvable, else a generic label.
    private func title(for info: SpaceManager.SpaceInfo) -> String {
        if info.isFullscreen { return info.appName ?? "Fullscreen app" }
        return "Desktop \(info.position)"
    }

    @ViewBuilder
    private func staleRow(_ position: Int) -> some View {
        HStack(spacing: 12) {
            positionBadge(position, isCurrent: false)

            VStack(alignment: .leading, spacing: 2) {
                Text("Desktop \(position)")
                Text("No such desktop right now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if let binding = settings.spaceBinding(forPosition: position) {
                KeyCapView(tokens: binding.shortcut, isEnabled: binding.enabled)
            }

            Button(role: .destructive) {
                deletionTarget = SpaceDeletionTarget(position: position, name: "Desktop \(position)")
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove this orphaned binding")
            .accessibilityLabel("Remove orphaned binding for Desktop \(position)")
        }
        .padding(.vertical, 4)
    }

    // MARK: - Footer

    /// The scaffold provides the surrounding padding + divider; this is just the row content: a live
    /// desktop count on the left and the "Use ⌃⌘1–9" default offer on the right when it's worthwhile.
    private var footerContent: some View {
        HStack {
            Text(liveCountFooter)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if canOfferDefaults {
                Button("Use ⌃⌘1–9") { settings.applyDefaultSpaceShortcuts(upTo: liveSpaces.count) }
                    .buttonStyle(.secondaryAccent)  // app button family; secondary/footer tier
                    .controlSize(.small)
                    .help("Bind Ctrl+Cmd+1 through 9 to the first nine desktops")
            }
        }
    }

    private var emptyState: some View {
        SettingsEmptyState(
            symbol: "rectangle.split.3x1",
            title: "Can’t read your desktops yet",
            message: "Grant Accessibility permission so Hither can list your desktops and fullscreen apps, then reopen this tab.",
            tint: .purple
        ) {
            // The sole call-to-action of a full empty state → primary style (matches the Applications
            // pane's empty-state CTA), not the secondary/footer tier used for the offers above.
            Button("Refresh") { refresh() }
                .buttonStyle(.primaryGradient)
        }
    }

    // MARK: - Small views

    private func positionBadge(_ position: Int, isCurrent: Bool) -> some View {
        Text("\(position)")
            .font(.body.monospacedDigit().weight(.medium))
            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
            .frame(width: 26, height: 24)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm, style: .continuous)
                    .fill(isCurrent ? DesignSystem.Colors.accentFill : DesignSystem.Colors.fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm, style: .continuous)
                    .strokeBorder(isCurrent ? Color.accentColor : Color.clear, lineWidth: 1)
            )
            .help(isCurrent ? "Current desktop" : "Desktop \(position)")
    }

    // MARK: - Derived state

    /// Live desktops grouped by their display, in left-to-right display order, so the map and the list
    /// both render one section per monitor on a multi-display setup (and a single "Desktops" section
    /// otherwise).
    private var spacesByDisplay: [(displayIndex: Int, spaces: [SpaceManager.SpaceInfo])] {
        Dictionary(grouping: liveSpaces, by: \.displayIndex)
            .map { (displayIndex: $0.key, spaces: $0.value.sorted { $0.position < $1.position }) }
            .sorted { $0.displayIndex < $1.displayIndex }
    }

    private var liveCountFooter: String {
        let n = liveSpaces.count
        if n == 0 { return "" }
        return n == 1
            ? "1 desktop right now. Create more in Mission Control to bind them."
            : "\(n) desktops right now."
    }

    /// Bound positions that no longer correspond to a live desktop (orphaned config). Computed ONLY
    /// when we have a live desktop read: if the window-server read yielded nothing (Accessibility not
    /// granted, or a transient failed read), we must NOT reclassify every real binding as "orphaned" —
    /// that would present the user's entire working config as garbage to delete (the degraded-read
    /// banner in `list` covers that case instead).
    private var stalePositions: [Int] {
        guard !liveSpaces.isEmpty else { return [] }
        let live = liveSpaces.count
        return Array(Set(settings.config.spaces.map(\.position).filter { $0 > live })).sorted()
    }

    /// Whether the "Use ⌃⌘1–9" default offer is worthwhile: at least one live desktop within the
    /// first nine still lacks a binding.
    private var canOfferDefaults: Bool {
        let bindable = min(9, liveSpaces.count)
        guard bindable >= 1 else { return false }
        let bound = Set(settings.config.spaces.map(\.position))
        return (1...bindable).contains { !bound.contains($0) }
    }

    private func refresh() {
        // `orderedSpaces()` issues synchronous window-server IPC; keep it off the main thread (per this
        // file's own guidance) so a busy WindowServer can't micro-hang the Settings window. Assign the
        // result back on main. Lighter than the switch path — no brute-force — and it never focuses or
        // mutates a window, so it stays clear of the focus-self crash class.
        DispatchQueue.global(qos: .userInitiated).async {
            let spaces = SpaceManager.orderedSpaces()
            DispatchQueue.main.async { self.liveSpaces = spaces }
        }
    }

    // MARK: - Bindings & conflicts

    private func shortcutBinding(_ position: Int) -> Binding<[String]> {
        Binding(
            get: { settings.spaceBinding(forPosition: position)?.shortcut ?? [] },
            set: { settings.setSpaceShortcut($0, forPosition: position) }
        )
    }

    private func enabledBinding(_ position: Int) -> Binding<Bool> {
        Binding(
            get: { settings.spaceBinding(forPosition: position)?.enabled ?? true },
            set: { settings.setSpaceEnabled($0, forPosition: position) }
        )
    }

    private func conflict(_ position: Int) -> String? {
        guard let tokens = settings.spaceBinding(forPosition: position)?.shortcut, !tokens.isEmpty,
            let name = settings.conflictingBinding(for: tokens, ignoringPosition: position)
        else { return nil }
        return "Also used by “\(name)”."
    }

}

/// What the delete confirmation is about: the config position to remove plus the row's display name
/// (captured at click time, so the dialog wording stays right even if the topology refreshes under it).
private struct SpaceDeletionTarget {
    let position: Int
    let name: String
}

/// One tile in the read-only spatial desktop map: a screen-shaped thumbnail with the position number,
/// the fullscreen app's icon (or a desktop glyph), and an accent ring for the current desktop. Carries
/// NO shortcut — that is shown once, in the list row — so the map complements rather than duplicates
/// it. Purely presentational: it renders topology `SpacesSettingsView` already read.
private struct MiniTile: View {

    let info: SpaceManager.SpaceInfo

    var body: some View {
        RoundedRectangle(cornerRadius: DesignSystem.Radius.md, style: .continuous)
            .fill(DesignSystem.Colors.fill)
            .frame(width: 62, height: 40)
            .overlay(alignment: .topLeading) {
                Text("\(info.position)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(info.isCurrent ? Color.accentColor : .secondary)
                    .padding(3)
            }
            .overlay { icon }
            .overlay {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md, style: .continuous)
                    .strokeBorder(
                        info.isCurrent ? Color.accentColor : DesignSystem.Colors.hairline,
                        lineWidth: info.isCurrent ? 2 : 1)
            }
            .help(tileHelp)
    }

    @ViewBuilder
    private var icon: some View {
        if info.isFullscreen, let bundleId = info.bundleId,
            let nsImage = AppIconProvider.icon(forBundleId: bundleId)
        {
            Image(nsImage: nsImage).resizable().frame(width: 22, height: 22)
        } else {
            Image(systemName: info.isFullscreen ? "macwindow" : "menubar.dock.rectangle")
                .font(.body)
                .foregroundStyle(.tertiary)
        }
    }

    private var tileHelp: String {
        let name = info.isFullscreen ? (info.appName ?? "Full Screen") : "Desktop \(info.position)"
        return info.isCurrent ? "\(name) (current)" : name
    }
}
