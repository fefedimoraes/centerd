import Cocoa
import CoreGraphics
import os

/// Switches to a Space (desktop or native-fullscreen app) by its left-to-right Mission Control
/// position, SIP-free. Spaces are enumerated in order via `CGSCopyManagedDisplaySpaces`; the screen
/// is moved by synthesizing yabai's Dock-swipe gesture ONE Space at a time toward the target and
/// confirming each landing via `SLSManagedDisplayGetCurrentSpace` (per-display) before the next
/// step. The gesture traverses fullscreen Spaces in Mission Control order, so desktop and fullscreen
/// targets use the same path. Needs only Accessibility permission (no SIP disable, no scripting
/// addition, no event tap).
///
/// MULTI-DISPLAY: positions are numbered by flattening every display's Spaces, but the Dock-swipe
/// gesture acts on the cursor's display only. So the traversal is scoped to the display that OWNS
/// the target Space: the cursor is warped to that display's center first (matching yabai's
/// `space_manager_focus_space_using_gesture`), the traversal uses that display's own ordered Space
/// list, and each step is confirmed against that display's current Space via
/// `SLSManagedDisplayGetCurrentSpace` (not the connection-global `CGSGetActiveSpace`).
enum SpaceManager {

    /// The number of Spaces (desktops + fullscreen apps) available, for validating bindings.
    nonisolated static var spaceCount: Int {
        orderedSpaceIds(CGSMainConnectionID()).count
    }

    /// A read-only, left-to-right ordered description of every live Space, for the Settings UI to
    /// ground desktop rows in reality (how many desktops exist, which are fullscreen, which is
    /// current). Pure read of the same window-server topology `switchToPosition` uses — never focuses
    /// or mutates anything, so it can't hit the focus-self crash class. Returns `[]` if the private
    /// read yields nothing (e.g. Accessibility not yet granted), so the UI can degrade gracefully.
    struct SpaceInfo: Identifiable {
        let position: Int
        let isFullscreen: Bool
        let isCurrent: Bool
        /// For a fullscreen Space, the localized name of the app filling it (e.g. "Safari"); `nil` for
        /// a plain desktop or when the owning app can't be resolved. Lets the UI name fullscreen rows
        /// instead of a generic "Fullscreen app".
        var appName: String? = nil
        /// The owning app's bundle id (fullscreen only), so the UI can show its real icon.
        var bundleId: String? = nil
        /// 0-based left-to-right display index this Space lives on, for multi-display grouping.
        var displayIndex: Int = 0
        var id: Int { position }
    }

    nonisolated static func orderedSpaces() -> [SpaceInfo] {
        let cid = CGSMainConnectionID()
        var result = [SpaceInfo]()
        var position = 0
        for (displayIndex, ctx) in displayContexts(cid).enumerated() {
            let current = SLSManagedDisplayGetCurrentSpace(cid, ctx.uuid as CFString)
            for sid in ctx.orderedIds {
                position += 1
                let isFullscreen = SLSSpaceGetType(cid, sid) == 4  // 4 = fullscreen (verified vs. yabai)
                var appName: String?
                var bundleId: String?
                // Resolve the fullscreen app's identity from its owning window's pid (read-only; never
                // focuses/mutates, so it stays clear of the focus-self crash class).
                if isFullscreen, let win = firstWindow(cid: cid, onSpace: sid) {
                    let app = NSRunningApplication(processIdentifier: win.pid)
                    appName = app?.localizedName
                    bundleId = app?.bundleIdentifier
                }
                result.append(
                    SpaceInfo(
                        position: position,
                        isFullscreen: isFullscreen,
                        isCurrent: sid == current,
                        appName: appName,
                        bundleId: bundleId,
                        displayIndex: displayIndex))
            }
        }
        return result
    }

