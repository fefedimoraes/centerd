import AppKit
import SwiftUI

/// Interactive tile that lets the user drag `centerd.app` directly from the onboarding window
/// and drop it onto System Settings → Privacy & Security → Accessibility (or Input Monitoring).
struct DraggableAppTile: View {

    let subtitle: String
    @State private var isHovering = false
    @State private var isDragging = false

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Bundle.main.bundleURL.lastPathComponent)
                        .font(.headline)
                    Image(systemName: "hand.draw")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Image(systemName: "arrow.up.right.square")
                .font(.title3)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDragging ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isHovering || isDragging ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
        )
        .overlay {
            AppBundleDragSourceOverlay(
                bundleURL: Bundle.main.bundleURL,
                onHoverChanged: { isHovering = $0 },
                onDraggingChanged: { isDragging = $0 }
            )
        }
        .accessibilityLabel("Drag centerd application bundle into System Settings")
    }
}

/// Transparent AppKit `NSDraggingSource` overlay that writes `Bundle.main.bundleURL as NSURL`
/// to the pasteboard, ensuring macOS System Settings accepts the dropped `.app` reliably.
private struct AppBundleDragSourceOverlay: NSViewRepresentable {

    let bundleURL: URL
    let onHoverChanged: (Bool) -> Void
    let onDraggingChanged: (Bool) -> Void

    func makeNSView(context: Context) -> DragSourceNSView {
        let view = DragSourceNSView(bundleURL: bundleURL)
        view.onHoverChanged = onHoverChanged
        view.onDraggingChanged = onDraggingChanged
        return view
    }

    func updateNSView(_ nsView: DragSourceNSView, context: Context) {
        nsView.bundleURL = bundleURL
        nsView.onHoverChanged = onHoverChanged
        nsView.onDraggingChanged = onDraggingChanged
    }
}

private final class DragSourceNSView: NSView, NSDraggingSource {

    var bundleURL: URL
    var onHoverChanged: ((Bool) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var hasStartedDrag = false
    private var trackingArea: NSTrackingArea?

    init(bundleURL: URL) {
        self.bundleURL = bundleURL
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.openHand.push()
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.pop()
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        hasStartedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !hasStartedDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 3 else { return }

        hasStartedDrag = true
        onDraggingChanged?(true)

        let pasteboardItem = bundleURL as NSURL
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let iconSize = NSSize(width: 56, height: 56)
        let iconImage = (NSApp.applicationIconImage.copy() as? NSImage) ?? NSWorkspace.shared.icon(forFile: bundleURL.path)
        iconImage.size = iconSize

        let dragFrame = NSRect(
            x: current.x - iconSize.width / 2,
            y: current.y - iconSize.height / 2,
            width: iconSize.width,
            height: iconSize.height
        )
        draggingItem.setDraggingFrame(dragFrame, contents: iconImage)

        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        hasStartedDrag = false
        onDraggingChanged?(false)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        return [.copy, .link]
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        hasStartedDrag = false
        mouseDownPoint = nil
        onDraggingChanged?(false)
    }
}
