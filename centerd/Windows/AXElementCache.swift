import ApplicationServices
import CoreGraphics
import Foundation

/// Thread-safe process-wide caches shared across off-main window discovery, Space harvesting,
/// and activation:
/// - `AXUIElement` cache keyed by `CGWindowID` (reused when windows move off-Space or fullscreen).
/// - Last-known-title cache keyed by `CGWindowID` (preserves titles across Space switches).
/// - Set of PIDs for which `AXManualAccessibility` has been enabled (forces lazy Chromium/Electron
///   processes to materialize real, raiseable AX window nodes).
nonisolated final class AXElementCache: @unchecked Sendable {

    static let shared = AXElementCache()

    private let lock = NSLock()
    private var elements: [CGWindowID: AXUIElement] = [:]
    private var titles: [CGWindowID: String] = [:]
    private var manualAXPids = Set<pid_t>()

    private init() {}

    // MARK: - AXUIElement cache

    func element(for wid: CGWindowID) -> AXUIElement? {
        lock.lock()
        defer { lock.unlock() }
        return elements[wid]
    }

    func store(element: AXUIElement, for wid: CGWindowID) {
        lock.lock()
        elements[wid] = element
        lock.unlock()
    }

    func store(elements map: [CGWindowID: AXUIElement]) {
        guard !map.isEmpty else { return }
        lock.lock()
        for (wid, element) in map {
            elements[wid] = element
        }
        lock.unlock()
    }

    func forgetWindow(wid: CGWindowID) {
        lock.lock()
        elements.removeValue(forKey: wid)
        titles.removeValue(forKey: wid)
        lock.unlock()
    }

    // MARK: - Title cache

    func title(for wid: CGWindowID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return titles[wid]
    }

    @discardableResult
    func store(title: String, for wid: CGWindowID) -> String {
        guard !title.isEmpty else { return title }
        lock.lock()
        titles[wid] = title
        lock.unlock()
        return title
    }

    // MARK: - Lazy Chromium/Electron AX tree enablement

    /// Idempotently sets `AXManualAccessibility = true` on `pid` with a bounded messaging timeout
    /// so Chromium/Electron applications build live Accessibility trees rather than leaving
    /// `kAXWindowsAttribute` empty. Safe no-op on native apps.
    @discardableResult
    func enableManualAccessibility(pid: pid_t) -> Bool {
        lock.lock()
        let inserted = manualAXPids.insert(pid).inserted
        lock.unlock()
        guard inserted else { return false }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 1.0)
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return true
    }

    /// Evicts cached elements, titles, and manual-AX state when a tracked app exits or is removed.
    func forgetProcess(pid: pid_t, windowIds: some Sequence<CGWindowID>) {
        lock.lock()
        manualAXPids.remove(pid)
        for wid in windowIds {
            elements.removeValue(forKey: wid)
            titles.removeValue(forKey: wid)
        }
        lock.unlock()
    }
}
