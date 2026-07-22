import Cocoa
import CoreGraphics
import os

/// Focuses a window reliably — including a native-fullscreen window on another Space — using the
/// window-server front-switch technique proven by AltTab and yabai, hardened against the specific
/// glitches those projects documented:
///
/// - Runs the whole sequence on a background serial queue: Accessibility / window-server calls block,
///   and running them on the main thread while a Space animates causes stutter.
/// - Synthetic "make key" event fills its 16-byte location field with `0xFF` (yabai/AltTab's proven
///   all-ones "hit-tests to nothing" value) in a `0x100` buffer. Encoding a real `CGPoint(-1,-1)` here
///   instead mis-decoded to ≈(0,0) window-relative and clicked a Chromium/new-Outlook window's
///   top-left close control (the "Outlook closes then reopens" bug); the wider buffer also avoids a
///   macOS 14.7.4+ over-read crash.
/// - Re-resolves a stale `AXUIElement` (Electron rebuilds its a11y tree, so a cached element goes
///   dead and `AXRaise` silently no-ops — the "sometimes doesn't switch" symptom; AltTab #5586).
/// - Restores the origin Space's front process, which the global front-switch clobbers (AltTab #4507).
/// - Defers the mouse-centering warp until after the Space transition, wrapped in cursor
///   (dis)association, because warping mid-animation jumps the cursor and freezes input ~0.25s.
enum WindowActivator {

    nonisolated private static let queue = DispatchQueue(
        label: "com.bearforge.hither.window-activation", qos: .userInitiated)

    nonisolated private static let connection = CGSMainConnectionID()

