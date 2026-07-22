import Cocoa

/// One `AXObserver` for a single (configured) application, feeding window lifecycle + title changes
/// into the `WindowRegistry` so the model stays live without an on-demand scan at switch time.
///
/// App-level notifications (window created, focus changed, app activated) are observed on the
/// application element; per-window notifications (destroyed, title changed, minimize/de-minimize) are
/// added to each window element as it is discovered and removed when it dies. The AX observer's
/// run-loop source is added to the MAIN run loop in `.commonModes`, so callbacks fire on the main
/// thread (matching `WindowRegistry`'s main-actor isolation) even while a menu/panel is tracking.
@MainActor
final class AppWindowObserver {

    let pid: pid_t
    private let appElement: AXUIElement
    private var observer: AXObserver?
    private weak var registry: WindowRegistry?

    /// Window elements we've attached per-window notifications to, keyed by window id. Needed because
    /// a `kAXUIElementDestroyed` element is already dead — it can't be mapped to a wid — so we match it
    /// against these by identity (`CFEqual`) to learn which window closed.
    private var windowElements: [CGWindowID: AXUIElement] = [:]

    private static let appNotifications =
        [
            kAXWindowCreatedNotification,
            kAXFocusedWindowChangedNotification,
            kAXApplicationActivatedNotification,
        ] as [CFString]

    private static let windowNotifications =
        [
            kAXUIElementDestroyedNotification,
            kAXTitleChangedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
        ] as [CFString]

    init?(pid: pid_t, registry: WindowRegistry) {
        self.pid = pid
        self.registry = registry
        self.appElement = AXUIElementCreateApplication(pid)

        var created: AXObserver?
        guard AXObserverCreate(pid, axObserverCallback, &created) == .success, let created else {
            return nil
        }
        self.observer = created

        CFRunLoopAddSource(
            CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.appNotifications {
            AXObserverAddNotification(created, appElement, notification, refcon)
        }
    }

    // No custom `deinit`: the registry always calls `invalidate()` (on app quit / de-configure)
    // before releasing the observer, so the run-loop source and notifications are already torn down
    // and `observer` is nil by the time this is deallocated. (Avoids a `MainActor.assumeIsolated`
    // teardown in deinit, which isn't guaranteed to run on the main actor.)

    /// Removes all notifications and the run-loop source. Safe to call more than once.
    func invalidate() {
        guard let observer else { return }
        for notification in Self.appNotifications {
            AXObserverRemoveNotification(observer, appElement, notification)
        }
        for (_, element) in windowElements {
            for notification in Self.windowNotifications {
                AXObserverRemoveNotification(observer, element, notification)
            }
        }
        windowElements.removeAll()
        CFRunLoopRemoveSource(
            CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = nil
    }

    /// Starts observing a specific window element for destroy/title/minimize (idempotent per wid).
    /// Records the window as observed only if the notifications actually attached — otherwise (e.g. a
    /// Chromium/Electron a11y tree not fully built yet) it rolls back and leaves the wid unrecorded so
    /// the next reconcile retries, rather than pinning it to the reconcile-only path forever.
    func observeWindow(_ wid: CGWindowID, element: AXUIElement) {
        guard let observer, windowElements[wid] == nil else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var attached = true
        for notification in Self.windowNotifications {
            let err = AXObserverAddNotification(observer, element, notification, refcon)
            if err != .success && err != .notificationAlreadyRegistered { attached = false }
        }
        if attached {
            windowElements[wid] = element
        } else {
            for notification in Self.windowNotifications {
                AXObserverRemoveNotification(observer, element, notification)
            }
        }
    }

    /// Stops observing a window (on close, or when the registry drops it).
    func unobserveWindow(_ wid: CGWindowID) {
        guard let observer, let element = windowElements.removeValue(forKey: wid) else { return }
        for notification in Self.windowNotifications {
            AXObserverRemoveNotification(observer, element, notification)
        }
    }

    // MARK: - Callback handling (main thread)

    fileprivate func handle(element: AXUIElement, notification: String) {
        guard let registry else { return }
        switch notification {
        case kAXWindowCreatedNotification:
            // Do NOT add the created element directly — it may be a Chromium/Ghostty child/helper
            // surface (title-bar strip, popover) that the authoritative window-server filter rejects.
            // Trigger a debounced reconcile so the new window is admitted only if it passes that
            // filter; a burst of create events (an app opening several surfaces) collapses to one scan.
            registry.scheduleReconcile(pid: pid)

        case kAXFocusedWindowChangedNotification:
            guard let wid = Self.windowId(of: element), wid != 0 else { return }
            registry.focusChanged(pid: pid, wid: wid)

        case kAXApplicationActivatedNotification:
            registry.scheduleReconcile(pid: pid)

        case kAXUIElementDestroyedNotification:
            // The element is dead; match it against our tracked window elements by identity.
            guard let wid = windowElements.first(where: { CFEqual($0.value, element) })?.key else {
                // Unmatched — likely a rebuilt (Electron) element whose real close we can't map here.
                // Reconcile so the authoritative scan drops it instead of leaving a phantom.
                registry.scheduleReconcile(pid: pid)
                return
            }
            unobserveWindow(wid)
            registry.windowRemoved(pid: pid, wid: wid)

        case kAXTitleChangedNotification:
            guard let wid = Self.windowId(of: element), wid != 0 else { return }
            registry.titleChanged(pid: pid, wid: wid, title: Self.title(of: element))

        case kAXWindowMiniaturizedNotification:
            guard let wid = Self.windowId(of: element), wid != 0 else { return }
            registry.minimizedChanged(pid: pid, wid: wid, minimized: true)

        case kAXWindowDeminiaturizedNotification:
            guard let wid = Self.windowId(of: element), wid != 0 else { return }
            registry.minimizedChanged(pid: pid, wid: wid, minimized: false)

        default:
            break
        }
    }

    /// The `CGWindowID` backing an AX window element, or `nil` if it can't be read (e.g. a dead element).
    nonisolated static func windowId(of element: AXUIElement) -> CGWindowID? {
        var wid = CGWindowID(0)
        return _AXUIElementGetWindow(element, &wid) == .success ? wid : nil
    }

    /// The window's current AX title, or `nil` when empty/unavailable.
    nonisolated static func title(of element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &ref) == .success,
            let title = ref as? String, !title.isEmpty
        else { return nil }
        return title
    }
}

/// C callback for `AXObserverCreate`. A `@convention(c)` closure constant (not a plain global func,
/// which the main-actor-by-default module would isolate and refuse to convert to a C pointer). It
/// captures nothing; it recovers the owning `AppWindowObserver` from the refcon and dispatches on the
/// main actor (the observer's run-loop source lives on the main run loop, so this already runs there).
private let axObserverCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let target = Unmanaged<AppWindowObserver>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated {
        target.handle(element: element, notification: notification as String)
    }
}
