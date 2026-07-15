import Cocoa
import CoreGraphics

/// tests have shown that this ID has a range going from 0 to probably UInt.MAX
/// it starts at 0 for each app, and increments over time, for each new UI element
/// this means that long-lived apps (e.g. Finder) may have high IDs
/// we don't know how high it can go, and if it wraps around
typealias AXUIElementID = UInt64

public struct AXAttributes: Hashable {
    let title: String?
    let role: String?
    let subrole: String?
    let windows: [AXAttributes]?
}

enum AxError: Error {
    case permissionError
    case runtimeError
    case invalidElement
}

extension AXAttributes {

    nonisolated init(_ element: AXUIElement) throws {
        let keys = [
            kAXTitleAttribute,
            kAXRoleAttribute,
            kAXSubroleAttribute,
            kAXWindowsAttribute,
        ]

        var values: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &values)
        if result == .invalidUIElement {
            throw AxError.invalidElement
        }
        // Any non-success result (`.cannotComplete`, `.apiDisabled`, `.notImplemented`, …) leaves
        // `values` nil; treat them all as runtime errors rather than force-unwrapping.
        guard result == .success, let values else {
            throw AxError.runtimeError
        }

        let valuesByKey = Dictionary(uniqueKeysWithValues: zip(keys, values as [AnyObject]))

        self.title = valuesByKey[kAXTitleAttribute] as? String
        self.role = valuesByKey[kAXRoleAttribute] as? String
        self.subrole = valuesByKey[kAXSubroleAttribute] as? String
        self.windows = try (valuesByKey[kAXWindowsAttribute] as? [AXUIElement])?.map { try AXAttributes($0) }
    }

}

public protocol WindowFinder {

    /// Returns live, actionable windows for the given process, de-duplicated by `CGWindowID`
    /// and ordered to approximate z-order (frontmost first).
    nonisolated func getLiveWindows(_ processIdentifier: pid_t) -> [Window]

}

public class SystemWindowFinder: WindowFinder {

    /// Wall-clock budget (ms) for any brute-force AX scan. The `AXUIElementID` space is `UInt64` and a
    /// long-lived app's windows can have high, sparse ids (e.g. Arc's fullscreen window at wid 66445),
    /// so TIME — not a fixed id ceiling — is the real bound. Matches AltTab's `bruteForceBudgetMs`.
    nonisolated static let bruteForceBudgetMs = 350.0

    /// Persistent `CGWindowID -> AXUIElement` cache. The key insight (AltTab's approach): a window's
    /// AX element is cheap to obtain via `kAXWindows` *while it is on the current Space*, but for a
    /// Chromium/Electron window (Arc) whose `AXUIElementID` is high and sparse, a from-scratch
    /// brute-force can't reach it within the budget. So we cache the element the first time the window
    /// is seen on the current Space and reuse it forever after — including when the window later moves
    /// to another (fullscreen) Space, where its element is otherwise unresolvable. This is what lets
    /// us focus off-Space Arc windows: the focus raise operates on the cached element. Stale entries
    /// (Electron rebuilds its a11y node) self-heal the next time the window is current-Space, and the
    /// focus path retries on `.invalidUIElement`. Guarded because scans run off the main thread.
    nonisolated(unsafe) private static var elementCache = [CGWindowID: AXUIElement]()
    private static let elementCacheLock = NSLock()

    private let accessibility: Accessibility

    init(accessibility: Accessibility) {
        self.accessibility = accessibility
    }

    public func getLiveWindows(_ processIdentifier: pid_t) -> [Window] {
        if !accessibility.isProcessTrusted() {
            accessibility.promptForAccessbility()
            return []
        }
        return SystemWindowFinder.liveWindows(pid: processIdentifier)
    }

    /// The core window scan, free of any main-actor state so it can run on a background queue
    /// (window discovery can be slow and must never block the event tap / main thread).
    ///
    /// Primary path: the window server (reliable for Electron/Chromium apps whose Accessibility
    /// window list is incomplete or mislabels subroles — e.g. Arc). Falls back to Accessibility
    /// enumeration only if the window-server query yields nothing.
    nonisolated static func liveWindows(pid: pid_t) -> [Window] {
        let serverWindows = WindowServer.windows(forPid: pid)
        guard !serverWindows.isEmpty else { return axLiveWindows(pid: pid) }

        let ids = serverWindows.map(\.id)

        // 1. Current-Space windows: a single cheap `kAXWindows` read gives fresh, valid elements.
        //    Persist them so an off-Space visit later can reuse them without brute-forcing.
        let currentSpaceElements = currentSpaceElementsByWindowId(pid: pid)
        cacheElements(currentSpaceElements)

        // 2. For windows with no current-Space element, reuse a previously-cached element. Only
        //    brute-force the ones we've genuinely never resolved (rare after the first sighting).
        let cached = cachedElements(for: ids)
        let missing = Set(ids.filter { currentSpaceElements[$0] == nil && cached[$0] == nil })
        if !missing.isEmpty {
            cacheElements(axElements(pid: pid, matchingWindowIds: missing))
        }

        let resolved = cachedElements(for: ids)
        return serverWindows.map {
            Window(
                id: $0.id, pid: pid, title: $0.title, bounds: $0.bounds,
                element: currentSpaceElements[$0.id] ?? resolved[$0.id])
        }
    }

