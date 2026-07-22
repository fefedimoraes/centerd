import Cocoa
import SwiftUI
import os

/// A borderless, non-activating floating panel that hosts the switcher HUD.
///
/// It must never become key or main: doing so would steal focus from the target application
/// and break the window-raise on commit. Cycling is driven entirely by the event tap, so the
/// panel ignores mouse events.
public final class SwitcherPanel: NSPanel {

    private let model: SwitcherViewModel
    private let hostingView: NSHostingView<SwitcherView>
    /// Retained so its corner radius can be kept in sync with `appearance.scale` at present time
    /// (pre-macOS 26 only; on 26+ the SwiftUI glass surface owns the corner).
    private var visualEffectView: NSVisualEffectView?

    /// Bumped on every `present()`. A deferred entrance flip only applies if its captured generation is
    /// still current — so a present superseded by a commit/re-present can't flip a hidden panel visible.
    private var presentGeneration = 0

    /// While the HUD is shown, re-asserts its visible-window invariants (level, all-Spaces membership,
    /// alpha, on-Space) a few times a second. This is the non-key analogue of AltTab's
    /// `windowDidResignKey` self-heal: the panel is non-activating so it can't grab key focus, so a
    /// WindowServer demotion/capture after a Space transition would otherwise leave it silently
    /// invisible (the recurring "switch works, HUD gone" bug) with no code path revisiting it.
    private var watchdog: Timer?

    private let cgsConnection = CGSMainConnectionID()

    /// A moderate window level — high enough to clear the menu bar and menus, but NOT the maximum
    /// shielding level (`CGShieldingWindowLevel`), which the WindowServer is prone to demote or drop
    /// after a fullscreen-Space transition. AltTab uses exactly this level for the same reason.
    private static let hudLevel = NSWindow.Level.popUpMenu

    /// The panel must float over every Space — including fullscreen apps — so the switcher shows
    /// wherever the user is. `.canJoinAllSpaces` gives that; `.fullScreenAuxiliary` lets it sit over a
    /// fullscreen app; `.stationary`/`.ignoresCycle` keep it out of Mission Control / Cmd-Tab. This is
    /// re-asserted on every present because a fullscreen-Space transition that happens while the panel
    /// is on screen (e.g. an app relaunching into fullscreen) can capture the window into that Space
    /// and strip its all-Spaces membership — after which it only appears on that one Space.
    private static let allSpacesBehavior: NSWindow.CollectionBehavior =
        [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]

