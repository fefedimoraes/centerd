import ApplicationServices
import CoreFoundation
import CoreGraphics

/// Returns the `CGWindowID` backing an `AXUIElement`.
@_silgen_name("_AXUIElementGetWindow")
@discardableResult
nonisolated func _AXUIElementGetWindow(
    _ element: AXUIElement,
    _ windowId: UnsafeMutablePointer<CGWindowID>
) -> AXError

/// Creates a remote `AXUIElement` from a 20-byte token (`pid: Int32`, `0: Int32`,
/// `0x636f636f: Int32`, `elementId: UInt64`). Used as a time-budgeted fallback for
/// off-Space windows not present in `kAXWindowsAttribute`.
@_silgen_name("_AXUIElementCreateWithRemoteToken")
@discardableResult
nonisolated func _AXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?