    /// Moves the SCREEN to the Space at the given 1-based left-to-right Mission Control position by
    /// swiping one Space at a time toward it, confirming each landing before the next swipe. Works
    /// for desktop AND fullscreen targets. Runs off the main thread (it sleeps). Returns whether the
    /// target was reached.
    /// `skipDirectFocus` bypasses the fast-path `directFocus` attempt below and goes straight to the
    /// swipe engine. The app-switch caller (`WindowActivator.activate`) sets it when it has already
    /// tried `directFocus` (non-fullscreen cross-Space) or deliberately skipped it (a fullscreen target,
    /// whose raise can never commit the slide) — so this method must NOT re-attempt the same doomed
    /// front-switch+raise, which is what made a Conductor switch pause ~1–2s before finally swiping.
    @discardableResult
    nonisolated static func switchToPosition(
        _ position: Int, originFrontPid: pid_t? = nil, skipDirectFocus: Bool = false
    ) -> Bool {
        let cid = CGSMainConnectionID()
        let flat = orderedSpaceIds(cid)
        guard position >= 1, position <= flat.count else {
            Log.space.error("position=\(position) out of range (count=\(flat.count))")
            return false
        }
        let target = flat[position - 1]

        // Find which display owns the target Space and use ITS ordered list + ITS current Space.
        // The global CGSGetActiveSpace and the Dock-swipe both bind to the cursor's display only.
        guard let ctx = displayContexts(cid).first(where: { $0.orderedIds.contains(target) }) else {
            Log.space.error("target=\(target) belongs to no display; abort")
            return false
        }
        let ids = ctx.orderedIds
        warpCursorToDisplay(uuid: ctx.uuid)

        var current = SLSManagedDisplayGetCurrentSpace(cid, ctx.uuid as CFString)
        let localPosition = ids.firstIndex(of: target).map { $0 + 1 } ?? -1
        Log.space.debug(
            "switchToPosition \(position) target=\(target) display=\(ctx.uuid, privacy: .public) local=\(localPosition) active(before)=\(current) count=\(flat.count)")
        guard target != current else {
            Log.space.debug("position=\(position) already current=\(current)")
            return true
        }

        // FAST PATH (no flash): if the target Space hosts a window, focus it — macOS slides DIRECTLY
        // to that Space in a single transition, skipping every intermediate desktop (which is what
        // caused the "multiple screen flashes" when jumping e.g. 1 -> 9). Only a genuinely empty
        // desktop falls through to the step-by-step swipe below.
        if !skipDirectFocus, let win = firstWindow(cid: cid, onSpace: target) {
            let element = SystemWindowFinder.cachedElement(for: win.id)
            Log.space.debug("direct-focus wid=\(win.id) pid=\(win.pid) cachedElement=\(element != nil)")
            // `directFocus` now resolves the element BEFORE the front-switch and internally VERIFIES the
            // commit (the AXRaise, fired immediately after the front-switch, is what commits the one-shot
            // diagonal slide). A `true` return means the target Space is already active — no separate
            // 700ms verify needed. A `false` return means either no element resolved or the raise didn't
            // commit; drop straight to the swipe (which lands once and harvests the element for next time).
            if WindowActivator.directFocus(
                wid: win.id, pid: win.pid, element: element,
                targetSpace: target, displayUUID: ctx.uuid, originFrontPid: originFrontPid)
            {
                harvestCurrentSpace(cid: cid, space: target)
                Log.space.info("reached target=\(target) via direct focus (no flash)")
                return true
            }
            current = SLSManagedDisplayGetCurrentSpace(cid, ctx.uuid as CFString)
            Log.space.info("direct focus did not commit (now=\(current)); falling back to swipe")
            if current == target {
                harvestCurrentSpace(cid: cid, space: target)
                return true
            }
        }

        // INSTANT FALLBACK (flash-free): fire all N Dock-swipes back-to-back with near-zero
        // (`FLT_TRUE_MIN`) progress + step-scaled velocity — the ISS/InstantSpaceSwitcher recipe — so
        // the WindowServer commits the whole traversal with NO Mission Control animation. The old
        // one-Space-at-a-time confirmed loop is precisely what FORCED every intermediate Space to fully
        // render (the reported flash); firing the burst without per-step confirmation removes it. We
        // verify only the final landing; if the burst under/over-shot (rare — a dropped gesture on a
        // cold WindowServer), the confirmed per-step loop below finishes precisely.
        if let ci = ids.firstIndex(of: current), let ti = ids.firstIndex(of: target) {
            let burstSteps = abs(ti - ci)
            let sign: Double = ti > ci ? 1 : -1
            Log.space.debug("instant swipe from=\(current)(#\(ci)) toward=\(target)(#\(ti)) steps=\(burstSteps)")
            postSwipe(sign: sign, steps: burstSteps)
            if let landed = waitForStableSpace(cid: cid, display: ctx.uuid, from: current, timeoutMs: 900) {
                current = landed
                if current == target {
                    harvestCurrentSpace(cid: cid, space: target)
                    Log.space.info("reached target=\(target) via instant swipe (no flash) in \(burstSteps) step(s)")
                    return true
                }
                Log.space.info("instant swipe landed short at \(current); refining per-step")
            } else {
                Log.space.info("instant swipe produced no motion; refining per-step")
            }
        }

        var steps = 0
        let maxSteps = ids.count + 2  // hard bound so a dropped/overshooting gesture can't loop forever
        while current != target {
            guard let ci = ids.firstIndex(of: current), let ti = ids.firstIndex(of: target) else {
                Log.space.error("lost track current=\(current) target=\(target); abort")
                return false
            }
            let sign: Double = ti > ci ? 1 : -1  // re-evaluate direction from live indices every step

            // Re-post a few times before giving up: the high-velocity swipe skips the Mission Control
            // animation, but the first swipe from a cold WindowServer — or one that lands while a
            // previous (esp. fullscreen) transition is still animating — can be silently dropped. A
            // single drop must not strand the traversal ("focus changes but the screen doesn't move").
            var landed: CGSSpaceID?
            for attempt in 0..<3 {
                Log.space.debug("step \(steps) attempt \(attempt) from=\(current)(#\(ci)) toward=\(target)(#\(ti)) sign=\(sign)")
                postSwipe(sign: sign, steps: 1)
                if let s = waitForStableSpace(cid: cid, display: ctx.uuid, from: current, timeoutMs: 900) {
                    landed = s
                    break
                }
                usleep(120_000)  // let a residual Mission Control animation settle, then re-issue
            }
            guard let now = landed else {
                Log.space.error("step stalled at \(current) after retries; abort")
                return false
            }
            current = now
            Log.space.debug("step \(steps) landed active(now)=\(current)")
            // Harvest the window elements of each Space we pass THROUGH: the first time we ever visit a
            // heavy/fullscreen Space (even via this flashing fallback) we cache its window's element,
            // so the NEXT switch there is a guaranteed `cachedElement=true` no-flash direct jump.
            harvestCurrentSpace(cid: cid, space: current)

            steps += 1
            if steps > maxSteps {
                Log.space.error("exceeded maxSteps at \(current); abort")
                return false
            }
        }
        Log.space.info("reached target=\(target) active(final)=\(current) in \(steps) step(s)")
        return true
    }