    /// Focuses `window`, then (if requested) centers the mouse in it once any Space transition
    /// settles. Call on the main actor; the heavy work runs off-main.
    /// `originFrontPidOverride` lets a caller that has already stolen focus (the command palette
    /// activates Hither to type) supply the app that was frontmost BEFORE — so the origin-Space front
    /// repair (AltTab #4507) restores the user's real prior app rather than Hither.
    @MainActor
    static func activate(_ window: Window, centerMouse: Bool, originFrontPidOverride: pid_t? = nil) {
        let originFrontPid = originFrontPidOverride ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pid = window.pid
        let wid = window.id

        queue.async {
            let targetSpace = spaceId(of: wid)
            // "Crossed" means a Space transition is actually needed. A window is NOT crossed when its
            // Space is already visible on the display that OWNS it — most importantly a second window on
            // another monitor: with "Displays have separate Spaces" (the macOS default) it has a
            // different Space id than the focused display, but it's already on screen, so it must be an
            // in-place focus. Classifying it as crossed sent it to `directFocus`, whose
            // originSpace==targetSpace guard returned success having focused nothing — the "second Arc
            // window doesn't get focused, only the mouse moves" bug.
            let targetVisibleOnOwnDisplay: Bool = {
                guard let targetSpace, let uuid = SpaceManager.displayUUID(forSpace: targetSpace)
                else { return false }
                return SLSManagedDisplayGetCurrentSpace(connection, uuid as CFString) == targetSpace
            }()
            let crossed = targetSpace != nil && !targetVisibleOnOwnDisplay

            // Classify the target Space FIRST, before any element resolve. A fullscreen app in its own
            // Space (e.g. Conductor) can NEVER commit the slide via `directFocus`'s raise — the app goes
            // frontmost but the display doesn't move — so we go STRAIGHT to the swipe engine. Doing this
            // before the (up-to-~350ms brute-force) element resolve and the un-minimize (which a
            // fullscreen window never needs) means "find then slide" with zero dead pause, even on the
            // first switch to a never-harvested fullscreen window. macOS owns the transition animation.
            if crossed, let targetSpace, SLSSpaceGetType(connection, targetSpace) == 4 {
                Log.activate.info("cross-space fullscreen target wid=\(wid) space=\(targetSpace); swipe directly")
                SpaceManager.switchToSpaceContaining(
                    wid: wid, originFrontPid: originFrontPid, skipDirectFocus: true)
                if centerMouse { centerCursor(in: window, deferForSpaceSwitch: true) }
                return
            }

            // Resolve the element UP FRONT (before the front-switch). Prefer the element cached at
            // discovery; fall back to a budgeted brute-force resolve for an off-Space window. For a
            // cross-Space target the AXRaise below is itself part of what commits the Space transition,
            // so it must fire immediately after the front-switch — no poll (the old poll waited for the
            // Space to switch *before* raising, inverting the causality; #4507/#5586).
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

            if crossed, let targetSpace, let displayUUID = SpaceManager.displayUUID(forSpace: targetSpace) {
                // Ordinary (non-fullscreen) cross-Space window: move the screen with the INSTANT,
                // animation-free swipe (the SAME path the fullscreen target above takes) so a desktop
                // switch no longer shows macOS's diagonal slide — matching the fullscreen/same-Space
                // experience. THEN focus the specific window: its Space is now current, so `directFocus`
                // takes its already-on-Space branch (front + make-key + raise + main, no second slide),
                // which is what actually raises the intended window on a multi-window desktop (a bare
                // swipe only moves the Space, leaving whatever was frontmost there). If the swipe didn't
                // land (rare dropped gesture), `directFocus`'s cross-Space path still commits as a fallback.
                Log.activate.debug("cross-space wid=\(wid) targetSpace=\(targetSpace) display=\(displayUUID, privacy: .public)")
                SpaceManager.switchToSpaceContaining(
                    wid: wid, originFrontPid: originFrontPid, skipDirectFocus: true)
                directFocus(
                    wid: wid, pid: pid, element: element,
                    targetSpace: targetSpace, displayUUID: displayUUID, originFrontPid: originFrontPid)
            } else {
                // Same-Space (or the hosting Space is unknown): the proven inline front-switch +
                // make-key + raise, with a stale-element retry (Electron rebuilds its a11y node).
                var psn = ProcessSerialNumber()
                let psnOk = getProcessSerialNumber(pid, &psn) == noErr
                Log.activate.debug("same-space wid=\(wid) element=\(element != nil) psnOk=\(psnOk)")
                if psnOk {
                    _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
                    makeKeyWindow(&psn, wid)
                    if let element {
                        var raised = element
                        if AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .invalidUIElement,
                            let fresh = Window.resolveElement(pid: pid, wid: wid, bruteForce: true)
                        {
                            AXUIElementPerformAction(fresh, kAXRaiseAction as CFString)
                            raised = fresh
                        }
                        // Move the app's key/main window designation to THIS window. `AXRaise` only
                        // reorders z-index; when the app is already frontmost (a second window of the
                        // same app), setting main/focused is what actually shifts focus to it.
                        focusWindowElement(raised)
                    }
                } else {
                    NSRunningApplication(processIdentifier: pid)?.activate()
                }
            }

            if centerMouse {
                // Defer the warp past the in-flight Space animation for a cross-Space focus; no poll
                // happened, so the transition may still be settling.
                centerCursor(in: window, deferForSpaceSwitch: crossed)
            }
        }
    }

    /// Moves the app's key/main window designation to a specific window element. `AXRaise` only changes
    /// z-order; for an already-frontmost app (a second window of the same app) this is what actually
    /// shifts keyboard focus to the target window. Window-level `kAXMain`/`kAXFocused` are settable
    /// (unlike the frequently read-only app-level `kAXMainWindow`); `kAXFocused` is best-effort.
    nonisolated private static func focusWindowElement(_ element: AXUIElement) {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }

