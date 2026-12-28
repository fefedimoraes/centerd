import ApplicationServices
import CoreGraphics
import Foundation

/// Off-main window discovery combining authoritative SkyLight window-server queries with cached
/// Accessibility elements and a time-budgeted remote-token fallback for off-Space windows.
nonisolated enum WindowDiscovery {

    /// Wall-clock budget (ms) for discovery-time brute-force resolution.
    static let discoveryBruteForceBudgetMs: Double = 350.0

    /// Larger wall-clock budget (ms) used for initial seeding and user-initiated cross-Space switches.
    static let switchBruteForceBudgetMs: Double = 1_000.0

    struct ScanResult: @unchecked Sendable {
        let windows: [AppWindow]
        /// `true` when SkyLight returned an authoritative list (including empty `[]`).
        /// `false` when SkyLight failed and results came from the AX fallback.
        let confirmed: Bool
        let focusedWindowId: CGWindowID?
    }

    /// Runs a complete window scan for `pid`. Always call off the main thread / event tap.
    static func scan(pid: pid_t, resolveBudgetMs: Double = discoveryBruteForceBudgetMs) -> ScanResult {
        AXElementCache.shared.enableManualAccessibility(pid: pid)
        let focusedId = focusedWindowId(pid: pid)

        guard let serverWindows = WindowServerClient.windows(forPid: pid) else {
            return ScanResult(
                windows: axFallbackWindows(pid: pid),
                confirmed: false,
                focusedWindowId: focusedId
            )
        }
        guard !serverWindows.isEmpty else {
            return ScanResult(windows: [], confirmed: true, focusedWindowId: focusedId)
        }

        // 1. Harvest cheap current-Space `kAXWindowsAttribute` elements and cache them.
        let currentSpaceMap = currentSpaceElementsByWindowId(pid: pid)
        AXElementCache.shared.store(elements: currentSpaceMap)

        // 2. Match cached elements and collect any genuinely unresolved window IDs.
        var resolvedElements: [CGWindowID: AXUIElement] = [:]
        var missingIds = Set<CGWindowID>()
        for snapshot in serverWindows {
            if let element = currentSpaceMap[snapshot.id] ?? AXElementCache.shared.element(for: snapshot.id) {
                resolvedElements[snapshot.id] = element
            } else {
                missingIds.insert(snapshot.id)
            }
        }

        // 3. Time-budgeted remote-token fallback only for windows never seen on the current Space.
        if !missingIds.isEmpty && resolveBudgetMs > 0 {
            let discovered = bruteForceElements(pid: pid, targetIds: missingIds, budgetMs: resolveBudgetMs)
            AXElementCache.shared.store(elements: discovered)
            for (wid, element) in discovered {
                resolvedElements[wid] = element
            }
        }

        let windows = serverWindows.map { snapshot -> AppWindow in
            let element = resolvedElements[snapshot.id]
            let title: String
            if let serverTitle = snapshot.title, !serverTitle.isEmpty {
                title = serverTitle
            } else if let element, let axTitle = readTitle(of: element), !axTitle.isEmpty {
                title = AXElementCache.shared.store(title: axTitle, for: snapshot.id)
            } else {
                title = AXElementCache.shared.title(for: snapshot.id) ?? ""
            }

            let isMinimized = element.map(readIsMinimized) ?? false
            return AppWindow(
                id: snapshot.id,
                pid: pid,
                title: title,
                bounds: snapshot.bounds,
                isMinimized: isMinimized,
                isFullscreen: snapshot.isFullscreen,
                axElement: element
            )
        }

        return ScanResult(windows: windows, confirmed: true, focusedWindowId: focusedId)
    }

    /// Cheaply harvests and caches `AXUIElement`s for windows currently visible on the active Space.
    static func harvestCurrentSpace(pids: [pid_t]) {
        for pid in pids {
            let elements = currentSpaceElementsByWindowId(pid: pid)
            AXElementCache.shared.store(elements: elements)
        }
    }

    /// Resolves a single window's `AXUIElement` (checking current-Space `kAXWindows` first, then
    /// optionally running a time-budgeted remote-token brute force).
    static func resolveElement(
        pid: pid_t,
        wid: CGWindowID,
        allowBruteForce: Bool,
        budgetMs: Double = discoveryBruteForceBudgetMs
    ) -> AXUIElement? {
        if let current = currentSpaceElement(pid: pid, wid: wid) {
            AXElementCache.shared.store(element: current, for: wid)
            return current
        }
        guard allowBruteForce else { return nil }
        let found = bruteForceElements(pid: pid, targetIds: [wid], budgetMs: budgetMs)
        if let element = found[wid] {
            AXElementCache.shared.store(element: element, for: wid)
            return element
        }
        return nil
    }

    static func currentSpaceElement(pid: pid_t, wid: CGWindowID) -> AXUIElement? {
        return currentSpaceElementsByWindowId(pid: pid)[wid]
    }

    static func currentSpaceElementsByWindowId(pid: pid_t) -> [CGWindowID: AXUIElement] {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 1.0)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &ref) == .success,
            let elements = ref as? [AXUIElement]
        else { return [:] }

        var map: [CGWindowID: AXUIElement] = [:]
        for element in elements {
            if let wid = windowId(of: element), wid != 0 {
                map[wid] = element
            }
        }
        return map
    }

    static func focusedWindowId(pid: pid_t) -> CGWindowID? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &ref) == .success,
            let element = ref,
            CFGetTypeID(element) == AXUIElementGetTypeID()
        else { return nil }
        return windowId(of: element as! AXUIElement)
    }

    static func windowId(of element: AXUIElement) -> CGWindowID? {
        var wid = CGWindowID(0)
        guard _AXUIElementGetWindow(element, &wid) == .success, wid != 0 else { return nil }
        return wid
    }

    static func readTitle(of element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &ref) == .success,
            let title = ref as? String,
            !title.isEmpty
        else { return nil }
        return title
    }

    static func readIsMinimized(_ element: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &ref) == .success,
            let flag = ref as? Bool
        else { return false }
        return flag
    }

    // MARK: - Private helpers

    /// Scans remote AX tokens (`_AXUIElementCreateWithRemoteToken`) within a wall-clock budget
    /// until all `targetIds` are found or the deadline elapses.
    private static func bruteForceElements(
        pid: pid_t,
        targetIds: Set<CGWindowID>,
        budgetMs: Double
    ) -> [CGWindowID: AXUIElement] {
        guard !targetIds.isEmpty else { return [:] }

        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f_636f)) { Data($0) })

        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(budgetMs * 1_000_000)
        var remaining = targetIds
        var found: [CGWindowID: AXUIElement] = [:]
        var elementId: UInt64 = 0

        while !remaining.isEmpty && DispatchTime.now().uptimeNanoseconds < deadline && elementId < 50_000 {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: elementId) { Data($0) })
            elementId += 1

            guard let element = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue() else {
                continue
            }
            var wid = CGWindowID(0)
            guard _AXUIElementGetWindow(element, &wid) == .success, remaining.contains(wid) else {
                continue
            }
            found[wid] = element
            remaining.remove(wid)
        }
        return found
    }

    private static func axFallbackWindows(pid: pid_t) -> [AppWindow] {
        let map = currentSpaceElementsByWindowId(pid: pid)
        AXElementCache.shared.store(elements: map)
        return map.map { wid, element in
            let title = readTitle(of: element) ?? AXElementCache.shared.title(for: wid) ?? ""
            return AppWindow(
                id: wid,
                pid: pid,
                title: title,
                bounds: nil,
                isMinimized: readIsMinimized(element),
                isFullscreen: false,
                axElement: element
            )
        }
    }
}
