import Cocoa
import CoreGraphics

/// A window as reported by the window server, independent of the Accessibility tree.
struct WindowServerWindow {
    let id: CGWindowID
    let title: String?
    /// Global bounds (top-left origin), suitable for mouse-centering without any AX call; `nil` if
    /// the window server didn't report them (callers fall back to Accessibility geometry).
    let bounds: CGRect?
    let isFullscreen: Bool
}

/// Discovers an application's windows via the window server (CGS/SkyLight) rather than the
/// Accessibility API. This is what makes discovery reliable for Electron/Chromium apps (Arc, Kiro,
/// VS Code) whose AX window list is incomplete or mislabels window subroles — the exact failure that
/// made our old `kAXWindowsAttribute` + subrole approach miss Arc's main window. Mirrors AltTab.
enum WindowServer {

    /// Process-wide last-known-title cache, keyed by window id. An off-Space window (e.g. an Arc
    /// window on another desktop) can momentarily resolve no title — the iterator title and
    /// `kCGSWindowTitle` are empty and the current-Space-only AX match misses — which made titles
    /// "flip"/disappear as the active Space changed. Remembering the last good title makes them
    /// persist across Spaces with zero extra IPC. Guarded because scans run off the main thread.
    nonisolated(unsafe) private static var titleCache = [CGWindowID: String]()
    private static let titleCacheLock = NSLock()

    /// The application (level-0) windows owned by `pid`, across every Space, most usable first.
    nonisolated static func windows(forPid target: pid_t) -> [WindowServerWindow] {
        let cid = CGSMainConnectionID()

        // 1. Every Space id across all displays.
        let displays = CGSCopyManagedDisplaySpaces(cid) as? [NSDictionary] ?? []
        let spaceIds: [CGSSpaceID] = displays.flatMap { display -> [CGSSpaceID] in
            (display["Spaces"] as? [NSDictionary])?
                .compactMap { ($0["id64"] as? NSNumber)?.uint64Value } ?? []
        }
        guard !spaceIds.isEmpty else { return [] }

        // 2. Every window id across those Spaces (0x7 includes invisible / minimized / other-Space).
        var setTags = 0
        var clearTags = 0
        let options = (1 << 0) | (1 << 1) | (1 << 2)  // 0x7
        let widsRaw = CGSCopyWindowsWithOptionsAndTags(
            cid, 0, spaceIds as CFArray, options, &setTags, &clearTags)
        guard let wids = widsRaw as? [CGWindowID], !wids.isEmpty else { return [] }

        // 3. One batched field query, walked with the iterator.
        let result = SLSWindowQueryWindows(cid, wids as CFArray, Int32(wids.count)).takeRetainedValue()
        let iterator = SLSWindowQueryResultCopyWindows(result).takeRetainedValue()

        var windows = [WindowServerWindow]()
        while SLSWindowIteratorAdvance(iterator) {
            guard SLSWindowIteratorGetPID(iterator) == target else { continue }

            // Level 0 = ordinary application window (excludes menus, panels, the wallpaper, chrome).
            guard SLSWindowIteratorGetLevel(iterator) == 0 else { continue }

            let wid = SLSWindowIteratorGetWindowID(iterator)
            let spaceMask = SLSWindowIteratorGetSpaceTypeMask(iterator)
            let bounds = SLSWindowIteratorGetBounds(iterator)
            let title = SLSWindowIteratorCopyTitle(iterator)?.takeRetainedValue() as String?
            // Drop phantom/helper windows (Electron `show:false`, tiny popovers): keep titled windows,
            // or untitled ones that are at least a real size.
            let sizable = bounds.map { $0.width >= 100 && $0.height >= 50 } ?? false
            guard (title?.isEmpty == false) || sizable else { continue }

            let resolvedTitle = resolveTitle(cid: cid, wid: wid, iteratorTitle: title, pid: target)
            let isFullscreen = (spaceMask & 0x20) != 0
            windows.append(
                WindowServerWindow(
                    id: wid, title: resolvedTitle, bounds: bounds, isFullscreen: isFullscreen))
        }
        return windows
    }

    /// Resolves the best available title for a window: the iterator's title, else the window-server
    /// `kCGSWindowTitle` property (cross-Space), else the Accessibility title (current-Space only).
    nonisolated private static func resolveTitle(
        cid: CGSConnectionID, wid: CGWindowID, iteratorTitle: String?, pid: pid_t
    ) -> String? {
        if let iteratorTitle, !iteratorTitle.isEmpty { return cacheTitle(iteratorTitle, for: wid) }

        var value: CFTypeRef?
        if CGSCopyWindowProperty(cid, wid, "kCGSWindowTitle" as CFString, &value) == .success,
            let title = value as? String, !title.isEmpty
        {
            return cacheTitle(title, for: wid)
        }

        if let element = Window.resolveElement(pid: pid, wid: wid) {
            var axRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &axRef) == .success,
                let title = axRef as? String, !title.isEmpty
            {
                return cacheTitle(title, for: wid)
            }
        }

        // Nothing resolved this scan (e.g. an off-Space window): fall back to the last known title.
        titleCacheLock.lock()
        defer { titleCacheLock.unlock() }
        return titleCache[wid]
    }

    /// Records the last known title for `wid` and returns it unchanged, so it survives future scans
    /// where the window resolves no title (e.g. when it moves to another Space).
    nonisolated private static func cacheTitle(_ title: String, for wid: CGWindowID) -> String {
        titleCacheLock.lock()
        titleCache[wid] = title
        titleCacheLock.unlock()
        return title
    }

}