    /// Focuses a window by id + pid off-main, synchronously (window-server front + make-key + raise),
    /// with no mouse-centering. Used by `SpaceManager` for the direct, no-flash jump to a Space that
    /// hosts a window: focusing that window makes macOS slide straight to its Space in one transition
    /// instead of swiping through the intermediates. Pass the cached element when available.
    ///
    /// CRITICAL ORDERING (the fix for the 17/21 "did not land" fallbacks): the `AXRaise` is coupled to
    /// the `_SLPSSetFrontProcessWithOptions` `userGenerated` front intent and only COMMITS the diagonal
    /// Space slide when it fires *immediately* after the front-switch. The prior implementation fired
    /// the front-switch, THEN spent up to ~1s brute-forcing the element, THEN raised — by which point
    /// the front intent had lapsed and the raise no-op'd (the flashing swipe fallback). This version
    /// resolves the element FIRST (mirroring `activate`), so front-switch → make-key → raise fire
    /// back-to-back with no work in between, even for a heavy app whose element took ~1s to resolve.
    ///
    /// Returns `true` iff the Space transition actually COMMITTED (verified against the target
    /// display's current Space becoming the intended `targetSpace`). A `false` return means the caller
    /// should fall back to the swipe. Whenever the front-switch fired — on BOTH the committed and the
    /// give-up paths — it repairs the origin Space's remembered front app, which that front-switch
    /// clobbers globally (AltTab #4507). When no element resolves at all it returns `false` WITHOUT
    /// performing the front-switch, so there is nothing to restore.
    ///
    /// `targetSpace` / `displayUUID` are the caller's INTENDED destination (the Space it wants the
    /// display to show) and the display that owns it. We verify the commit against that display's
    /// current Space (`SLSManagedDisplayGetCurrentSpace` — the same per-display source `SpaceManager`
    /// trusts, NOT the connection-global `CGSGetActiveSpace`, which need not track a secondary
    /// display), and we never trust the window's *own* reported Space (a sticky/all-Spaces window can
    /// report the current Space and spoof a "success" that never moved). `originFrontPid` is captured
    /// on the main actor by the caller (AppKit's `frontmostApplication` is not documented thread-safe).
    @discardableResult
    nonisolated static func directFocus(
        wid: CGWindowID, pid: pid_t, element: AXUIElement?,
        targetSpace: CGSSpaceID, displayUUID: String, originFrontPid: pid_t?
    ) -> Bool {
        var psn = ProcessSerialNumber()
        guard getProcessSerialNumber(pid, &psn) == noErr else {
            NSRunningApplication(processIdentifier: pid)?.activate()
            return false
        }

        // Resolve the committing element FIRST, before any front-switch. Prefer the cached one;
        // otherwise brute-force with the GENEROUS switch budget (a user-initiated switch can afford
        // ~1s) — this is what rescues off-Space / fullscreen / heavy-app windows whose sparse
        // `AXUIElementID` the 350ms discovery scan can't reach. If nothing resolves, bail WITHOUT the
        // front-switch (nothing to restore) so the caller swipes.
        let wasCached = element != nil
        guard
            var resolved = element
                ?? Window.resolveElement(
                    pid: pid, wid: wid, bruteForce: true,
                    budgetMs: SystemWindowFinder.switchResolveBudgetMs)
        else {
            Log.space.info("directFocus no element resolved (wid=\(wid) pid=\(pid)); caller will swipe")
            return false
        }
        // Cache the brute-forced element forever, so the NEXT switch to this Space is a guaranteed
        // `cachedElement=true` hit (the only 100%-reliable path) with no brute-force cost.
        if !wasCached { SystemWindowFinder.storeElement(resolved, for: wid) }

        // Remember the origin Space (of the TARGET display) BEFORE the global front-switch clobbers its
        // remembered front, so we can repair it and detect whether the transition committed. `origin
        // FrontPid` was captured on the main actor by the caller.
        let originSpace = SLSManagedDisplayGetCurrentSpace(connection, displayUUID as CFString)

        // Already showing the destination (a sticky/all-Spaces window, or a caller that reached here
        // without a real Space transition needed). Don't return success having focused NOTHING (the old
        // multi-display no-op bug) — do the in-place focus (front + key + raise + main) and report done.
        if targetSpace == originSpace {
            // We never leave this (already-visible) Space, so there is NO cross-Space front clobber to
            // repair — calling `restoreOriginFront` here would set this Space's front back to the prior
            // app and undo the focus we just applied. Just focus the window in place and report done.
            // Mirror the cross-Space path's single re-resolve: a stale (Electron-rebuilt) element makes
            // the first raise no-op, so re-resolve once, re-cache, and retry before focusing.
            _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
            makeKeyWindow(&psn, wid)
            if AXUIElementPerformAction(resolved, kAXRaiseAction as CFString) == .invalidUIElement,
                let fresh = Window.resolveElement(
                    pid: pid, wid: wid, bruteForce: true,
                    budgetMs: SystemWindowFinder.switchResolveBudgetMs)
            {
                SystemWindowFinder.storeElement(fresh, for: wid)
                resolved = fresh
                AXUIElementPerformAction(resolved, kAXRaiseAction as CFString)
            }
            focusWindowElement(resolved)
            return true
        }

        // Fire the sequence with the element ALREADY in hand, then verify the commit; retry once with a
        // freshly re-resolved element (the app — e.g. Electron — may have rebuilt the window's a11y node
        // so the first raise no-op'd, AltTab #5586). Each attempt is front-switch → make-key → raise,
        // back-to-back with no work in between so the raise stays coupled to the front intent.
        let maxAttempts = 2
        var committed = false
        for attempt in 0..<maxAttempts {
            _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
            makeKeyWindow(&psn, wid)
            if AXUIElementPerformAction(resolved, kAXRaiseAction as CFString) == .invalidUIElement,
                let fresh = Window.resolveElement(
                    pid: pid, wid: wid, bruteForce: true,
                    budgetMs: SystemWindowFinder.switchResolveBudgetMs)
            {
                SystemWindowFinder.storeElement(fresh, for: wid)
                resolved = fresh
                AXUIElementPerformAction(resolved, kAXRaiseAction as CFString)
            }

            // Verify the commit against the TARGET DISPLAY's current Space — never the window's own
            // reported Space. The window server slides within a few frames when the raise commits;
            // ~250ms per attempt is generous and far cheaper than the old dead 700ms wait then swipe.
            if waitForDisplaySpace(target: targetSpace, displayUUID: displayUUID, timeoutMs: 250) {
                // Move key/main to the specific window now that its Space is showing.
                focusWindowElement(resolved)
                committed = true
                break
            }
            Log.space.info("directFocus raised (wid=\(wid) wasCached=\(wasCached) attempt=\(attempt)) but Space did not commit (target=\(targetSpace))")

            // Not committed. Re-resolve a fresh element for the retry (stale a11y tree).
            if attempt < maxAttempts - 1,
                let fresh = Window.resolveElement(
                    pid: pid, wid: wid, bruteForce: true,
                    budgetMs: SystemWindowFinder.switchResolveBudgetMs)
            {
                SystemWindowFinder.storeElement(fresh, for: wid)
                resolved = fresh
            }
        }

        // Repair the origin Space's remembered front app in BOTH outcomes: the global front-switch
        // clobbered it whether or not the Space ended up committing, so on the success (cross-Space)
        // path — not just the give-up path — we must restore it, or returning to the origin Space later
        // shows the wrong frontmost app (AltTab #4507; the regression `activate` also guards against).
        restoreOriginFront(originFrontPid: originFrontPid, originSpace: originSpace, targetPid: pid)
        return committed
    }

