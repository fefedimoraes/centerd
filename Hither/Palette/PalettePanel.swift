import Cocoa
import SwiftUI

/// The command palette's floating panel. Unlike `SwitcherPanel` (non-activating, keyboard-cycle-only),
/// this one BECOMES KEY so its search field can accept typing — so it captures the previously-frontmost
/// app before stealing focus, and the controller restores it (or focuses the chosen window) on close.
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
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
            styleMask: [.borderless],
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
        alphaValue = 1
        model.isPresented = false
        hasBecomeKey = false
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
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
