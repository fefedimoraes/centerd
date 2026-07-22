import Cocoa
import CoreGraphics

/// A live, actionable reference to a single application window.
///
/// Windows are discovered from the window server (see `WindowServer`), so a `Window` may not carry
/// an `AXUIElement` up front — one is resolved lazily by window id only when an Accessibility
/// operation is needed. Geometry comes from the window server (`bounds`), so mouse-centering needs
/// no AX call. Operations are `nonisolated`: activation runs on a background queue (see
/// `WindowActivator`) so slow AX / window-server calls never block the main thread.
// `nonisolated` on the whole type: the module defaults to MainActor isolation, but `Window` is a
// `@unchecked Sendable` value type built and read entirely by the off-main window scans. Marking the
// type nonisolated makes every stored property and member nonisolated, so those background call sites
// don't hit actor-isolation warnings (which become errors under the Swift 6 language mode).
nonisolated public struct Window: Identifiable, @unchecked Sendable {

    /// The `CGWindowID`, used as a stable identity for de-duplication and `Identifiable`.
    /// (`@unchecked Sendable`: the window id / retained `AXUIElement` are safe to use across threads,
    /// letting a `Window` be handed from the background scan queue to the main actor.)
    public let id: CGWindowID

    /// The process identifier of the owning application.
    let pid: pid_t

    /// The window title, if available.
    let title: String?

    /// Window-server bounds (global, top-left origin), if known — used for mouse-centering.
    let bounds: CGRect?

    /// A cached AX element (present when discovered via Accessibility); otherwise resolved on demand.
    private let cachedElement: AXUIElement?

    init(id: CGWindowID, pid: pid_t, title: String?, bounds: CGRect? = nil, element: AXUIElement? = nil) {
        self.id = id
        self.pid = pid
        self.title = title
        self.bounds = bounds
        self.cachedElement = element
    }

}

extension Window {

    /// The AX element for this window: the cached one, or freshly resolved by window id.
    nonisolated func axElement() -> AXUIElement? {
        cachedElement ?? Window.resolveElement(pid: pid, wid: id)
    }

    /// Resolves a fresh `AXUIElement` for a window id. First matches against the app's current-Space
    /// window list (`kAXWindows`, cheap). When `bruteForce` is set and that misses — which happens
    /// for a window on another Space (e.g. a fullscreen desktop) — it falls back to a remote-token
    /// brute-force scan, the only way to obtain an AX element for an off-Space window.
    nonisolated static func resolveElement(
        pid: pid_t, wid: CGWindowID, bruteForce: Bool = false,
        budgetMs: Double = SystemWindowFinder.bruteForceBudgetMs
    ) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
            let elements = ref as? [AXUIElement]
        {
            for element in elements {
                var elementWid = CGWindowID(0)
                if _AXUIElementGetWindow(element, &elementWid) == .success, elementWid == wid {
                    return element
                }
            }
        }
        guard bruteForce else { return nil }
        return SystemWindowFinder.axElement(pid: pid, matchingWindowId: wid, budgetMs: budgetMs)
    }

    /// The window's current frame, preferring the window-server bounds (available for any window,
    /// including other-Space ones) and falling back to Accessibility geometry.
    nonisolated func frame() -> CGRect? {
        if let bounds { return bounds }
        guard let element = axElement(),
            let origin = Window.copyValue(element, kAXPositionAttribute, .cgPoint, CGPoint.self),
            let size = Window.copyValue(element, kAXSizeAttribute, .cgSize, CGSize.self)
        else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    /// Brings this window to the front within its application. Returns the `AXError` so callers can
    /// detect a stale element (`.invalidUIElement`) and re-resolve it.
    @discardableResult
    nonisolated func raise() -> AXError {
        guard let element = axElement() else { return .invalidUIElement }
        return AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    /// `true` if the window is currently minimized to the Dock.
    nonisolated var isMinimized: Bool {
        guard let element = axElement() else { return false }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value) == .success
        else {
            return false
        }
        return (value as? Bool) == true
    }

    /// De-minimizes the window if it is minimized.
    nonisolated func unminimizeIfNeeded() {
        guard let element = axElement(), isMinimized else { return }
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    /// Closes the window by pressing its accessibility close button, if it has one.
    @discardableResult
    nonisolated func close() -> Bool {
        guard let element = axElement() else { return false }
        var button: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &button) == .success,
            let button, CFGetTypeID(button) == AXUIElementGetTypeID()
        else {
            return false
        }
        return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success
    }

    /// Minimizes the window to the Dock.
    @discardableResult
    nonisolated func minimize() -> Bool {
        guard let element = axElement() else { return false }
        return AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            == .success
    }

    /// Reads an `AXValue`-wrapped attribute (e.g. position or size) and unwraps it into `T`.
    // `nonisolated`: called from the nonisolated `frame()` in this extension (the type-level nonisolated
    // on the primary declaration doesn't extend to members declared in a separate extension).
    nonisolated private static func copyValue<T>(
        _ element: AXUIElement, _ attribute: String, _ type: AXValueType, _ valueType: T.Type
    ) -> T? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
            let value = ref, CFGetTypeID(value) == AXValueGetTypeID()
        else {
            return nil
        }

        let result = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { result.deallocate() }
        guard AXValueGetValue(value as! AXValue, type, result) else { return nil }
        return result.pointee
    }

}