    /// Polls the TARGET DISPLAY's current Space (`SLSManagedDisplayGetCurrentSpace` — per-display,
    /// unlike the connection-global `CGSGetActiveSpace`) until it equals `target` or the budget
    /// elapses. Returns whether the target Space became current on that display.
    nonisolated private static func waitForDisplaySpace(
        target: CGSSpaceID, displayUUID: String, timeoutMs: Int
    ) -> Bool {
        let uuid = displayUUID as CFString
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if SLSManagedDisplayGetCurrentSpace(connection, uuid) == target { return true }
            usleep(10_000)
        }
        return SLSManagedDisplayGetCurrentSpace(connection, uuid) == target
    }

    /// Repairs the origin Space's remembered front process after a `_SLPSSetFrontProcessWithOptions`
    /// front-switch that did NOT end up committing a Space transition (so we stayed on the origin
    /// Space). Mirrors the origin-restore in `activate`; skipped when the origin front was already the
    /// target pid or unknown.
    nonisolated private static func restoreOriginFront(
        originFrontPid: pid_t?, originSpace: CGSSpaceID, targetPid: pid_t
    ) {
        guard let originFrontPid, originFrontPid != targetPid else { return }
        var originPsn = ProcessSerialNumber()
        if getProcessSerialNumber(originFrontPid, &originPsn) == noErr {
            SLSSpaceSetFrontPSN(connection, originSpace, originPsn)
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
        // Location: fill the 16-byte location field with 0xFF — AltTab's proven "off-frame, hit-tests
        // to nothing" value. Writing an actual `CGPoint(-1,-1)` here (two Float64) risks mis-encoding to
        // ≈(0,0) window-relative and landing a real click on a Chromium/new-Outlook window's top-left
        // traffic-light/close control — the "Outlook closes then reopens" bug. 0xFF is layout-agnostic.
        for i in 0..<0x10 { bytes[0x20 + i] = 0xFF }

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
