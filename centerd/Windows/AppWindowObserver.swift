import ApplicationServices
import CoreFoundation
import CoreGraphics
import Foundation

/// Delegate receiving live per-application Accessibility lifecycle events on the main actor.
@MainActor
protocol AppWindowObserverDelegate: AnyObject {
    func observerNeedsReconcile(pid: pid_t)
    func observerFocusChanged(pid: pid_t, wid: CGWindowID)
    func observerWindowDestroyed(pid: pid_t, wid: CGWindowID)
    func observerTitleChanged(pid: pid_t, wid: CGWindowID, title: String?)
    func observerMinimizedChanged(pid: pid_t, wid: CGWindowID, isMinimized: Bool)
}

/// Manages a single `AXObserver` attached to the main run loop for one tracked application.
@MainActor
final class AppWindowObserver {

    let pid: pid_t
    private let appElement: AXUIElement
    private var observer: AXObserver?
    private weak var delegate: AppWindowObserverDelegate?

    /// Retains observed window elements so `kAXUIElementDestroyedNotification` (whose element is
    /// already dead and cannot be queried for its `CGWindowID`) can be matched via `CFEqual`.
    private var observedWindows: [CGWindowID: AXUIElement] = [:]

    private static let appNotifications: [CFString] = [
        kAXWindowCreatedNotification as CFString,
        kAXFocusedWindowChangedNotification as CFString,
        kAXApplicationActivatedNotification as CFString,
    ]

    private static let windowNotifications: [CFString] = [
        kAXUIElementDestroyedNotification as CFString,
        kAXTitleChangedNotification as CFString,
        kAXWindowMiniaturizedNotification as CFString,
        kAXWindowDeminiaturizedNotification as CFString,
    ]

    init?(pid: pid_t, delegate: AppWindowObserverDelegate) {
        self.pid = pid
        self.delegate = delegate
        self.appElement = AXUIElementCreateApplication(pid)

        var created: AXObserver?
        guard AXObserverCreate(pid, appWindowObserverCallback, &created) == .success, let created else {
            return nil
        }
        self.observer = created

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.appNotifications {
            AXObserverAddNotification(created, appElement, notification, refcon)
        }
    }

    func invalidate() {
        guard let observer else { return }
        for notification in Self.appNotifications {
            AXObserverRemoveNotification(observer, appElement, notification)
        }
        for (_, element) in observedWindows {
            for notification in Self.windowNotifications {
                AXObserverRemoveNotification(observer, element, notification)
            }
        }
        observedWindows.removeAll()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
    }

    /// Attaches per-window notifications (idempotent per `wid`; rolls back on partial failure so
    /// lazily-built Electron AX trees retry cleanly on the next reconcile).
    func observeWindow(wid: CGWindowID, element: AXUIElement) {
        guard let observer, observedWindows[wid] == nil else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var attachedAll = true
        for notification in Self.windowNotifications {
            let status = AXObserverAddNotification(observer, element, notification, refcon)
            if status != .success && status != .notificationAlreadyRegistered {
                attachedAll = false
            }
        }
        if attachedAll {
            observedWindows[wid] = element
        } else {
            for notification in Self.windowNotifications {
                AXObserverRemoveNotification(observer, element, notification)
            }
        }
    }

    func unobserveWindow(wid: CGWindowID) {
        guard let observer, let element = observedWindows.removeValue(forKey: wid) else { return }
        for notification in Self.windowNotifications {
            AXObserverRemoveNotification(observer, element, notification)
        }
    }

    // MARK: - Callback handling

    fileprivate func handle(element: AXUIElement, notification: String) {
        guard let delegate else { return }
        switch notification {
        case kAXWindowCreatedNotification:
            // Reconcile through SkyLight rather than blindly trusting AX create events, which
            // fire for transient Chromium/Electron popovers and helper surfaces.
            delegate.observerNeedsReconcile(pid: pid)

        case kAXFocusedWindowChangedNotification:
            guard let wid = WindowDiscovery.windowId(of: element) else { return }
            delegate.observerFocusChanged(pid: pid, wid: wid)

        case kAXApplicationActivatedNotification:
            delegate.observerNeedsReconcile(pid: pid)

        case kAXUIElementDestroyedNotification:
            guard let wid = observedWindows.first(where: { CFEqual($0.value, element) })?.key else {
                delegate.observerNeedsReconcile(pid: pid)
                return
            }
            unobserveWindow(wid: wid)
            delegate.observerWindowDestroyed(pid: pid, wid: wid)

        case kAXTitleChangedNotification:
            guard let wid = WindowDiscovery.windowId(of: element) else { return }
            let title = WindowDiscovery.readTitle(of: element)
            delegate.observerTitleChanged(pid: pid, wid: wid, title: title)

        case kAXWindowMiniaturizedNotification:
            guard let wid = WindowDiscovery.windowId(of: element) else { return }
            delegate.observerMinimizedChanged(pid: pid, wid: wid, isMinimized: true)

        case kAXWindowDeminiaturizedNotification:
            guard let wid = WindowDiscovery.windowId(of: element) else { return }
            delegate.observerMinimizedChanged(pid: pid, wid: wid, isMinimized: false)

        default:
            break
        }
    }
}

nonisolated private let appWindowObserverCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let target = Unmanaged<AppWindowObserver>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    MainActor.assumeIsolated {
        target.handle(element: element, notification: name)
    }
}