    /// The UUID of the display whose Mission Control ordering contains `space`, or `nil`. Lets the
    /// app-switch cross-Space focus verify the slide against the right display (via
    /// `WindowActivator.directFocus`), not the connection-global active Space.
    nonisolated static func displayUUID(forSpace space: CGSSpaceID) -> String? {
        let cid = CGSMainConnectionID()
        return displayContexts(cid).first(where: { $0.orderedIds.contains(space) })?.uuid
    }

    /// Slides the screen to the Space that hosts `wid`, reusing the proven positional swipe engine.
    /// This is the app-switch fallback for a cross-Space target whose plain focus/raise can't commit
    /// the slide — notably a fullscreen app in its own Space (e.g. Conductor), where `AXRaise` makes
    /// the app frontmost but the display never moves. Returns whether the target Space was reached.
    /// Runs off the main thread (it swipes and sleeps).
    @discardableResult
    nonisolated static func switchToSpaceContaining(
        wid: CGWindowID, originFrontPid: pid_t?, skipDirectFocus: Bool = false
    ) -> Bool {
        let cid = CGSMainConnectionID()
        guard
            let spaces = CGSCopySpacesForWindows(cid, 7, [wid] as CFArray)?.takeRetainedValue()
                as? [NSNumber], let target = spaces.first?.uint64Value
        else {
            Log.space.error("switchToSpaceContaining wid=\(wid): no hosting Space")
            return false
        }
        let flat = orderedSpaceIds(cid)
        guard let idx = flat.firstIndex(of: target) else {
            Log.space.error("switchToSpaceContaining wid=\(wid): Space \(target) not in ordering")
            return false
        }
        return switchToPosition(idx + 1, originFrontPid: originFrontPid, skipDirectFocus: skipDirectFocus)
    }