    /// Stores resolved elements in the persistent cache (overwriting stale entries with fresh ones).
    nonisolated private static func cacheElements(_ elements: [CGWindowID: AXUIElement]) {
        guard !elements.isEmpty else { return }
        elementCacheLock.lock()
        for (wid, element) in elements { elementCache[wid] = element }
        elementCacheLock.unlock()
    }

    /// Looks up cached elements for the given window ids.
    nonisolated private static func cachedElements(for ids: [CGWindowID]) -> [CGWindowID: AXUIElement] {
        elementCacheLock.lock()
        defer { elementCacheLock.unlock() }
        var result = [CGWindowID: AXUIElement]()
        for id in ids where elementCache[id] != nil { result[id] = elementCache[id] }
        return result
    }

    /// Maps `CGWindowID` -> `AXUIElement` for the app's windows on the *current* Space via a single cheap
    /// `kAXWindows` enumeration. Off-Space windows are absent (that is exactly what `kAXWindows` reports).
    nonisolated private static func currentSpaceElementsByWindowId(pid: pid_t) -> [CGWindowID: AXUIElement] {
        let appElement = AXUIElementCreateApplication(pid)
        var map = [CGWindowID: AXUIElement]()
        for element in windowElements(of: appElement) {
            var wid = CGWindowID(0)
            if _AXUIElementGetWindow(element, &wid) == .success {
                map[wid] = element
            }
        }
        return map
    }

