// swift-format-ignore-file: AlwaysUseLowerCamelCase
// The Swift wrappers deliberately keep the private symbols' own PascalCase names so each binding
// is greppable against AltTab/yabai and the `@_silgen_name` string directly below it.
import Carbon
import CoreGraphics

/// Private SkyLight / CoreGraphics window-server functions used to reliably focus a window that
/// may live on another Space — including a native-fullscreen window on a different desktop, which
/// the public `NSRunningApplication.activate()` no longer crosses to since macOS 14.
///
/// These symbols are undocumented and bound directly by name via `@_silgen_name`, mirroring the
/// approach already used for the private HIServices functions. The technique (front the process
/// *with a specific window*, synthesize a key event, then `AXRaise`) is the one AltTab relies on.

/// Options for `_SLPSSetFrontProcessWithOptions`. `userGenerated` makes the window server treat
/// the change as if the user initiated it, which is what triggers a Space switch to the target.
enum SLPSMode: UInt32 {
    case allWindows = 0x100
    case userGenerated = 0x200
    case noWindows = 0x400
}

/// Fronts the given process and raises a specific window by id. Passing the window id (rather than
/// zero) is what makes the server switch to the Space that hosts that window.
@_silgen_name("_SLPSSetFrontProcessWithOptions") @discardableResult
nonisolated func _SLPSSetFrontProcessWithOptions(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ wid: CGWindowID, _ mode: UInt32
) -> CGError

/// Posts a low-level event record to a process. Used to synthesize the mouse events that make a
/// window key without a real click landing on its content.
@_silgen_name("SLPSPostEventRecordTo") @discardableResult
nonisolated func SLPSPostEventRecordTo(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ bytes: UnsafeMutablePointer<UInt8>
) -> CGError

/// Resolves a `ProcessSerialNumber` from a pid. The SDK's `GetProcessForPID` is marked unavailable
/// in Swift, so we bind the underlying linker symbol under a distinct name to obtain a PSN.
@_silgen_name("GetProcessForPID") @discardableResult
nonisolated func getProcessSerialNumber(
    _ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>
) -> OSStatus

// MARK: - Spaces (read-only detection + cross-Space front repair)
//
// These let us tell whether a target window lives on a *different* Space (so we only run the
// origin-Space repair and the deferred mouse-centering when a Space transition actually happens),
// and to repair the origin Space's front process after `_SLPSSetFrontProcessWithOptions` clobbers
// it globally (AltTab issue #4507). All are read-only or process-scoped — none require SIP to be
// disabled or code injected into Dock.

/// A CoreGraphics window-server connection id.
typealias CGSConnectionID = UInt32
/// A Space identifier.
typealias CGSSpaceID = UInt64

/// The window server connection for this process.
@_silgen_name("CGSMainConnectionID")
nonisolated func CGSMainConnectionID() -> CGSConnectionID

/// The currently active Space for the given connection.
@_silgen_name("CGSGetActiveSpace")
nonisolated func CGSGetActiveSpace(_ cid: CGSConnectionID) -> CGSSpaceID

/// The current (visible) Space on a specific display, identified by its UUID string. This is
/// yabai's `display_space_id` source and is per-display, unlike the connection-global
/// `CGSGetActiveSpace`. Used to scope/confirm the swipe traversal to the target's display.
@_silgen_name("SLSManagedDisplayGetCurrentSpace")
nonisolated func SLSManagedDisplayGetCurrentSpace(_ cid: CGSConnectionID, _ display: CFString) -> CGSSpaceID

/// The type of a Space. Runtime values on modern macOS: 0 = user desktop, 2 = system, 4 = fullscreen
/// (the header's `1` for fullscreen is stale — verified against yabai).
@_silgen_name("SLSSpaceGetType")
nonisolated func SLSSpaceGetType(_ cid: CGSConnectionID, _ space: CGSSpaceID) -> Int32

/// The Spaces that the given windows occupy. `mask` 7 = all Spaces. Returns CFNumbers of space ids.
@_silgen_name("CGSCopySpacesForWindows")
nonisolated func CGSCopySpacesForWindows(
    _ cid: CGSConnectionID, _ mask: Int32, _ windows: CFArray
) -> Unmanaged<CFArray>?

/// Sets the front process for a *single* Space without touching the global front or other Spaces'
/// remembered front — used to undo the global clobber on the origin Space after a cross-Space focus.
@_silgen_name("SLSSpaceSetFrontPSN") @discardableResult
nonisolated func SLSSpaceSetFrontPSN(
    _ cid: CGSConnectionID, _ space: CGSSpaceID, _ psn: ProcessSerialNumber
) -> CGError

// MARK: - Window-server window enumeration (the AltTab approach)
//
// Discovering windows from the window server — rather than the Accessibility API's
// `kAXWindowsAttribute` — is reliable for apps whose AX tree is incomplete or mislabels window
// subroles (Electron/Chromium apps like Arc, whose main window can report `AXUnknown`). We list
// every window id across all Spaces, then batch-query each window's fields in a single call.
// Signatures verified against AltTab (macOS 26).

