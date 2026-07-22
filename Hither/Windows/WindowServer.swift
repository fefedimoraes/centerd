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
    nonisolated private static let titleCacheLock = NSLock()

    /// The application (level-0) windows owned by `pid`, across every Space, most usable first.
    /// Returns `nil` on an infrastructure FAILURE (the window-server query didn't run) — distinct from
    /// a successful query that found ZERO windows (an empty non-nil array). Callers use that to tell a
    /// transient hiccup (keep the last-known model) from an app that genuinely has no windows (clear it).
    nonisolated static func windows(forPid target: pid_t) -> [WindowServerWindow]? {
        let cid = CGSMainConnectionID()

        // 1. Every Space id across all displays.
        let displays = CGSCopyManagedDisplaySpaces(cid) as? [NSDictionary] ?? []
        let spaceIds: [CGSSpaceID] = displays.flatMap { display -> [CGSSpaceID] in
            (display["Spaces"] as? [NSDictionary])?
                .compactMap { ($0["id64"] as? NSNumber)?.uint64Value } ?? []
        }
        guard !spaceIds.isEmpty else { return nil }  // couldn't read the Space topology → failure

        // 2. Every window id across those Spaces (0x7 includes invisible / minimized / other-Space).
        var setTags = 0
        var clearTags = 0
        let options = (1 << 0) | (1 << 1) | (1 << 2)  // 0x7
        let widsRaw = CGSCopyWindowsWithOptionsAndTags(
            cid, 0, spaceIds as CFArray, options, &setTags, &clearTags)
        // A nil cast is a failure; an empty wid list system-wide is implausible while apps run, so
        // treat it as a failure too rather than a confirmed "no windows".
        guard let wids = widsRaw as? [CGWindowID], !wids.isEmpty else { return nil }

        // 3. One batched field query, walked with the iterator. Guard the optional results — a NULL
        // return from either private call would crash a forced `.takeRetainedValue()`.
        guard let result = SLSWindowQueryWindows(cid, wids as CFArray, Int32(wids.count))?.takeRetainedValue(),
            let iterator = SLSWindowQueryResultCopyWindows(result)?.takeRetainedValue()
        else { return nil }

        // Fields captured during iteration (the iterator can't be revisited); title resolution — which
        // does extra IPC — is deferred to the chosen set only.
        struct Candidate {
            let wid: CGWindowID
            let parentID: CGWindowID
            let iteratorTitle: String?
            let bounds: CGRect?
            let isFullscreen: Bool
            /// `true` if the window is ordered-in (placed on a Space) or carries the minimized/
            /// off-Space tag — i.e. a genuine window, not a never-shown helper surface.
            let orderedIn: Bool
        }

        // Capture ALL of the app's level-0 windows first (pre size/title guard), so the root partition
        // below is decided on the true parent structure — not on which windows happened to pass the
        // guard. (Otherwise a Chromium root that momentarily reports no title + tiny/nil bounds gets
        // dropped by the guard, leaving `roots` empty, and the child strips get re-admitted.)
        var all = [Candidate]()
        while SLSWindowIteratorAdvance(iterator) {
            guard SLSWindowIteratorGetPID(iterator) == target else { continue }
            guard SLSWindowIteratorGetLevel(iterator) == 0 else { continue }
            let spaceMask = SLSWindowIteratorGetSpaceTypeMask(iterator)
            let attributes = SLSWindowIteratorGetAttributes(iterator)
            let tags = SLSWindowIteratorGetTags(iterator)
            all.append(
                Candidate(
                    wid: SLSWindowIteratorGetWindowID(iterator),
                    parentID: SLSWindowIteratorGetParentID(iterator),
                    iteratorTitle: SLSWindowIteratorCopyTitle(iterator)?.takeRetainedValue() as String?,
                    bounds: SLSWindowIteratorGetBounds(iterator),
                    isFullscreen: (spaceMask & 0x20) != 0,
                    orderedIn: (attributes & 0x2) != 0 || (tags & 0x0400_0000_0000_0000) != 0))
        }

        // Root windows only. Chromium/Electron apps expose several sibling level-0 windows — the real
        // content window plus title-bar strips and helper surfaces. Only the root (parent 0) is a real,
        // focusable window; the children are what made a focus/raise land on the wrong surface (yabai's
        // `window_parent` gate). If an app exposes no parent-0 window at all, keep every level-0 window
        // rather than return nothing — never regress an app to "no windows" for the sake of dropping
        // helpers. The root partition runs BEFORE the size/title guard so children can't survive a root
        // that failed the guard.
        let roots = all.filter { $0.parentID == 0 }
        let chosen = roots.isEmpty ? all : roots

        // Now drop phantom/helper windows. Two independent gates:
        //  - ordered-in: excludes a never-shown helper an app pre-creates (e.g. Zoom's hidden second
        //    window, `attributes == 0`), while still admitting minimized/off-Space real windows (tag).
        //  - size/title: excludes tiny title-bar strips / popovers.
        let filtered = chosen.filter {
            guard $0.orderedIn else { return false }
            let sizable = $0.bounds.map { $0.width >= 100 && $0.height >= 50 } ?? false
            return ($0.iteratorTitle?.isEmpty == false) || sizable
        }
        return filtered.map {
            WindowServerWindow(
                id: $0.wid,
                title: resolveTitle(cid: cid, wid: $0.wid, iteratorTitle: $0.iteratorTitle, pid: target),
                bounds: $0.bounds, isFullscreen: $0.isFullscreen)
        }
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

        // AX title: try the current-Space element first (cheap), then any element cached from a prior
        // reconcile. The cached element is what lets an OFF-Space window — whose element was
        // brute-forced and cached earlier — still yield a title, instead of rendering "Untitled" until
        // its Space is next visited.
        for element in [Window.resolveElement(pid: pid, wid: wid), SystemWindowFinder.cachedElement(for: wid)] {
            guard let element else { continue }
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