    /// Resolves `AXUIElement`s for a set of window ids in a *single* budgeted brute-force scan, returning
    /// the ones found. One pass (rather than one budget per wid) bounds discovery cost; stops early once
    /// every requested id is found or the wall-clock budget elapses. Used to cache off-Space windows'
    /// elements at discovery.
    nonisolated static func axElements(
        pid: pid_t, matchingWindowIds wids: Set<CGWindowID>
    ) -> [CGWindowID: AXUIElement] {
        var remoteToken = Data(count: 20)
        remoteToken.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        remoteToken.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        remoteToken.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f_636f)) { Data($0) })

        var found = [CGWindowID: AXUIElement]()
        let start = DispatchTime.now()
        for axUiElementId: AXUIElementID in 0..<AXUIElementID.max {
            remoteToken.replaceSubrange(12..<20, with: withUnsafeBytes(of: axUiElementId) { Data($0) })
            if let element = _AXUIElementCreateWithRemoteToken(remoteToken as CFData)?.takeRetainedValue() {
                var elementWid = CGWindowID(0)
                if _AXUIElementGetWindow(element, &elementWid) == .success, wids.contains(elementWid),
                    found[elementWid] == nil
                {
                    found[elementWid] = element
                    if found.count == wids.count { break }
                }
            }
            if DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                > UInt64(bruteForceBudgetMs * 1_000_000)
            {
                break
            }
        }
        return found
    }

    /// Accessibility-based enumeration fallback. Tries the cheap application-level window list first;
    /// only brute-forces (iterating up to 1000 remote tokens) when it yields fewer than two windows.
    nonisolated private static func axLiveWindows(pid: pid_t) -> [Window] {
        let appElement = AXUIElementCreateApplication(pid)
        var windows = build(from: windowElements(of: appElement), pid: pid)
        if windows.count < 2 {
            windows = build(from: windowElements(of: appElement) + bruteForceWindowElements(pid), pid: pid)
        }
        return windows
    }

    /// The `CGWindowID` of the app's currently focused window, if any — used to seed most-recent
    /// ordering so the active window sits at the front of the switcher list.
    nonisolated static func focusedWindowId(pid: pid_t) -> CGWindowID? {
        let appElement = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &ref) == .success,
            let ref, CFGetTypeID(ref) == AXUIElementGetTypeID()
        else {
            return nil
        }
        var windowId = CGWindowID(0)
        guard _AXUIElementGetWindow(ref as! AXUIElement, &windowId) == .success else { return nil }
        return windowId
    }

    /// De-duplicates by `CGWindowID` and filters to real, user-facing windows.
    nonisolated private static func build(from elements: [AXUIElement], pid: pid_t) -> [Window] {
        var seen = Set<CGWindowID>()
        var windows = [Window]()
        for element in elements {
            guard isEligibleWindow(element) else { continue }
            guard let window = makeWindow(element, pid: pid) else { continue }
            if seen.insert(window.id).inserted {
                windows.append(window)
            }
        }
        return windows
    }

    /// Filters out AX elements that aren't real, user-facing windows. Some apps (e.g. Arc, Electron)
    /// expose helper/off-screen elements through `kAXWindowsAttribute`; without this they show up as
    /// phantom entries in the switcher. Keeps `AXWindow` elements with a standard/dialog subrole and a
    /// non-degenerate frame.
    nonisolated private static func isEligibleWindow(_ element: AXUIElement) -> Bool {
        // Must be a window role.
        if let role = copyStringAttribute(element, kAXRoleAttribute), role != (kAXWindowRole as String) {
            return false
        }

        // Reject non-window subroles when a subrole is reported (allow a missing/transient subrole —
        // some real windows briefly report none or `AXDialog` at launch or when minimized).
        if let subrole = copyStringAttribute(element, kAXSubroleAttribute),
            subrole != (kAXStandardWindowSubrole as String), subrole != (kAXDialogSubrole as String)
        {
            return false
        }

        // Reject only a *confirmed* zero-size phantom window. If the size can't be read — which can
        // happen for a window on another Space — keep it rather than risk dropping a real window
        // (e.g. a fullscreen window on a different desktop).
        var sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
            let sizeValue = sizeRef, CFGetTypeID(sizeValue) == AXValueGetTypeID()
        {
            var size = CGSize.zero
            if AXValueGetValue(sizeValue as! AXValue, .cgSize, &size), size.width < 1 || size.height < 1 {
                return false
            }
        }
        return true
    }

    nonisolated private static func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else {
            return nil
        }
        return ref as? String
    }

    /// Builds a `Window` from a live element, reading its `CGWindowID` and title.
    nonisolated private static func makeWindow(_ element: AXUIElement, pid: pid_t) -> Window? {
        var windowId = CGWindowID(0)
        guard _AXUIElementGetWindow(element, &windowId) == .success else { return nil }
        let title = try? AXAttributes(element).title
        return Window(id: windowId, pid: pid, title: title ?? nil, element: element)
    }

    /// The window child elements directly exposed by the application element, if any.
    nonisolated private static func windowElements(of appElement: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &ref) == .success,
            let elements = ref as? [AXUIElement]
        else {
            return []
        }
        return elements
    }

    /// Finds the `AXUIElement` for a specific window id by brute-forcing remote tokens. This is the
    /// only way to obtain an AX element for a window on *another* Space (including a fullscreen
    /// desktop), where `kAXWindowsAttribute` — which only lists the current Space — comes up empty.
    /// Mirrors AltTab's `otherSpaceViaBruteForce` route.
    nonisolated static func axElement(pid: pid_t, matchingWindowId wid: CGWindowID) -> AXUIElement? {
        var remoteToken = Data(count: 20)
        remoteToken.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        remoteToken.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        remoteToken.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f_636f)) { Data($0) })

        // Iterate the full id space bounded by a wall-clock budget, not a fixed ceiling: a long-lived
        // app assigns high, sparse ids (Arc's fullscreen window at 66445 exceeds any small cap). We
        // early-exit the instant a candidate's wid matches, so within the budget we reach sparse high
        // ids. Mirrors AltTab's `windowByBruteForce`.
        let start = DispatchTime.now()
        for axUiElementId: AXUIElementID in 0..<AXUIElementID.max {
            remoteToken.replaceSubrange(12..<20, with: withUnsafeBytes(of: axUiElementId) { Data($0) })
            if let element = _AXUIElementCreateWithRemoteToken(remoteToken as CFData)?.takeRetainedValue() {
                var elementWid = CGWindowID(0)
                if _AXUIElementGetWindow(element, &elementWid) == .success, elementWid == wid {
                    return element
                }
            }
            if DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                > UInt64(bruteForceBudgetMs * 1_000_000)
            {
                break
            }
        }
        return nil
    }

    /// Brute-force discovery returning the live window elements: iterates `AXUIElementID`s via the
    /// private `_AXUIElementCreateWithRemoteToken`, keeping standard-window / dialog elements. This
    /// finds windows the app doesn't expose through `kAXWindowsAttribute` (e.g. across Spaces).
    nonisolated private static func bruteForceWindowElements(_ pid: pid_t) -> [AXUIElement] {
        var remoteToken = Data(count: 20)
        remoteToken.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        remoteToken.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        remoteToken.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f_636f)) { Data($0) })

        var elements = [AXUIElement]()
        // Bounded by a wall-clock budget rather than a fixed id ceiling, so windows with high, sparse
        // `AXUIElementID`s (long-lived apps) are still reachable. Mirrors AltTab's `bruteForceElements`.
        let start = DispatchTime.now()
        for axUiElementId: AXUIElementID in 0..<AXUIElementID.max {
            remoteToken.replaceSubrange(12..<20, with: withUnsafeBytes(of: axUiElementId) { Data($0) })
            if let axUiElement = _AXUIElementCreateWithRemoteToken(remoteToken as CFData)?.takeRetainedValue(),
                let attributes = try? AXAttributes(axUiElement),
                [kAXStandardWindowSubrole, kAXDialogSubrole].contains(attributes.subrole)
            {
                elements.append(axUiElement)
            }
            if DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                > UInt64(bruteForceBudgetMs * 1_000_000)
            {
                break
            }
        }

        return elements
    }

}