    /// Display dictionaries from `CGSCopyManagedDisplaySpaces`, ordered so the MAIN display (the one
    /// carrying the menu bar, `CGMainDisplayID()`) comes FIRST, then the remaining displays physically
    /// left-to-right by `CGDisplayBounds().origin.x`. This makes positions 1..N the MAIN display's
    /// Spaces and keeps them STABLE regardless of other displays: a Space added on a LEFT secondary
    /// display is numbered AFTER the main display's Spaces instead of shifting 1..N (which used to move
    /// the main screen's shortcuts). The main display is matched by its "Display Identifier" UUID (not a
    /// (0,0) origin), so it stays correct even if the main display isn't at the global origin.
    /// Single-display setups skip sorting entirely to preserve the working path.
    nonisolated private static func orderedDisplayDicts(_ cid: CGSConnectionID) -> [NSDictionary] {
        let displays = CGSCopyManagedDisplaySpaces(cid) as? [NSDictionary] ?? []
        guard displays.count > 1 else { return displays }
        let mainUUID = mainDisplayUUID()
        return displays.sorted { a, b in
            let aid = a["Display Identifier"] as? String
            let bid = b["Display Identifier"] as? String
            let aIsMain = mainUUID != nil && aid == mainUUID
            let bIsMain = mainUUID != nil && bid == mainUUID
            if aIsMain != bIsMain { return aIsMain }  // main display sorts before all others
            let ax = aid.map { boundsForDisplay(uuid: $0).origin.x } ?? 0
            let bx = bid.map { boundsForDisplay(uuid: $0).origin.x } ?? 0
            return ax < bx
        }
    }

