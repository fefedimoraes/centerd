// swift-format-ignore-file: AlwaysUseLowerCamelCase

// Private CGS/SkyLight symbols intentionally retain their exact linker names.
import Carbon
import CoreFoundation
import CoreGraphics
import Darwin

/// Window-server connection identifier.
typealias CGSConnectionID = UInt32

/// macOS Space identifier.
typealias CGSSpaceID = UInt64

/// Flags for `_SLPSSetFrontProcessWithOptions`.
nonisolated enum SLPSMode: UInt32 {
    case allWindows = 0x100
    case userGenerated = 0x200
    case noWindows = 0x400
}

// MARK: - Process focusing & synthetic key events

@_silgen_name("GetProcessForPID")
@discardableResult
nonisolated func GetProcessForPID(
    _ pid: pid_t,
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>
) -> OSStatus

@_silgen_name("_SLPSSetFrontProcessWithOptions")
@discardableResult
nonisolated func _SLPSSetFrontProcessWithOptions(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>,
    _ wid: CGWindowID,
    _ mode: UInt32
) -> CGError

@_silgen_name("SLPSPostEventRecordTo")
@discardableResult
nonisolated func SLPSPostEventRecordTo(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>,
    _ bytes: UnsafeMutablePointer<UInt8>
) -> CGError

// MARK: - Space topology & origin-Space repair

@_silgen_name("CGSMainConnectionID")
nonisolated func CGSMainConnectionID() -> CGSConnectionID

@_silgen_name("CGSGetActiveSpace")
nonisolated func CGSGetActiveSpace(_ cid: CGSConnectionID) -> CGSSpaceID

@_silgen_name("SLSManagedDisplayGetCurrentSpace")
nonisolated func SLSManagedDisplayGetCurrentSpace(
    _ cid: CGSConnectionID,
    _ displayUUID: CFString
) -> CGSSpaceID

/// Space type on modern macOS: `0` = user desktop, `2` = system, `4` = native fullscreen.
@_silgen_name("SLSSpaceGetType")
nonisolated func SLSSpaceGetType(_ cid: CGSConnectionID, _ space: CGSSpaceID) -> Int32

@_silgen_name("CGSCopyManagedDisplaySpaces")
nonisolated func CGSCopyManagedDisplaySpaces(_ cid: CGSConnectionID) -> CFArray?

@_silgen_name("CGSCopySpacesForWindows")
nonisolated func CGSCopySpacesForWindows(
    _ cid: CGSConnectionID,
    _ mask: Int32,
    _ windows: CFArray
) -> Unmanaged<CFArray>?

@_silgen_name("SLSSpaceSetFrontPSN")
@discardableResult
nonisolated func SLSSpaceSetFrontPSN(
    _ cid: CGSConnectionID,
    _ space: CGSSpaceID,
    _ psn: ProcessSerialNumber
) -> CGError

// MARK: - Batched window-server discovery

@_silgen_name("CGSCopyWindowsWithOptionsAndTags")
nonisolated func CGSCopyWindowsWithOptionsAndTags(
    _ cid: CGSConnectionID,
    _ owner: Int,
    _ spaces: CFArray,
    _ options: Int,
    _ setTags: UnsafeMutablePointer<Int>,
    _ clearTags: UnsafeMutablePointer<Int>
) -> CFArray?

@_silgen_name("SLSWindowQueryWindows")
nonisolated func SLSWindowQueryWindows(
    _ cid: CGSConnectionID,
    _ windows: CFArray,
    _ count: Int32
) -> Unmanaged<CFTypeRef>?

@_silgen_name("SLSWindowQueryResultCopyWindows")
nonisolated func SLSWindowQueryResultCopyWindows(_ query: CFTypeRef) -> Unmanaged<CFTypeRef>?

@_silgen_name("SLSWindowIteratorAdvance")
nonisolated func SLSWindowIteratorAdvance(_ iterator: CFTypeRef) -> Bool

@_silgen_name("SLSWindowIteratorGetWindowID")
nonisolated func SLSWindowIteratorGetWindowID(_ iterator: CFTypeRef) -> CGWindowID

@_silgen_name("SLSWindowIteratorGetPID")
nonisolated func SLSWindowIteratorGetPID(_ iterator: CFTypeRef) -> pid_t

@_silgen_name("SLSWindowIteratorGetAttributes")
nonisolated func SLSWindowIteratorGetAttributes(_ iterator: CFTypeRef) -> UInt64

@_silgen_name("SLSWindowIteratorGetTags")
nonisolated func SLSWindowIteratorGetTags(_ iterator: CFTypeRef) -> UInt64

@_silgen_name("SLSWindowIteratorGetLevel")
nonisolated func SLSWindowIteratorGetLevel(_ iterator: CFTypeRef) -> Int32

@_silgen_name("SLSWindowIteratorGetParentID")
nonisolated func SLSWindowIteratorGetParentID(_ iterator: CFTypeRef) -> CGWindowID

@_silgen_name("SLSWindowIteratorGetSpaceTypeMask")
nonisolated func SLSWindowIteratorGetSpaceTypeMask(_ iterator: CFTypeRef) -> UInt64

@_silgen_name("SLSWindowIteratorCopyTitle")
nonisolated func SLSWindowIteratorCopyTitle(_ iterator: CFTypeRef) -> Unmanaged<CFString>?

@_silgen_name("CGSCopyWindowProperty")
@discardableResult
nonisolated func CGSCopyWindowProperty(
    _ cid: CGSConnectionID,
    _ wid: CGWindowID,
    _ property: CFString,
    _ value: UnsafeMutablePointer<CFTypeRef?>
) -> CGError

/// Bound via `dlsym` with explicit `@convention(c)` because `CGRect` by-value returns corrupt
/// the x86_64 sret register when bound directly through `@_silgen_name`.
nonisolated private let slsWindowIteratorGetBoundsFn: (@convention(c) (UnsafeRawPointer) -> CGRect)? = {
    guard let handle = dlopen(nil, RTLD_LAZY),
        let symbol = dlsym(handle, "SLSWindowIteratorGetBounds")
    else { return nil }
    return unsafeBitCast(symbol, to: (@convention(c) (UnsafeRawPointer) -> CGRect).self)
}()

nonisolated func SLSWindowIteratorGetBounds(_ iterator: CFTypeRef) -> CGRect? {
    guard let fn = slsWindowIteratorGetBoundsFn else { return nil }
    return fn(Unmanaged.passUnretained(iterator).toOpaque())
}