    init(model: SwitcherViewModel) {
        self.model = model
        self.hostingView = NSHostingView(rootView: SwitcherView(model: model))

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = Self.hudLevel
        collectionBehavior = Self.allSpacesBehavior
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        // ARC owns this instance (the controller holds it); don't let a stray close over-release it.
        isReleasedWhenClosed = false

        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()

        // On macOS 26+ the SwiftUI `glassEffect` is the visible surface, so we skip the
        // NSVisualEffectView backing entirely. On earlier systems it provides the blurred HUD.
        if #available(macOS 26.0, *) {
            container.addSubview(hostingView)
        } else {
            let visualEffect = NSVisualEffectView()
            visualEffect.material = .hudWindow
            visualEffect.blendingMode = .behindWindow
            visualEffect.state = .active
            visualEffect.wantsLayer = true
            // Match SwitcherView's card radius (Radius.xl * scale). Previously hard-coded to 12,
            // which clipped the blurred backing tighter than the SwiftUI card — and drifted as the
            // user's scale grew. Kept in sync at present time via `syncBackingRadius()`.
            visualEffect.layer?.cornerRadius = DesignSystem.Radius.xl * CGFloat(model.appearance.scale)
            visualEffect.layer?.masksToBounds = true
            visualEffect.translatesAutoresizingMaskIntoConstraints = false
            self.visualEffectView = visualEffect

            container.addSubview(visualEffect)
            container.addSubview(hostingView)
            NSLayoutConstraint.activate([
                visualEffect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                visualEffect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                visualEffect.topAnchor.constraint(equalTo: container.topAnchor),
                visualEffect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentView = container
        // Mount collapsed so the first present() springs the card in from scale 0.96/alpha 0.
        model.isPresented = false
    }

    deinit {
        // Belt-and-suspenders: if a live panel is ever released without going through teardown/dismiss
        // (e.g. app shutdown), make sure its RunLoop-retained watchdog timer stops firing.
        watchdog?.invalidate()
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// Sizes the panel to fit its content, centers it on the display chosen by `placement`, and animates
    /// it in. Always a FRESH first order-in (the controller builds a new panel per session), so there is
    /// no stale capture to bounce out of and no reposition branch — the whole class of "re-show a
    /// window that inherited a bad state" bugs is gone at the source.
    func present(placement: HUDPlacement = .mouseScreen) {
        let screen = SwitcherPanel.targetScreen(for: placement)
        // Hand the view its height budget BEFORE the layout pass below measures it: `fittingSize`
        // must already reflect the capped, scrolling list or the panel opens oversized for one frame.
        // NSHostingView applies pending SwiftUI state during layout, so the ordering here is enough.
        if let screen {
            model.maxPanelHeight = screen.visibleFrame.height - 24  // breathing room above/below
        }
        // Force a layout pass so `fittingSize` reflects the latest content rather than a stale measure.
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: fitting.width, height: fitting.height)
        var origin = NSPoint(x: visibleFrame.midX - fitting.width / 2, y: visibleFrame.midY - fitting.height / 2)
        // Clamp so the whole panel stays on-screen even if the fit estimate ran slightly long
        // (e.g. wrapped two-line titles growing rows past the view's single-line estimate).
        origin.x = max(visibleFrame.minX, min(origin.x, visibleFrame.maxX - fitting.width))
        origin.y = max(visibleFrame.minY, min(origin.y, visibleFrame.maxY - fitting.height))

        presentGeneration &+= 1
        let generation = presentGeneration

        syncBackingRadius()
        // Pin the window to the theme's scheme so the glass/material backing can't track the OS
        // (nil = Follow System + System, which keeps following the OS). Set while alpha is still 0.
        appearance = model.appearance.resolved.panelAppearance
        setFrame(NSRect(origin: origin, size: fitting), display: true)

        // First order-in on the CURRENT Space — level + all-Spaces membership are evaluated here.
        level = Self.hudLevel
        collectionBehavior = Self.allSpacesBehavior
        model.isPresented = false
        alphaValue = 0
        orderFrontRegardless()
        Log.hud.debug("panel.present gen=\(generation) \(self.stateSnapshot(), privacy: .public)")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().alphaValue = 1
        }
        // Flip on the next runloop tick so SwiftUI sees a false→true edge and springs the card in —
        // unless this present was superseded (guards a fast commit/re-present from flipping a hidden
        // panel visible).
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentGeneration == generation else { return }
            self.model.isPresented = true
        }
        startWatchdog()
    }

    /// Immediately hides + releases the panel's surface WITHOUT a fade: alpha 0 BEFORE `orderOut` (an
    /// `orderOut` alone can lag at the WindowServer, letting the still-composited panel ride a commit's
    /// Space swipe and get captured), stop the watchdog, and drop the content view so its CALayer
    /// backing is released with the (about-to-be-discarded) panel. Used on commit.
    func teardown() {
        presentGeneration &+= 1  // invalidate any pending deferred entrance flip
        stopWatchdog()
        model.isPresented = false
        alphaValue = 0
        orderOut(nil)
        contentView = nil
    }