/// All window ids across the given Spaces. `owner` 0 = all apps; `options` 0x7 includes invisible
/// (minimized / other-Space) windows; tag pointers are passed empty (0/0). Returns an OPTIONAL
/// `CFArray` — the window server can hand back NULL (invalid connection, transient failure), so
/// callers must guard rather than bridge a null reference through `as?` (which crashes in
/// `CFArrayGetCount`). Matches the guarded convention of the `SLSWindowQuery*` bindings below.
@_silgen_name("CGSCopyWindowsWithOptionsAndTags")
nonisolated func CGSCopyWindowsWithOptionsAndTags(
    _ cid: CGSConnectionID, _ owner: Int, _ spaces: CFArray, _ options: Int,
    _ setTags: UnsafeMutablePointer<Int>, _ clearTags: UnsafeMutablePointer<Int>
) -> CFArray?

/// The managed display / Space topology. Each display dict has a "Spaces" array whose dicts carry an
/// "id64" (`CGSSpaceID`). OPTIONAL for the same reason as `CGSCopyWindowsWithOptionsAndTags`: a NULL
/// return (no spaces at a transient moment) must bridge to `nil`, not crash.
@_silgen_name("CGSCopyManagedDisplaySpaces")
nonisolated func CGSCopyManagedDisplaySpaces(_ cid: CGSConnectionID) -> CFArray?

/// Batches a field query for a set of window ids; the result is walked with the iterator below.
/// Returns an OPTIONAL `Unmanaged` — the underlying window-server call can return NULL (e.g. a
/// transient failure), so callers must guard rather than force `.takeRetainedValue()` and crash.
@_silgen_name("SLSWindowQueryWindows")
nonisolated func SLSWindowQueryWindows(_ cid: CGSConnectionID, _ windows: CFArray, _ count: Int32)
    -> Unmanaged<CFTypeRef>?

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

/// Window tag bits. Combined with the attributes, these distinguish a genuine, activatable window
/// from a helper surface an app pre-creates but never orders in (e.g. Zoom's hidden second window).
/// A real window is ordered-in (`attributes & 0x2`) OR carries the minimized/off-Space tag
/// (`0x0400000000000000`); a never-shown helper has neither. Matches yabai's window filter.
@_silgen_name("SLSWindowIteratorGetTags")
nonisolated func SLSWindowIteratorGetTags(_ iterator: CFTypeRef) -> UInt64

@_silgen_name("SLSWindowIteratorGetLevel")
nonisolated func SLSWindowIteratorGetLevel(_ iterator: CFTypeRef) -> Int32

/// The parent window id, or 0 for a top-level ("root") window. Chromium/Electron apps expose several
/// sibling CGS windows (content + title-bar strips + helpers); only the root (parent 0) is a real,
/// focusable window. yabai uses exactly this to reject child/associated windows (`window_parent`).
@_silgen_name("SLSWindowIteratorGetParentID")
nonisolated func SLSWindowIteratorGetParentID(_ iterator: CFTypeRef) -> CGWindowID

@_silgen_name("SLSWindowIteratorGetSpaceTypeMask")
nonisolated func SLSWindowIteratorGetSpaceTypeMask(_ iterator: CFTypeRef) -> UInt64

@_silgen_name("SLSWindowIteratorCopyTitle")
nonisolated func SLSWindowIteratorCopyTitle(_ iterator: CFTypeRef) -> Unmanaged<CFString>?

/// Reads a window-server property (e.g. `kCGSWindowTitle`) for a window id — a cross-Space title
/// source when the iterator's title is empty (as it is for Chromium/Electron apps).
@_silgen_name("CGSCopyWindowProperty") @discardableResult
nonisolated func CGSCopyWindowProperty(
    _ cid: CGSConnectionID, _ wid: CGWindowID, _ property: CFString,
    _ value: UnsafeMutablePointer<CFTypeRef?>
) -> CGError

/// `SLSWindowIteratorGetBounds` returns a `CGRect` by value; binding it via `@_silgen_name` mis-sets
/// the x86_64 sret register and crashes the *next* `Advance`. Bind it through `dlsym` with an explicit
/// C convention instead (safe on both arm64 and x86_64) — per AltTab issue #5819.
nonisolated private let _SLSWindowIteratorGetBounds: (@convention(c) (UnsafeRawPointer) -> CGRect)? = {
    guard let symbol = dlsym(dlopen(nil, RTLD_LAZY), "SLSWindowIteratorGetBounds") else { return nil }
    return unsafeBitCast(symbol, to: (@convention(c) (UnsafeRawPointer) -> CGRect).self)
}()

/// Window bounds from the iterator, or `nil` if the symbol is unavailable (callers fall back to AX).
nonisolated func SLSWindowIteratorGetBounds(_ iterator: CFTypeRef) -> CGRect? {
    guard let getBounds = _SLSWindowIteratorGetBounds else { return nil }
    return getBounds(Unmanaged.passUnretained(iterator).toOpaque())
}