    /// The "Display Identifier" UUID string of the main (menu-bar) display, in the same format as the
    /// `CGSCopyManagedDisplaySpaces` dicts and `boundsForDisplay`. `nil` if unresolvable (extremely
    /// rare) — callers then fall back to pure left-to-right order.
    nonisolated private static func mainDisplayUUID() -> String? {
        guard let cfuuid = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, cfuuid) as String
    }

    /// All Space ids across displays in Mission Control left-to-right order (desktops + fullscreen).
    /// Derived from the SAME `displayContexts` that the Settings UI (`orderedSpaces()`) and the
    /// owning-display lookup use, so UI row N and the Space that `switchToPosition(N)` targets are
    /// provably the same Space — a display dict without a "Display Identifier" is dropped by both,
    /// rather than counted here but skipped there (which would desync the numbering).
    nonisolated private static func orderedSpaceIds(_ cid: CGSConnectionID) -> [CGSSpaceID] {
        displayContexts(cid).flatMap { $0.orderedIds }
    }

    /// A level-0 (ordinary) window on the given Space to focus for a direct, no-flash jump, with its
    /// owning pid. PREFERS a window whose `AXUIElement` is already cached — that is the only
    /// 100%-reliable path (the raise commits the Space slide immediately, no switch-time brute-force
    /// that may fail and fall back to the flashing swipe). Falls back to the first candidate window
    /// when none on the Space is cached. Returns `nil` for an empty desktop.
    nonisolated private static func firstWindow(cid: CGSConnectionID, onSpace sid: CGSSpaceID)
        -> (id: CGWindowID, pid: pid_t)?
    {
        var setTags = 0
        var clearTags = 0
        let widsRaw = CGSCopyWindowsWithOptionsAndTags(
            cid, 0, [sid] as CFArray, 0x2, &setTags, &clearTags)
        guard let wids = widsRaw as? [CGWindowID], !wids.isEmpty else { return nil }

        let selfPid = getpid()
        // Guard the optional window-server results: a NULL return (transient failure) would crash on a
        // forced `.takeRetainedValue()`, and this path now runs on every landed Space (incl. each
        // intermediate) and every fullscreen Space on tab open, so the NULL case is worth handling.
        guard let result = SLSWindowQueryWindows(cid, wids as CFArray, Int32(wids.count))?.takeRetainedValue(),
            let iterator = SLSWindowQueryResultCopyWindows(result)?.takeRetainedValue()
        else { return nil }
        var largestCandidate: (id: CGWindowID, pid: pid_t)?
        var largestArea: CGFloat = -1
        while SLSWindowIteratorAdvance(iterator) {
            guard SLSWindowIteratorGetLevel(iterator) == 0 else { continue }
            // Root windows only — skip Chromium/Electron child strips/helpers, which are level-0 too
            // but raise to nothing (focusing one is a dead raise → the flashing swipe fallback).
            guard SLSWindowIteratorGetParentID(iterator) == 0 else { continue }
            let pid = SLSWindowIteratorGetPID(iterator)
            // Never pick Hither's OWN windows (its Settings/onboarding window is a level-0 window on
            // the current Space). Focusing/raising our own window mid-layout crashed AppKit, and it's
            // never the intended target — fall through so the caller swipes instead.
            if pid == selfPid { continue }
            let wid = SLSWindowIteratorGetWindowID(iterator)
            // A cached element is the guaranteed no-flash jump — take the first such window immediately.
            if SystemWindowFinder.cachedElement(for: wid) != nil {
                return (wid, pid)
            }
            // Otherwise remember the largest-area root window — for a fullscreen/desktop Space that's
            // the real content window, not an incidental small panel.
            let area = SLSWindowIteratorGetBounds(iterator).map { $0.width * $0.height } ?? 0
            if area > largestArea {
                largestArea = area
                largestCandidate = (wid, pid)
            }
        }
        return largestCandidate
    }

    /// One display's UUID and its Spaces in left-to-right Mission Control order.
    private struct DisplayContext {
        let uuid: String
        let orderedIds: [CGSSpaceID]
    }

    /// Per-display topology from `CGSCopyManagedDisplaySpaces`. Each display dict carries a
    /// "Display Identifier" (UUID string) and a "Spaces" array of { "id64": … } in order.
    nonisolated private static func displayContexts(_ cid: CGSConnectionID) -> [DisplayContext] {
        orderedDisplayDicts(cid).compactMap { d in
            guard let uuid = d["Display Identifier"] as? String else { return nil }
            let ids =
                (d["Spaces"] as? [NSDictionary])?
                .compactMap { ($0["id64"] as? NSNumber)?.uint64Value } ?? []
            return DisplayContext(uuid: uuid, orderedIds: ids)
        }
    }

    /// Global (top-left origin) bounds of the display with the given UUID, or `.zero` if not found.
    nonisolated private static func boundsForDisplay(uuid: String) -> CGRect {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return .zero }
        var dids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &dids, &count)
        for did in dids {
            guard let cfuuid = CGDisplayCreateUUIDFromDisplayID(did)?.takeRetainedValue() else { continue }
            if CFUUIDCreateString(nil, cfuuid) as String == uuid { return CGDisplayBounds(did) }
        }
        return .zero
    }

    /// Moves the cursor to the center of the target display so the Dock-swipe (which acts on the
    /// display under the cursor) routes there. No-op if the cursor is already on that display, so a
    /// single-monitor setup is undisturbed. Wrapped in cursor (dis)association like WindowActivator.
    nonisolated private static func warpCursorToDisplay(uuid: String) {
        let bounds = boundsForDisplay(uuid: uuid)
        guard bounds != .zero else { return }
        let loc = CGEvent(source: nil)?.location ?? .zero
        guard !bounds.contains(loc) else { return }
        CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
        CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        usleep(20_000)  // let the warp register before the first swipe
    }

    /// Posts `steps` Dock-swipe gestures in `sign` direction (+1 = right) back-to-back with NO delay,
    /// each advancing one Space. The "instant" trick (proven by jurplel/InstantSpaceSwitcher): a
    /// progress of `±FLT_TRUE_MIN` (the smallest non-zero float, effectively 0) paired with a high,
    /// step-scaled velocity makes the WindowServer commit each transition WITHOUT the Mission Control
    /// slide animation — that is what makes a multi-Space jump flash-free instead of visibly sliding
    /// through every intermediate desktop. Each gesture MUST be a three-phase sequence
    /// began(1)/changed(2)/ended(4); with only began+ended Mission Control mis-fires (ISS's note).
    ///
    /// macOS 26 requirement (Jorvik "When the Stars Align"): a session-level `CGEventTap` must be
    /// registered or these posted events are silently discarded — Hither's `ShortcutTap` provides it.
    nonisolated private static func postSwipe(sign: Double, steps: Int) {
        let count = max(steps, 1)
        // FLT_TRUE_MIN as a Double: the near-zero progress that makes the switch instant.
        let progress = sign * Double(Float.leastNonzeroMagnitude)
        let velocity = sign * 2000.0 * Double(count)
        for _ in 0..<count {
            for phase: Int64 in [1, 2, 4] {  // began, changed, ended — chained, no delay
                guard let event = CGEvent(source: nil) else { continue }

                func setInt(_ field: UInt32, _ value: Int64) {
                    guard let f = CGEventField(rawValue: field) else { return }
                    event.setIntegerValueField(f, value: value)
                }
                func setDouble(_ field: UInt32, _ value: Double) {
                    guard let f = CGEventField(rawValue: field) else { return }
                    event.setDoubleValueField(f, value: value)
                }

                setInt(55, 30)  // kCGSEventTypeField = kCGSEventDockControl
                setInt(110, 23)  // gesture HID type = dock swipe
                setInt(123, 1)  // horizontal motion
                setInt(132, phase)  // gesture phase (began/changed/ended)
                setDouble(124, progress)  // swipe progress: FLT_TRUE_MIN => instant, no animation
                setDouble(129, velocity)  // velocity X (step-scaled) skips the animation
                setDouble(130, velocity)  // velocity Y
                event.post(tap: .cgSessionEventTap)
            }
        }
    }

    /// Caches — via the cheap current-Space `kAXWindows` read — the AX elements of every app owning a
    /// window on the just-landed `sid` (which must be the display's current Space when called). This is
    /// the deterministic cure for the flashing fallback: the only 100%-reliable element source is a
    /// window seen while its Space is current, and a heavy/fullscreen window (high sparse
    /// `AXUIElementID`, unreachable by the switch-time linear brute-force) only becomes current when the
    /// user lands on its Space. Harvesting here means a Space flashes AT MOST ONCE per session — the
    /// next visit is a proven `cachedElement=true` no-flash direct jump. Read-only; never focuses self.
    nonisolated private static func harvestCurrentSpace(cid: CGSConnectionID, space sid: CGSSpaceID) {
        let pids = pidsOnSpace(cid: cid, onSpace: sid)
        guard !pids.isEmpty else { return }
        SystemWindowFinder.harvestCurrentSpace(pids: pids)
    }

    /// The distinct owning pids of the ordinary windows on the given Space (excluding Hither's own).
    nonisolated private static func pidsOnSpace(cid: CGSConnectionID, onSpace sid: CGSSpaceID) -> [pid_t] {
        var setTags = 0
        var clearTags = 0
        let widsRaw = CGSCopyWindowsWithOptionsAndTags(
            cid, 0, [sid] as CFArray, 0x2, &setTags, &clearTags)
        guard let wids = widsRaw as? [CGWindowID], !wids.isEmpty else { return [] }
        let selfPid = getpid()
        // Guard the optional window-server results (see `firstWindow`): a NULL return would crash a
        // forced unwrap, and `harvestCurrentSpace` invokes this on every landed Space.
        guard let result = SLSWindowQueryWindows(cid, wids as CFArray, Int32(wids.count))?.takeRetainedValue(),
            let iterator = SLSWindowQueryResultCopyWindows(result)?.takeRetainedValue()
        else { return [] }
        var pids = Set<pid_t>()
        while SLSWindowIteratorAdvance(iterator) {
            let pid = SLSWindowIteratorGetPID(iterator)
            if pid != selfPid { pids.insert(pid) }
        }
        return Array(pids)
    }

    /// Waits for the target display's current Space to change from `from` and then stop changing
    /// (two consecutive equal reads), so the next swipe isn't fired into a still-animating Mission
    /// Control. Returns the landed Space id, or `nil` on timeout.
    nonisolated private static func waitForStableSpace(
        cid: CGSConnectionID, display uuid: String, from: CGSSpaceID, timeoutMs: Int
    ) -> CGSSpaceID? {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
        // Phase 1: wait for the swipe to take effect.
        var now = from
        while DispatchTime.now().uptimeNanoseconds < deadline {
            now = SLSManagedDisplayGetCurrentSpace(cid, uuid as CFString)
            if now != from { break }
            usleep(10_000)
        }
        guard now != from else { return nil }
        // Phase 2: wait until the transition settles before allowing the next swipe.
        var last = now
        while DispatchTime.now().uptimeNanoseconds < deadline {
            usleep(16_000)  // one 60Hz frame; the high-velocity swipe has no animation to outrun
            let s = SLSManagedDisplayGetCurrentSpace(cid, uuid as CFString)
            if s == last { return s }
            last = s
        }
        return last
    }
}
