import AppKit
import CoreGraphics
import SwiftUI

/// Borderless, non-activating floating HUD panel hosting `SwitcherView`.
///
/// Uses Liquid Glass (`glassEffect`) on macOS 26+ and `NSVisualEffectView(.hudWindow)` on
/// macOS 14–25, honoring appearance, screen selection, and vertical placement settings.
@MainActor
public final class SwitcherPanel: NSPanel, SwitcherPresenting {

    private let viewModel: SwitcherViewModel
    private let hostingView: NSHostingView<SwitcherView>

    public init(viewModel: SwitcherViewModel) {
        self.viewModel = viewModel
        self.hostingView = NSHostingView(rootView: SwitcherView(viewModel: viewModel))

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PickerSize.regular.panelWidth, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()

        if #available(macOS 26.0, *) {
            container.addSubview(hostingView)
        } else {
            let visualEffect = NSVisualEffectView()
            visualEffect.material = .hudWindow
            visualEffect.blendingMode = .behindWindow
            visualEffect.state = .active
            visualEffect.wantsLayer = true
            visualEffect.layer?.cornerRadius = 14
            visualEffect.layer?.masksToBounds = true
            visualEffect.translatesAutoresizingMaskIntoConstraints = false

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
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func present(config: PickerUIConfig) {
        applyAppearance(config.appearance)
        positionPanel(config: config)

        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 1
        }
    }

    public func refreshLayout(config: PickerUIConfig) {
        applyAppearance(config.appearance)
        let currentTop = frame.maxY
        let fitting = fittingSize(for: config)
        let origin = NSPoint(
            x: frame.midX - fitting.width / 2,
            y: currentTop - fitting.height
        )
        setFrame(NSRect(origin: origin, size: fitting), display: true)
    }

    public func dismiss() {
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.08
                animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.orderOut(nil)
                }
            }
        )
    }

    // MARK: - Private layout helpers

    private func applyAppearance(_ setting: PickerAppearance) {
        switch setting {
        case .system:
            appearance = nil
        case .light:
            appearance = NSAppearance(named: .aqua)
        case .dark:
            appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func fittingSize(for config: PickerUIConfig) -> NSSize {
        hostingView.layoutSubtreeIfNeeded()
        var size = hostingView.fittingSize
        size.width = config.size.panelWidth
        size.height = max(size.height, 84)
        return size
    }

    private func positionPanel(config: PickerUIConfig) {
        let size = fittingSize(for: config)
        let screen = targetScreen(for: config.screen)
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: size.width, height: size.height)

        let originX = visibleFrame.midX - size.width / 2
        let margin: CGFloat = 88
        let rawY: CGFloat
        switch config.position {
        case .top:
            rawY = visibleFrame.maxY - size.height - margin
        case .center:
            rawY = visibleFrame.midY - size.height / 2
        case .bottom:
            rawY = visibleFrame.minY + margin
        }
        let clampedY = min(max(rawY, visibleFrame.minY + 16), visibleFrame.maxY - size.height - 16)
        setFrame(NSRect(origin: NSPoint(x: originX, y: clampedY), size: size), display: true)
    }

    private func targetScreen(for preference: PickerScreen) -> NSScreen? {
        switch preference {
        case .cursor:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        case .focused:
            return NSScreen.main ?? NSScreen.screens.first
        case .primary:
            return NSScreen.screens.first
        }
    }
}
