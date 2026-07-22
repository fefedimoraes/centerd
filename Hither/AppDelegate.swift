import Cocoa
import SwiftUI
import os

/// Owns every service and the agent lifecycle: installs the status-bar item, wires the config
/// store to the shortcut tap, drives the first-run onboarding + permission flow, and arms the tap
/// as soon as the required permissions are granted (no relaunch needed).
///
/// Explicitly `@MainActor` so the app builds on toolchains that do not default to main-actor
/// isolation (e.g. older Xcode on CI), where the lazy services below would otherwise be
/// nonisolated and unable to construct the main-actor-isolated `SwitcherController`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let workspace: Workspace = SystemWorkspace()
    private let accessibility: Accessibility = SystemAccessibility()
    private let permissions: Permissions = SystemPermissions()
    private lazy var windowFinder: WindowFinder = SystemWindowFinder(accessibility: accessibility)
    private let settings = SettingsStore.shared
    private var configStore: ConfigStore { settings.configStore }
    private lazy var controller = SwitcherController(
        workspace: workspace, windowFinder: windowFinder, configStore: configStore)
    private lazy var tap: ShortcutTap = SystemShortcutTap(delegate: controller)

    private let onboarding = OnboardingController()
    private let settingsWindow = SettingsWindowController()
    private let updater = UpdateChecker.shared
    private var updateTimer: Timer?
    /// True while an update NSAlert is on screen, so concurrent checks (double menu click, or the daily
    /// timer firing during a manual check) can't stack a second modal.
    private var isPresentingUpdateAlert = false
    private var whatsNewWindow: NSWindow?

    private var statusItem: NSStatusItem?
    private var pollTimer: Timer?
    /// The interval the current poll timer was created with, so `reschedulePermissionPolling` only
    /// tears the timer down when the desired cadence actually changes.
    private var pollInterval: TimeInterval = 0
    private var tapWatchdog: Timer?
    private var tapArmed = false
    private var lastRenderedState: MenuRenderState?
    /// Permissions whose system prompt we've already triggered this run — macOS shows the
    /// `AXIsProcessTrustedWithOptions` prompt at most once per app, ever, so repeat "Grant…" clicks
    /// must deep-link to System Settings instead of silently doing nothing.
    private var promptedPermissions = Set<Permission>()
    /// The launch-at-login state last handed to `LaunchAtLogin`, so `applyConfig` only touches
    /// `SMAppService` when the option actually changed (not on every unrelated config edit).
    private var lastAppliedLaunchAtLogin: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        wireOnboarding()
        setupStatusItem()

        // SettingsStore has already created (if missing), loaded, and begun watching the config on
        // init; we just apply the current config and re-apply on any subsequent change.
        settings.onConfigChanged = { [weak self] config in self?.applyConfig(config) }
        applyConfig(settings.config)

        armTapIfPermitted()
        controller.onSpaceSwitchFinished = { [weak self] in self?.tap.ensureEnabled() }
        if !permissions.allGranted {
            showOnboarding()
        }
        startPermissionPolling()
        startUpdateChecking()
        presentWhatsNewIfUpdated()
    }

    /// Re-launching an already-running instance opens Settings (the Ice convention): the FIRST launch
    /// just installs the menu-bar item — `applicationDidFinishLaunching` runs and this does NOT fire — so
    /// there's no unwanted window on first open; but a second `open` (Finder/Dock/Spotlight/`open -a`,
    /// which macOS routes to the live instance for an `LSUIElement` app rather than spawning a copy) has
    /// nowhere to go by default, so we surface Settings. When permissions aren't granted yet, onboarding
    /// is the more useful surface — mirror what the menu-bar "Grant Permissions…"/relaunch would do.
    /// Returning `true` tells AppKit we handled the reopen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if permissions.allGranted {
            showSettingsWindow()
        } else {
            showOnboarding()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        tapWatchdog?.invalidate()
        updateTimer?.invalidate()
        tap.stop()
        settings.stopWatching()
    }

    // MARK: - Updates

    /// Checks for a newer release on launch and once a day (when enabled). Silent checks never show a
    /// modal or steal focus — they surface passively as an "Update Available…" item in the status menu
    /// (via `updateStatusItem`) unless the user skipped that version. A user-initiated check (menu)
    /// always reports modally, skip or not.
    private func startUpdateChecking() {
        // Idempotent: also gate on `updateTimer == nil` so calling this from `applyConfig` (to catch
        // the option being enabled at runtime) never starts a second check/timer.
        guard settings.config.options.checkForUpdates, updateTimer == nil else { return }
        Task {
            await updater.check()
            updateStatusItem()
        }
        let timer = Timer(timeInterval: 86_400, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.config.options.checkForUpdates else { return }
                Task {
                    await self.updater.check()
                    self.updateStatusItem()
                }
            }
        }
        timer.tolerance = 8_640  // 10% — the daily check has no reason to wake the machine precisely
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    @objc private func checkForUpdates() {
        Task {
            await updater.check()
            presentUpdateResult()
            updateStatusItem()
        }
    }

    /// Opens the latest release's page — the action behind the passive "Update Available…" menu item.
    @objc private func openLatestRelease() {
        NSWorkspace.shared.open(updater.latestURL)
    }

    /// Reports the result of a USER-INITIATED check modally. Silent checks never come here — they
    /// only refresh the passive menu item / tooltip via `updateStatusItem`.
    private func presentUpdateResult() {
        // Never stack a second modal (double menu click while one is already up).
        guard !isPresentingUpdateAlert else { return }
        switch updater.state {
        case .idle, .checking:
            return  // nothing to show
        default:
            break
        }

        isPresentingUpdateAlert = true
        defer { isPresentingUpdateAlert = false }

        NSApp.activate(ignoringOtherApps: true)
        switch updater.state {
        case .available(let version):
            let alert = NSAlert()
            alert.messageText = "Hither \(version) is available"
            alert.informativeText =
                "You're on \(appVersion). Update with Homebrew or download the latest release."
            alert.addButton(withTitle: "View Release")
            alert.addButton(withTitle: "Copy brew Command")
            alert.addButton(withTitle: "Skip This Version")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSWorkspace.shared.open(updater.latestURL)
            case .alertSecondButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew upgrade --cask hither", forType: .string)
            default:
                // Mute the passive nag (menu item + tooltip) for this version; a newer release
                // clears the skip inside UpdateChecker.
                updater.skipVersion(version)
            }
        case .upToDate:
            let alert = NSAlert()
            alert.messageText = "You're up to date"
            alert.informativeText = "Hither \(appVersion) is the latest version."
            alert.runModal()
        case .failed(let message):
            let alert = NSAlert()
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
            alert.runModal()
        default:
            break
        }
    }

    // MARK: - What's New

    /// Shows the "What's New" sheet once after an update: compares the current
    /// `CFBundleShortVersionString` against the last version we showed it for, and only presents when
    /// the version increased AND the changelog actually documents it. First-ever launch just records
    /// the current version — a brand-new user has nothing "new" to catch up on.
    private func presentWhatsNewIfUpdated() {
        LegacyDefaults.migrateIfNeeded()  // carry over the pre-rebrand "centerd.*" key
        let key = "hither.lastShownWhatsNewVersion"
        let current = appVersion
        // No recorded version usually means a brand-new user — but released centerd builds never
        // wrote UserDefaults at all, so an upgrader looks identical here. A leftover
        // ~/.config/centerd/config.json is the one durable trace a pre-rebrand install left
        // behind; treat its presence as an upgrade from before any recorded version so the
        // rebrand notes (identity change, Accessibility re-grant) actually show.
        let lastShown =
            UserDefaults.standard.string(forKey: key) ?? (hasLegacyCenterdConfig ? "0" : nil)
        guard let lastShown else {
            UserDefaults.standard.set(current, forKey: key)
            return
        }
        // Only show when the changelog's TOP entry documents the version we just launched — a stale
        // changelog would otherwise headline an older release as "new".
        guard UpdateChecker.isNewer(current, than: lastShown),
            Changelog.latest?.version == current
        else { return }
        UserDefaults.standard.set(current, forKey: key)

        // Delay past the launch dust (onboarding, status item), and order front WITHOUT
        // `activate(ignoringOtherApps:)` — an update notice must not yank focus from whatever the
        // user is doing; it's fine for it to sit behind until they come to it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.showWhatsNewWindow()
        }
    }

    /// Whether a pre-rebrand centerd install left its config file behind (the config migration
    /// copies it and never deletes the original, so this stays true for upgraders).
    private var hasLegacyCenterdConfig: Bool {
        let legacyConfig = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("centerd", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
        return FileManager.default.fileExists(atPath: legacyConfig.path)
    }

    private func showWhatsNewWindow() {
        if whatsNewWindow == nil {
            // Same NSHostingView-in-a-plain-window pattern as onboarding (not
            // NSWindow(contentViewController:), whose content-size auto-negotiation can loop). The
            // hosting view is wrapped in a pinned container rather than set as `contentView` directly, so
            // its autoresizing-mask frame constraints can't fight SwiftUI's content constraints and
            // re-run the update-constraints pass to the "more passes than views" throw — the same
            // construction SwitcherPanel/PalettePanel use (they never hit this crash).
            let hosting = NSHostingView(
                rootView: WhatsNewView { [weak self] in self?.whatsNewWindow?.close() })
            hosting.translatesAutoresizingMaskIntoConstraints = false
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 460),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "What's New in Hither"
            window.isReleasedWhenClosed = false
            let container = NSView()
            container.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: container.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            window.contentView = container
            window.setContentSize(hosting.fittingSize)
            // Appear on the current Space, including over a fullscreen app (`.fullScreenAuxiliary`),
            // rather than forcing a Space switch — matching the Settings/onboarding windows.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.center()
            whatsNewWindow = window
        }
        NSApp.activate()  // plain cooperative activation — no ignoringOtherApps focus steal
        whatsNewWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Config

    /// Translates the current config into parsed shortcut bindings, hands them to the tap, and
    /// reconciles side effects (launch-at-login, status item).
    private func applyConfig(_ config: Config) {
        var shortcuts = [ParsedShortcut: ShortcutBinding]()
        for (displayName, appConfig) in config.applications {
            guard appConfig.enabled else { continue }
            guard let shortcut = ParsedShortcut(tokens: appConfig.shortcut) else {
                Log.config.error("invalid shortcut for \(displayName, privacy: .private): \(appConfig.shortcut, privacy: .public)")
                continue
            }
            shortcuts[shortcut] = ShortcutBinding(
                displayName: displayName,
                bundleId: appConfig.bundleId,
                shortcut: shortcut
            )
        }
        tap.update(shortcuts: shortcuts)

        var spaceShortcuts = [ParsedShortcut: Int]()
        for binding in config.spaces {
            guard binding.enabled else { continue }
            guard let shortcut = ParsedShortcut(tokens: binding.shortcut) else {
                Log.config.error("invalid shortcut for space \(binding.position): \(binding.shortcut, privacy: .public)")
                continue
            }
            spaceShortcuts[shortcut] = binding.position
        }
        tap.update(spaceShortcuts: spaceShortcuts)

        // Command palette hotkey (nil when disabled or unparseable).
        let paletteShortcut =
            config.palette.enabled ? ParsedShortcut(tokens: config.palette.shortcut) : nil
        tap.update(paletteShortcut: paletteShortcut)

        // Keep the live window registry tracking exactly the configured (enabled) apps. Seeding only
        // happens once the registry is started (after permissions are granted, in `armTapIfPermitted`).
        WindowRegistry.shared.setTrackedBundleIds(trackedBundleIds(config))

        // Touch SMAppService only when the option actually changed — re-registering on every config
        // edit is pointless churn and can re-surface the login-items approval UI.
        if lastAppliedLaunchAtLogin != config.options.launchAtLogin {
            LaunchAtLogin.setEnabled(config.options.launchAtLogin)
            lastAppliedLaunchAtLogin = config.options.launchAtLogin
        }
        updateStatusItem()

        // (Re)start automatic update checking if the option was just enabled. Idempotent via the
        // `updateTimer == nil` guard in startUpdateChecking(), so this is a no-op once running or off.
        startUpdateChecking()
    }

    /// The bundle ids of enabled application shortcuts — the apps whose windows the registry keeps live.
    private func trackedBundleIds(_ config: Config) -> Set<String> {
        Set(config.applications.values.filter { $0.enabled }.map { $0.bundleId })
    }

    // MARK: - Permissions & tap arming

    private func wireOnboarding() {
        // First click: `request` shows the Accessibility system prompt. But macOS shows that prompt
        // at most ONCE per app, ever — if the user dismissed it (or it already fired on a previous
        // grant flow), a repeat `request` is a silent no-op and "Grant…" dead-ends. So any click after
        // the first deep-links straight to the Accessibility pane in System Settings instead.
        onboarding.viewModel.onGrant = { [weak self] permission in
            guard let self else { return }
            if promptedPermissions.insert(permission).inserted {
                permissions.request(permission)
            } else {
                permissions.openSettings(for: permission)
            }
        }
        onboarding.viewModel.onOpenSettings = { [weak self] in self?.openSettings() }
        onboarding.viewModel.onClose = { [weak self] in self?.onboarding.close() }
    }

    /// Arms the event tap once both permissions are present. Idempotent — safe to call repeatedly
    /// as the permission poll observes the user granting access.
    private func armTapIfPermitted() {
        guard permissions.allGranted, !tapArmed else {
            updateStatusItem()
            return
        }
        tapArmed = tap.start()
        // Start the live window registry and seed it with the currently-configured apps, so the first
        // switch to an app already has real titles + a live element (replaces the old warm timer).
        WindowRegistry.shared.start()
        WindowRegistry.shared.setTrackedBundleIds(trackedBundleIds(settings.config))
        // First open of the Search Switcher otherwise pays a cold CGS/AX sweep + first SwiftUI layout;
        // prime both now that Accessibility is granted so that first open is smooth. Same for the
        // switcher HUD's first hotkey (first-hosting + macOS 26 glass shader warmup).
        controller.prewarmPalette()
        controller.prewarmHUD()
        if tapArmed { startTapWatchdog() }
        updateStatusItem()
    }

    /// A short-interval watchdog that re-enables the event tap if macOS disabled it. The
    /// kCGEventTapDisabledByUserInput notification from a synthetic Dock-swipe burst can arrive
    /// AFTER onSpaceSwitchFinished's re-enable, so relying on that hook or the 1.5s permission
    /// poll alone can leave an up-to-1.5s window where app shortcuts don't fire. 0.5s bounds it.
    private func startTapWatchdog() {
        guard tapWatchdog == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.tapArmed == true { self?.tap.ensureEnabled() } }
        }
        timer.tolerance = 0.05  // 10% — lets the kernel coalesce wakeups; recovery latency barely moves
        // Match the event tap's run-loop source (.commonModes) so recovery still fires while the
        // main loop is in a tracking/modal mode (menu open, panel up), not only in .default.
        RunLoop.main.add(timer, forMode: .common)
        tapWatchdog = timer
    }

    private func startPermissionPolling() {
        // The refresh reschedules the poll at its tail, so this one call both seeds the state and
        // installs the timer at the right cadence.
        refreshPermissionState()
    }

    /// The poll needs to be snappy (1.5s) only while we're waiting on the user to flip the
    /// Accessibility toggle — during onboarding or after a revocation. In steady state (granted and
    /// tap armed) it merely watches for revocation, so 5s is plenty and saves wakeups.
    private var desiredPollInterval: TimeInterval {
        (permissions.allGranted && tapArmed && !onboarding.isVisible) ? 5.0 : 1.5
    }

    /// (Re)creates the poll timer when the desired cadence changes; a same-interval call is a no-op.
    private func reschedulePermissionPolling() {
        let interval = desiredPollInterval
        guard pollTimer == nil || pollInterval != interval else { return }
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissionState() }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        pollInterval = interval
    }

    private func refreshPermissionState() {
        // Only assign when values actually change so the poll doesn't republish the onboarding
        // view (and rebuild the menu) every tick.
        let accessibility = permissions.isGranted(.accessibility)
        if onboarding.viewModel.accessibilityGranted != accessibility {
            onboarding.viewModel.accessibilityGranted = accessibility
        }

        // Accessibility was revoked at runtime (System Settings toggle, a TCC reset, or an OS update):
        // macOS tears down the event tap, and `ensureEnabled`'s recreate path nils our port. But
        // `tapArmed` is otherwise a one-way latch, so `armTapIfPermitted`'s `!tapArmed` guard would
        // block re-arming forever after a later re-grant — the tap would stay dead until a full
        // relaunch, breaking the "no relaunch needed" promise. Reset the latch (and the watchdog) on
        // loss so re-granting re-arms the tap in place.
        if !accessibility, tapArmed {
            tap.stop()
            tapArmed = false
            tapWatchdog?.invalidate()
            tapWatchdog = nil
        }

        armTapIfPermitted()

        // Watchdog: macOS disables our .defaultTap with kCGEventTapDisabledByUserInput when
        // SpaceManager posts synthetic Dock-swipes. The reactive re-enable in the tap callback can
        // race with a multi-second swipe burst, so re-verify and re-arm here every poll tick.
        if tapArmed {
            tap.ensureEnabled()
        }

        // Adapt the poll cadence to the state we just computed (fast while waiting on the user,
        // relaxed in steady state). No-op unless the desired interval changed.
        reschedulePermissionPolling()
    }

    // MARK: - Status item

    /// Captures everything the rendered menu-bar UI depends on, so the menu is rebuilt only when its
    /// visible content actually changes — not on every permission-poll tick (which would tear down an
    /// open menu) and not on config edits that don't affect the shown counts.
    private struct MenuRenderState: Equatable {
        var permitted: Bool
        var shortcutCount: Int
        /// Version string from a silent check when an update should surface passively (nil when up to
        /// date, unchecked, or the user skipped this version). Keyed here so the menu rebuilds when a
        /// check lands or the skip state changes.
        var availableUpdate: String?
    }

    /// The brand glyph shown in the menu bar: two nested rounded windows — a back window (outlined)
    /// with a front window (filled) brought forward, echoing the app icon's rounded-rect language and
    /// the product's core action ("bring the window you want to the front / come hither"). A thin gap is
    /// knocked out around the front window so the two read as distinct rather than merging. Drawn as a
    /// TEMPLATE image (pure alpha), so macOS recolors it for light/dark menu bars and selection like any
    /// native menu-bar icon.
    private static let brandImage: NSImage = {
        let size = NSSize(width: 18, height: 15)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Back window: a stroked rounded rect sitting behind and to the lower-left.
            let back = NSRect(x: 2.2, y: 2.4, width: 10.4, height: 8.6)
            let backPath = NSBezierPath(roundedRect: back, xRadius: 2.4, yRadius: 2.4)
            backPath.lineWidth = 1.4
            NSColor.black.setStroke()
            backPath.stroke()
            // Knock out a thin gap where the front window sits, so the back outline stays clean.
            let front = NSRect(x: 6.6, y: 4.4, width: 9.2, height: 8.2)
            ctx.setBlendMode(.clear)
            NSBezierPath(roundedRect: front.insetBy(dx: -1.1, dy: -1.1), xRadius: 3.1, yRadius: 3.1).fill()
            ctx.setBlendMode(.normal)
            // Front window: a filled rounded rect, brought to the front.
            NSColor.black.setFill()
            NSBezierPath(roundedRect: front, xRadius: 2.4, yRadius: 2.4).fill()
            return true
        }
        // VoiceOver label for the status-item button (the tooltip is NOT read by VoiceOver). Set on the
        // image so it's carried through in the permitted state; the warning state supplies its own.
        image.accessibilityDescription = "Hither"
        image.isTemplate = true
        return image
    }()

    /// The user-facing short version string (`CFBundleShortVersionString`), falling back to a dash.
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    /// The number of bindings (apps + spaces) actually armed on the tap — surfaced in the header.
    /// Uses the same gate `applyConfig` installs with (enabled AND a parseable shortcut), so the
    /// header count reflects what really fires rather than counting an enabled-but-malformed binding.
    private var enabledShortcutCount: Int {
        let config = settings.config
        let apps = config.applications.values.lazy
            .filter { $0.enabled && ParsedShortcut(tokens: $0.shortcut) != nil }.count
        let spaces = config.spaces.lazy
            .filter { $0.enabled && ParsedShortcut(tokens: $0.shortcut) != nil }.count
        return apps + spaces
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        // The icon is cheap and independent of the menu; render it once up front so there is never a
        // brief blank button before the first `updateStatusItem` signature check runs.
        applyIcon(permitted: permissions.allGranted)
        updateStatusItem()
    }

    /// Refreshes the menu-bar icon and menu to reflect the current permission and config state.
    /// Rebuilds the menu only when its visible content changes, so an open menu isn't torn down by
    /// the 1.5s permission poll.
    private func updateStatusItem() {
        guard let item = statusItem else { return }

        let permitted = permissions.allGranted
        let state = MenuRenderState(
            permitted: permitted, shortcutCount: enabledShortcutCount,
            availableUpdate: updater.availableVersionForPassiveUI)

        // The icon (and its attention tint) is trivial to set, so always keep it current.
        applyIcon(permitted: permitted, availableUpdate: state.availableUpdate)

        guard state != lastRenderedState else { return }
        lastRenderedState = state

        let menu = NSMenu()
        menu.addItem(makeHeaderItem(permitted: permitted, shortcutCount: state.shortcutCount))
        menu.addItem(.separator())

        if !permitted {
            menu.addItem(makeItem("Grant Permissions…", #selector(showOnboarding), symbol: "lock.open"))
            menu.addItem(.separator())
        }

        // The passive update notice from a silent check — near the top so it's seen, but it never
        // interrupts: clicking opens the release page.
        if let version = state.availableUpdate {
            menu.addItem(
                makeItem("Update Available (\(version))…", #selector(openLatestRelease), symbol: "arrow.up.circle"))
            menu.addItem(.separator())
        }

        menu.addItem(makeItem("Settings…", #selector(openSettings), key: ",", symbol: "gearshape"))
        menu.addItem(makeItem("Check for Updates…", #selector(checkForUpdates), symbol: "arrow.down.circle"))
        menu.addItem(makeItem("Open Config File", #selector(openConfigFile), symbol: "doc.text"))
        menu.addItem(makeItem("Reload Config", #selector(reloadConfig), key: "r", symbol: "arrow.clockwise"))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Hither", #selector(quit), key: "q", symbol: "power"))
        item.menu = menu
    }

    /// Applies the menu-bar glyph and its subtle attention state. When a permission is missing the
    /// glyph switches to a warning triangle tinted orange; otherwise it is the template brand glyph
    /// that adapts to the menu bar's own appearance. The tooltip also mentions a passively-surfaced
    /// update, if a silent check found one.
    private func applyIcon(permitted: Bool, availableUpdate: String? = nil) {
        guard let button = statusItem?.button else { return }

        let sizeConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        if permitted {
            // Hand-drawn template brand glyph (rounded window frame + rounded inner fill): monochrome,
            // so it adapts to the menu bar's own light/dark appearance like every native menu-bar icon.
            button.image = Self.brandImage
            button.contentTintColor = nil
        } else {
            // Attention state: an ORANGE warning triangle. Bake the orange into the image via a palette
            // symbol configuration (NON-template) rather than tinting a template mask with
            // `contentTintColor` — a template status-item image renders monochrome and the tint did not
            // reliably apply, so the warning read as a plain black triangle instead of orange.
            let image = NSImage(
                systemSymbolName: "exclamationmark.triangle.fill",
                accessibilityDescription: "Hither — permission needed")
            let colorConfig = NSImage.SymbolConfiguration(paletteColors: [.systemOrange])
            button.image = image?.withSymbolConfiguration(sizeConfig.applying(colorConfig))
            button.image?.isTemplate = false
            button.contentTintColor = nil
        }
        if !permitted {
            button.toolTip = "Hither needs permissions — click to finish setup"
        } else if let availableUpdate {
            button.toolTip = "Hither — Active · Update \(availableUpdate) available"
        } else {
            button.toolTip = "Hither — Active"
        }
    }

    /// Builds the branded, non-interactive header item by hosting `MenuHeaderView` in an
    /// `NSHostingView`. The hosting view self-sizes to its SwiftUI content; we pin its width to the
    /// header's fixed width so the whole menu adopts that minimum width, and derive the height from
    /// the view's fitting size.
    private func makeHeaderItem(permitted: Bool, shortcutCount: Int) -> NSMenuItem {
        let header = MenuHeaderView(
            isActive: permitted, shortcutCount: shortcutCount, version: appVersion)
        let host = NSHostingView(rootView: header)
        host.sizingOptions = [.preferredContentSize]
        // Clamp the height: `fittingSize` resolves correctly here (the SwiftUI content pins a
        // definite width), but a 0 would otherwise collapse the header row.
        let height = max(host.fittingSize.height, 44)
        host.setFrameSize(NSSize(width: MenuHeaderView.width, height: height))

        let item = NSMenuItem()
        item.view = host
        item.isEnabled = false  // informational only — never highlights or fires an action
        return item
    }

    private func makeItem(
        _ title: String, _ action: Selector, key: String = "", symbol: String? = nil
    ) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        if let symbol {
            // A monochrome template symbol so items match the native menu look in light/dark.
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image?.isTemplate = true
            menuItem.image = image
        }
        return menuItem
    }

    // MARK: - Actions

    @objc private func showOnboarding() {
        refreshPermissionState()
        onboarding.show()
    }

    @objc private func openSettings() {
        showSettingsWindow()
    }

    /// The single controlled entry point to Settings — used by the status-menu item and the ⌘, command
    /// in `HitherApp` (both must route through `SettingsWindowController`, never the SwiftUI scene).
    func showSettingsWindow() {
        settingsWindow.show()
    }

    @objc private func openConfigFile() {
        // Open in the default *text* editor (`open -t`) rather than the app bound to the .json
        // type (often Xcode), which is rarely what someone wants for a quick config edit.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-t", settings.fileURL.path]
        do {
            try process.run()
        } catch {
            NSWorkspace.shared.open(settings.fileURL)  // fall back to the default handler
        }
    }

    @objc private func reloadConfig() {
        settings.reload()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

}
