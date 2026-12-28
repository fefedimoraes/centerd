import ApplicationServices
import CoreGraphics
import Foundation

/// A discovered, actionable window belonging to an application.
nonisolated public struct AppWindow: Identifiable, @unchecked Sendable {
    public let id: CGWindowID
    public let pid: pid_t
    public let title: String
    public let bounds: CGRect?
    public let isMinimized: Bool
    public let isFullscreen: Bool
    public let axElement: AXUIElement?

    public init(
        id: CGWindowID,
        pid: pid_t,
        title: String,
        bounds: CGRect? = nil,
        isMinimized: Bool = false,
        isFullscreen: Bool = false,
        axElement: AXUIElement? = nil
    ) {
        self.id = id
        self.pid = pid
        self.title = title
        self.bounds = bounds
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.axElement = axElement
    }

    /// Reads the window's live Accessibility frame (top-left origin), falling back to cached CGS bounds.
    public func liveFrame() -> CGRect? {
        let element = axElement ?? AXElementCache.shared.element(for: id)
        if let element,
            let origin: CGPoint = Self.copyAXValue(element, attribute: kAXPositionAttribute, type: .cgPoint),
            let size: CGSize = Self.copyAXValue(element, attribute: kAXSizeAttribute, type: .cgSize),
            size.width > 0 && size.height > 0
        {
            return CGRect(origin: origin, size: size)
        }
        return bounds
    }

    /// Closes the window by pressing its Accessibility close button.
    @discardableResult
    public func close() -> Bool {
        guard let element = axElement ?? AXElementCache.shared.element(for: id) else { return false }
        var buttonRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &buttonRef) == .success,
            let button = buttonRef,
            CFGetTypeID(button) == AXUIElementGetTypeID()
        else { return false }
        return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success
    }

    /// Minimizes or un-minimizes the window via Accessibility.
    @discardableResult
    public func setMinimized(_ minimized: Bool) -> Bool {
        guard let element = axElement ?? AXElementCache.shared.element(for: id) else { return false }
        let flag: CFBoolean = minimized ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, flag) == .success
    }

    static func copyAXValue<T>(_ element: AXUIElement, attribute: String, type: AXValueType) -> T? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
            let value = ref,
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }

        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard AXValueGetValue(value as! AXValue, type, pointer) else { return nil }
        return pointer.pointee
    }
}
