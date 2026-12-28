import ApplicationServices
import CoreGraphics
import Foundation

/// Raw level-0 candidate extracted from a SkyLight `SLSWindowIterator`.
nonisolated public struct WindowServerCandidate: Equatable, Sendable {
    public let wid: CGWindowID
    public let parentID: CGWindowID
    public let iteratorTitle: String?
    public let bounds: CGRect?
    public let attributes: UInt64
    public let tags: UInt64
    public let spaceTypeMask: UInt64

    public init(
        wid: CGWindowID,
        parentID: CGWindowID,
        iteratorTitle: String?,
        bounds: CGRect?,
        attributes: UInt64,
        tags: UInt64,
        spaceTypeMask: UInt64
    ) {
        self.wid = wid
        self.parentID = parentID
        self.iteratorTitle = iteratorTitle
        self.bounds = bounds
        self.attributes = attributes
        self.tags = tags
        self.spaceTypeMask = spaceTypeMask
    }

    /// `true` when ordered-in (`attributes & 0x2`) or marked minimized/off-Space (`tags & 0x0400_0000_0000_0000`).
    public var isRealWindow: Bool {
        return (attributes & 0x2) != 0 || (tags & 0x0400_0000_0000_0000) != 0
    }

    /// `true` when the window lives in a native-fullscreen Space.
    public var isFullscreen: Bool {
        return (spaceTypeMask & 0x20) != 0
    }
}

/// Filtered window metadata produced by `WindowServerClient`.
nonisolated public struct WindowServerSnapshot: Equatable, Sendable {
    public let id: CGWindowID
    public let title: String?
    public let bounds: CGRect?
    public let isFullscreen: Bool
}

/// Queries macOS SkyLight window-server state across all Spaces without depending on an
/// application's potentially incomplete Accessibility window list.
nonisolated public enum WindowServerClient {

    /// Pure two-stage candidate filter:
    /// 1. Partition by root (`parentID == 0`) BEFORE size/title checks so Chromium/Electron child
    ///    surfaces (title-bar strips, popovers) never leak in. Falls back to all candidates only
    ///    when an app exposes zero parent-0 roots.
    /// 2. Exclude never-shown helper surfaces (`!isRealWindow`) and tiny/untitled artifacts.
    public static func filterCandidates(_ candidates: [WindowServerCandidate]) -> [WindowServerCandidate] {
        let roots = candidates.filter { $0.parentID == 0 }
        let pool = roots.isEmpty ? candidates : roots

        return pool.filter { candidate in
            guard candidate.isRealWindow else { return false }
            let hasTitle = candidate.iteratorTitle?.isEmpty == false
            let isSizable = candidate.bounds.map { $0.width >= 100 && $0.height >= 50 } ?? false
            return hasTitle || isSizable
        }
    }

    /// Lists every genuine level-0 window owned by `pid` across all Spaces.
    ///
    /// Returns `nil` when the window-server query itself fails (callers may fall back to AX without
    /// treating the failure as "app has zero windows"). Returns an empty array `[]` when the query
    /// succeeded and confirmed the app has no windows.
    public static func windows(forPid targetPid: pid_t) -> [WindowServerSnapshot]? {
        let cid = CGSMainConnectionID()
        let spaceIds = allSpaceIds(cid: cid)
        guard !spaceIds.isEmpty else { return nil }

        var setTags = 0
        var clearTags = 0
        // 0x7 = include invisible, minimized, and off-Space windows.
        let options = (1 << 0) | (1 << 1) | (1 << 2)
        guard
            let wids = CGSCopyWindowsWithOptionsAndTags(
                cid,
                0,
                spaceIds as CFArray,
                options,
                &setTags,
                &clearTags
            ) as? [CGWindowID],
            !wids.isEmpty
        else { return nil }

        guard
            let queryResult = SLSWindowQueryWindows(cid, wids as CFArray, Int32(wids.count))?.takeRetainedValue(),
            let iterator = SLSWindowQueryResultCopyWindows(queryResult)?.takeRetainedValue()
        else { return nil }

        var rawCandidates: [WindowServerCandidate] = []
        while SLSWindowIteratorAdvance(iterator) {
            guard SLSWindowIteratorGetPID(iterator) == targetPid else { continue }
            guard SLSWindowIteratorGetLevel(iterator) == 0 else { continue }
            rawCandidates.append(
                WindowServerCandidate(
                    wid: SLSWindowIteratorGetWindowID(iterator),
                    parentID: SLSWindowIteratorGetParentID(iterator),
                    iteratorTitle: SLSWindowIteratorCopyTitle(iterator)?.takeRetainedValue() as String?,
                    bounds: SLSWindowIteratorGetBounds(iterator),
                    attributes: SLSWindowIteratorGetAttributes(iterator),
                    tags: SLSWindowIteratorGetTags(iterator),
                    spaceTypeMask: SLSWindowIteratorGetSpaceTypeMask(iterator)
                )
            )
        }

        let chosen = filterCandidates(rawCandidates)
        return chosen.map { candidate in
            WindowServerSnapshot(
                id: candidate.wid,
                title: resolveTitle(
                    cid: cid,
                    wid: candidate.wid,
                    iteratorTitle: candidate.iteratorTitle,
                    pid: targetPid
                ),
                bounds: candidate.bounds,
                isFullscreen: candidate.isFullscreen
            )
        }
    }

    /// Title fallback chain: iterator → `kCGSWindowTitle` → current-Space/cached AX → last-known cache.
    static func resolveTitle(
        cid: CGSConnectionID,
        wid: CGWindowID,
        iteratorTitle: String?,
        pid: pid_t
    ) -> String? {
        if let iteratorTitle, !iteratorTitle.isEmpty {
            return AXElementCache.shared.store(title: iteratorTitle, for: wid)
        }

        var propertyRef: CFTypeRef?
        if CGSCopyWindowProperty(cid, wid, "kCGSWindowTitle" as CFString, &propertyRef) == .success,
            let title = propertyRef as? String,
            !title.isEmpty
        {
            return AXElementCache.shared.store(title: title, for: wid)
        }

        let candidates: [AXUIElement?] = [
            WindowDiscovery.currentSpaceElement(pid: pid, wid: wid),
            AXElementCache.shared.element(for: wid),
        ]
        for element in candidates {
            guard let element else { continue }
            if let title = WindowDiscovery.readTitle(of: element), !title.isEmpty {
                return AXElementCache.shared.store(title: title, for: wid)
            }
        }

        return AXElementCache.shared.title(for: wid)
    }

    static func allSpaceIds(cid: CGSConnectionID) -> [CGSSpaceID] {
        let displays = CGSCopyManagedDisplaySpaces(cid) as? [NSDictionary] ?? []
        return displays.flatMap { display -> [CGSSpaceID] in
            (display["Spaces"] as? [NSDictionary])?
                .compactMap { ($0["id64"] as? NSNumber)?.uint64Value } ?? []
        }
    }
}
