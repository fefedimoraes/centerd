import Cocoa
import SwiftUI

/// The command palette's floating panel. Like `SwitcherPanel` it is NON-ACTIVATING (so opening it never
/// reorders Hither's other windows — e.g. an open Settings window — to the front), but unlike the
/// keyboard-cycle-only switcher HUD it BECOMES KEY so its search field can accept typing. It still
/// captures the previously-frontmost app before taking key focus, and the controller restores it (or
/// focuses the chosen window) on close.
final class PalettePanel: NSPanel, NSWindowDelegate {

    private let model: PaletteViewModel
    private let hostingView: NSView
    private(set) var previousFrontPid: pid_t?
    /// Whether the panel has become key at least once this presentation — gates the resign-to-dismiss
    /// so present()'s focus churn can't self-dismiss before the search field is ever focusable.
    private var hasBecomeKey = false
    /// Called when the panel loses key focus while shown (click-away / Cmd-Tab) so the controller closes.
    var onResignKey: (() -> Void)?

    init(model: PaletteViewModel, content: NSView) {
        self.model = model
        self.hostingView = content
        super.init(
            // `.nonactivatingPanel` lets the panel become key and accept typing WITHOUT activating the
            // whole app (the documented purpose of the flag). Without it, present() had to call
            // `NSApp.activate(ignoringOtherApps:)` to route keystrokes to the search field — which
            // reorders ALL of Hither's ordered-in windows to the front, so an open Settings window (with
            // its `.moveToActiveSpace` behavior) got yanked forward every time the palette opened. This
            // makes the palette behave like the non-activating App Switcher HUD: it floats over whatever
            // you're in and disturbs nothing else.
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        delegate = self

        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentView = container
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Captures the prior front app, sizes/positions in the upper third of the active screen, activates
    /// Hither, and becomes key so the search field can focus.
    func present(placement: HUDPlacement = .mouseScreen) {
        previousFrontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier

        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let screen: NSScreen?
        switch placement {
        case .mouseScreen:
            screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        case .menuBarScreen:
            screen = NSScreen.screens.first ?? NSScreen.main
        }
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: fitting.width, height: fitting.height)
        // Upper third — the Spotlight/Raycast convention.
        let origin = NSPoint(
            x: visible.midX - fitting.width / 2,
            y: visible.maxY - fitting.height - visible.height * 0.18)
        setFrame(NSRect(origin: origin, size: fitting), display: true)

        level = .popUpMenu
        // Pin the window to the theme's scheme so the glass/material backing and the key-window
        // search-field chrome can't track the OS (nil = Follow System + System, which keeps following it).
        appearance = model.appearance.resolved.panelAppearance
        // Order in at alpha 0 and fade the WINDOW in (mirrors SwitcherPanel), so the isPresented=false
        // frame — where the card/glass background paints opaque but the inner content is still gated to
        // opacity 0 — is never shown as an empty rounded rectangle. The glass still rasterizes opaque and
        // static within its SwiftUI layer at order-front (paying its one-time Liquid Glass cost on frame
        // 0), so the window-alpha fade doesn't reintroduce the first-open glass hitch.
        alphaValue = 0
        model.isPresented = false
        hasBecomeKey = false
        // A `.nonactivatingPanel` becomes key on its own via makeKeyAndOrderFront — do NOT call
        // `NSApp.activate(ignoringOtherApps:)`, which would reorder every ordered-in Hither window
        // (notably an open Settings window) to the front along with the palette.
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        // Fade the window in (mirrors SwitcherPanel). Do NOT call `invalidateShadow()` here: forcing a
        // shadow recompute while alpha is still ~0 makes the WindowServer sample a near-empty alpha mask
        // and fall back to the RECTANGULAR content frame — baking in a square shadow that peeks out
        // behind the rounded corners as the card fades up. AppKit computes the borderless window's shadow
        // lazily from the composited rounded surface at the end of the display transaction (that's why
        // SwitcherPanel, which never invalidates, is correct), so leaving it alone yields a rounded
        // shadow. The panel never changes shape after order-in, so no invalidation is ever needed.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().alphaValue = 1
        }
        // Accessory-app activation can lose the first makeKey race; re-assert key on the next tick so
        // the search field reliably focuses (and flip `isPresented` to spring the card in).
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !self.isKeyWindow { self.makeKeyAndOrderFront(nil) }
            self.model.isPresented = true
        }
    }

    /// Hides the panel immediately (no focus restore — the caller decides whether to refocus the prior
    /// app or the chosen window).
    func hide() {
        model.isPresented = false
        // Drop alpha to 0 BEFORE orderOut (mirrors SwitcherPanel.teardown): an orderOut alone can lag at
        // the WindowServer, letting this still-composited all-Spaces panel ride a commit's cross-Space
        // swipe and flash on the destination Space. Setting alphaValue directly commits synchronously, so
        // the surface contributes nothing visible even if the order-out is briefly deferred.
        alphaValue = 0
        orderOut(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        hasBecomeKey = true
    }

    func windowDidResignKey(_ notification: Notification) {
        // Close on click-away / Cmd-Tab, but only AFTER the panel has actually become key once — so the
        // focus churn during present() (before it's key) can never self-dismiss it.
        guard model.isPresented, hasBecomeKey else { return }
        onResignKey?()
    }
}
