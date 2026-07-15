import Cocoa
import CoreGraphics

/// Focuses a window reliably — including a native-fullscreen window on another Space — using the
/// window-server front-switch technique proven by AltTab and yabai, hardened against the specific
/// glitches those projects documented:
///
/// - Runs the whole sequence on a background serial queue: Accessibility / window-server calls block,
///   and running them on the main thread while a Space animates causes stutter.
/// - Synthetic "make key" event uses an off-frame click point `(-1,-1)` and a `0x100` buffer. A
///   `(0,0)`/content click lands on fullscreen UI (Electron traffic-light region) and causes the
///   double-switch bounce (AltTab #5381); the wider buffer avoids a macOS 14.7.4+ over-read crash.
/// - Re-resolves a stale `AXUIElement` (Electron rebuilds its a11y tree, so a cached element goes
///   dead and `AXRaise` silently no-ops — the "sometimes doesn't switch" symptom; AltTab #5586).
/// - Restores the origin Space's front process, which the global front-switch clobbers (AltTab #4507).
/// - Defers the mouse-centering warp until after the Space transition, wrapped in cursor
///   (dis)association, because warping mid-animation jumps the cursor and freezes input ~0.25s.
enum WindowActivator {

    nonisolated private static let queue = DispatchQueue(
        label: "com.fefedimoraes.centerd.window-activation", qos: .userInitiated)

    nonisolated private static let connection = CGSMainConnectionID()

    /// Focuses `window`, then (if requested) centers the mouse in it once any Space transition
    /// settles. Call on the main actor; the heavy work runs off-main.
    @MainActor
    static func activate(_ window: Window, centerMouse: Bool) {
        let originFrontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pid = window.pid
        let wid = window.id

        queue.async {
            let spaceBefore = CGSGetActiveSpace(connection)
            let targetSpace = spaceId(of: wid)
            let crossed = targetSpace != nil && targetSpace != spaceBefore

            // Resolve the element UP FRONT (before the front-switch). Prefer the element cached at
            // discovery; fall back to a budgeted brute-force resolve for an off-Space window. For a
            // cross-Space fullscreen target the AXRaise below is itself part of what commits the Space
            // transition, so it must fire immediately after the front-switch — no poll (the old poll
            // waited for the Space to switch *before* raising, inverting the causality; #4507/#5586).
            let element = window.axElement() ?? Window.resolveElement(pid: pid, wid: wid, bruteForce: true)

            // Un-minimize first so the raise can commit the switch.
            if let element {
                var minimizedRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimizedRef)
                    == .success, (minimizedRef as? Bool) == true
                {
                    AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
            }

            // Front the process + window via the window server, make it key, then raise immediately.
            var psn = ProcessSerialNumber()
            if getProcessSerialNumber(pid, &psn) == noErr {
                _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
                makeKeyWindow(&psn, wid)
                if let element {
                    // Stale-element retry: the app may have silently rebuilt the window's a11y node
                    // (Electron), so the cached element is dead and the raise no-ops. Re-resolve a
                    // fresh element by wid (brute-force) and retry the raise once (AltTab #5586).
                    if AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .invalidUIElement,
                        let fresh = Window.resolveElement(pid: pid, wid: wid, bruteForce: true)
                    {
                        AXUIElementPerformAction(fresh, kAXRaiseAction as CFString)
                    }
                }
            } else {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }

            // Undo the global front-switch's clobber of the origin Space's remembered front app.
            if crossed, let originFrontPid, originFrontPid != pid {
                var originPsn = ProcessSerialNumber()
                if getProcessSerialNumber(originFrontPid, &originPsn) == noErr {
                    SLSSpaceSetFrontPSN(connection, spaceBefore, originPsn)
                }
            }

            if centerMouse {
                // Defer the warp past the in-flight Space animation for a cross-Space focus; no poll
                // happened, so the transition may still be settling.
                centerCursor(in: window, deferForSpaceSwitch: crossed)
            }
        }
    }

    /// The Space id hosting the given window, or `nil` if unknown.
    nonisolated private static func spaceId(of wid: CGWindowID) -> CGSSpaceID? {
        guard
            let spaces = CGSCopySpacesForWindows(connection, 7, [wid] as CFArray)?
                .takeRetainedValue() as? [NSNumber]
        else { return nil }
        return spaces.first?.uint64Value
    }

    /// Synthesizes a left mouse-down/up addressed to the window by id, at an off-frame point so it
    /// becomes key without clicking any content. Byte layout per yabai / AltTab.
    nonisolated private static func makeKeyWindow(
        _ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ wid: CGWindowID
    ) {
        var windowId = wid
        var bytes = [UInt8](repeating: 0, count: 0x100)  // over-allocate; record length stays 0xf8
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: &windowId) { raw in
            for i in 0..<MemoryLayout<UInt32>.size { bytes[0x3c + i] = raw[i] }
        }
        // Window-relative click point (-1, -1): off-frame, hit-tests to nothing, so no content click.
        var point = CGPoint(x: -1, y: -1)
        withUnsafeBytes(of: &point) { raw in
            for i in 0..<raw.count { bytes[0x20 + i] = raw[i] }
        }

        bytes[0x08] = 0x01  // left mouse down
        SLPSPostEventRecordTo(psn, &bytes)
        bytes[0x08] = 0x02  // left mouse up
        SLPSPostEventRecordTo(psn, &bytes)
    }

    /// Warps the cursor to the window center, deferred past the Space transition when one is in
    /// flight and wrapped in cursor (dis)association so it lands cleanly without the input freeze.
    nonisolated private static func centerCursor(in window: Window, deferForSpaceSwitch: Bool) {
        let warp = {
            guard let frame = window.frame() else { return }
            CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
            CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        }
        if deferForSpaceSwitch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: warp)
        } else {
            DispatchQueue.main.async(execute: warp)
        }
    }

}