    // MARK: - Visibility watchdog

    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.ensureStillVisible() }
        }
        // 10%+ tolerance lets the system coalesce the wake with other timers (energy guidance);
        // recovery a few ms late is indistinguishable to the user.
        timer.tolerance = 0.05
        // `.common` so it fires while a modal/tracking loop is up (menu open, panel interaction).
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }

    /// Recovers the panel if the WindowServer left it invisible though the session is live: NOT
    /// ordered-in, or captured onto a single foreign Space. Crucially it does NOT early-return on
    /// `!isVisible` (the previous version did — which is exactly the state needing recovery, so it never
    /// healed the real failure), and it re-orders with a real order-out/order-in so Space membership is
    /// re-evaluated (a property re-assert alone won't move a captured window). Idempotent; a healthy
    /// window hits neither recovery branch.
    private func ensureStillVisible() {
        // Cheap idempotent re-assert (no-op when healthy).
        if level != Self.hudLevel { level = Self.hudLevel }
        collectionBehavior = Self.allSpacesBehavior
        if alphaValue < 1 { alphaValue = 1 }
        if !model.isPresented { model.isPresented = true }

        let notOrderedIn = !isVisible
        let captured = isCapturedOffActiveSpace()
        guard notOrderedIn || captured else { return }
        Log.hud.info("watchdog recover notOrderedIn=\(notOrderedIn) captured=\(captured) \(self.stateSnapshot(), privacy: .public)")
        orderOut(nil)
        level = Self.hudLevel
        collectionBehavior = Self.allSpacesBehavior
        alphaValue = 1
        orderFrontRegardless()
        model.isPresented = true
    }

    /// True if the panel is captured onto exactly one foreign Space (the failure signature). Requiring a
    /// SINGLE non-active Space avoids thrashing a healthy all-Spaces window on a multi-display "separate
    /// Spaces" setup, where the connection-global active Space legitimately isn't in a secondary
    /// display's membership set. The "not ordered in" case is handled by the caller.
    private func isCapturedOffActiveSpace() -> Bool {
        guard isVisible else { return false }
        guard
            let spaces = CGSCopySpacesForWindows(cgsConnection, 7, [CGWindowID(windowNumber)] as CFArray)?
                .takeRetainedValue() as? [NSNumber]
        else { return false }
        guard spaces.count == 1, let only = spaces.first?.uint64Value else { return false }
        return only != CGSGetActiveSpace(cgsConnection)
    }

    /// A one-line snapshot of every invariant that governs visibility, for diagnostics: if the HUD ever
    /// goes invisible again, the log pinpoints which one broke (ordered-in? alpha? level? Space?).
    private func stateSnapshot() -> String {
        let occ = occlusionState.contains(.visible) ? "vis" : "occl"
        let winSpaces =
            (CGSCopySpacesForWindows(cgsConnection, 7, [CGWindowID(windowNumber)] as CFArray)?
            .takeRetainedValue() as? [NSNumber])?.map { $0.uint64Value } ?? []
        return "win=\(windowNumber) isVisible=\(isVisible) alpha=\(alphaValue) level=\(level.rawValue) "
            + "isPresented=\(model.isPresented) occ=\(occ) winSpaces=\(winSpaces) active=\(CGSGetActiveSpace(cgsConnection))"
    }

    /// Keeps the pre-macOS 26 blurred backing's corner radius matched to `SwitcherView`'s card radius
    /// as the user's scale changes, and hides it entirely when a color theme is active (the themed card
    /// is an opaque squircle, so the backing's circular-corner blur would otherwise peek at the edges).
    /// A no-op on macOS 26+ (the glass surface owns the corner).
    private func syncBackingRadius() {
        visualEffectView?.layer?.cornerRadius = DesignSystem.Radius.xl * CGFloat(model.appearance.scale)
        // Show the blur backing for Follow System AND for translucent color themes (which paint a
        // semi-transparent veil over it); hide it only for opaque color themes, whose squircle card
        // would otherwise let the backing's circular-corner blur peek at the edges.
        let resolved = model.appearance.resolved
        visualEffectView?.isHidden = !(resolved.usesSystemGlass || resolved.showsThroughBacking)
    }

    /// Resolves the screen the HUD should appear on for the given placement.
    private static func targetScreen(for placement: HUDPlacement) -> NSScreen? {
        switch placement {
        case .mouseScreen:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        case .menuBarScreen:
            // The screen owning the menu bar is, by AppKit convention, `screens.first`.
            return NSScreen.screens.first ?? NSScreen.main
        }
    }

    /// Collapses + fades the panel out, then removes it from screen. Setting `model.isPresented`
    /// false scales the SwiftUI card down in lockstep with the window's alpha fade.
    func dismiss(then onClosed: (() -> Void)? = nil) {
        presentGeneration &+= 1  // invalidate any pending deferred entrance flip so it can't re-show us
        stopWatchdog()
        model.isPresented = false
        let generation = presentGeneration
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                // Fires on the main thread. Skip the hide if the generation changed meanwhile (a
                // teardown or a re-present superseded this fade); otherwise order out, release the
                // surface, and let the owner drop its reference.
                MainActor.assumeIsolated {
                    guard let self, self.presentGeneration == generation, !self.model.isPresented else {
                        return
                    }
                    self.orderOut(nil)
                    self.contentView = nil
                    onClosed?()
                }
            }
        )
    }

}
