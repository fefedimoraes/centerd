import ColorSync
import CoreGraphics
import Foundation
import os

/// Reads multi-display Mission Control Space topology and executes instant Dock-swipe transitions
/// as a reliable fallback for native-fullscreen Spaces and off-Space windows whose `AXRaise`
/// does not commit a Space switch.
nonisolated enum SpaceNavigator {

    struct DisplaySpaces {
        let uuid: String
        let orderedSpaceIds: [CGSSpaceID]
    }

    private static let connection = CGSMainConnectionID()

    /// Returns the display UUID that owns `space`, if found.
    static func displayUUID(forSpace space: CGSSpaceID) -> String? {
        return displaySpaces().first(where: { $0.orderedSpaceIds.contains(space) })?.uuid
    }

    /// Returns the Space ID hosting `wid`, if known.
    static func spaceId(of wid: CGWindowID) -> CGSSpaceID? {
        guard
            let spaces = CGSCopySpacesForWindows(connection, 7, [wid] as CFArray)?
                .takeRetainedValue() as? [NSNumber]
        else { return nil }
        return spaces.first?.uint64Value
    }

    /// Returns `true` when `space` is already the visible Space on the display that owns it.
    static func isSpaceVisible(_ space: CGSSpaceID) -> Bool {
        guard let uuid = displayUUID(forSpace: space) else { return false }
        return SLSManagedDisplayGetCurrentSpace(connection, uuid as CFString) == space
    }

    /// Returns `true` when `space` is a native-fullscreen Space (`SLSSpaceGetType == 4`).
    static func isFullscreenSpace(_ space: CGSSpaceID) -> Bool {
        return SLSSpaceGetType(connection, space) == 4
    }

    /// Switches the display owning `targetSpace` to `targetSpace` via instant high-velocity Dock
    /// swipes, falling back to confirmed per-step swipes if the burst under- or over-shoots.
    /// Runs synchronously off-main (may briefly sleep while waiting for WindowServer settlement).
    @discardableResult
    static func switchToSpace(_ targetSpace: CGSSpaceID) -> Bool {
        guard let context = displaySpaces().first(where: { $0.orderedSpaceIds.contains(targetSpace) }) else {
            Log.spaces.warning("Target space \(targetSpace) not found on any managed display")
            return false
        }

        let ordered = context.orderedSpaceIds
        var current = SLSManagedDisplayGetCurrentSpace(connection, context.uuid as CFString)
        guard current != targetSpace else { return true }

        // Dock-swipe events act on the display containing the cursor.
        warpCursorToDisplayCenter(uuid: context.uuid)

        // 1. Instant multi-step burst (skips Mission Control animation and intermediate flashes).
        if let currentIndex = ordered.firstIndex(of: current),
            let targetIndex = ordered.firstIndex(of: targetSpace)
        {
            let steps = abs(targetIndex - currentIndex)
            let direction: Double = targetIndex > currentIndex ? 1.0 : -1.0
            postDockSwipe(direction: direction, steps: steps)

            if let landed = waitForStableSpace(displayUUID: context.uuid, from: current, timeoutMs: 850) {
                current = landed
                harvestSpace(current)
                if current == targetSpace {
                    Log.spaces.debug("Reached space \(targetSpace) via instant burst (\(steps) step(s))")
                    return true
                }
            }
        }

        // 2. Confirmed per-step refinement in case a cold WindowServer dropped part of the burst.
        let maxSteps = ordered.count + 2
        var performed = 0
        while current != targetSpace && performed < maxSteps {
            guard let currentIndex = ordered.firstIndex(of: current),
                let targetIndex = ordered.firstIndex(of: targetSpace)
            else { return false }

            let direction: Double = targetIndex > currentIndex ? 1.0 : -1.0
            var landed: CGSSpaceID?
            for _ in 0..<3 {
                postDockSwipe(direction: direction, steps: 1)
                if let settled = waitForStableSpace(displayUUID: context.uuid, from: current, timeoutMs: 850) {
                    landed = settled
                    break
                }
                usleep(120_000)
            }

            guard let nextSpace = landed else {
                Log.spaces.error("Space transition stalled at \(current) targeting \(targetSpace)")
                return false
            }
            current = nextSpace
            harvestSpace(current)
            performed += 1
        }

        return current == targetSpace
    }

    // MARK: - Private helpers

    private static func displaySpaces() -> [DisplaySpaces] {
        guard let rawDisplays = CGSCopyManagedDisplaySpaces(connection) as? [NSDictionary] else {
            return []
        }
        return rawDisplays.compactMap { dict in
            guard let uuid = dict["Display Identifier"] as? String else { return nil }
            let spaces =
                (dict["Spaces"] as? [NSDictionary])?
                .compactMap { ($0["id64"] as? NSNumber)?.uint64Value } ?? []
            guard !spaces.isEmpty else { return nil }
            return DisplaySpaces(uuid: uuid, orderedSpaceIds: spaces)
        }
    }

    /// Posts synthetic Dock-swipe gesture events (`FLT_TRUE_MIN` progress + high velocity) that
    /// traverse Spaces without slow Mission Control animation.
    private static func postDockSwipe(direction: Double, steps: Int) {
        let count = max(steps, 1)
        let progress = direction * Double(Float.leastNonzeroMagnitude)
        let velocity = direction * 2_000.0 * Double(count)

        for _ in 0..<count {
            for phase: Int64 in [1, 2, 4] {
                guard let event = CGEvent(source: nil) else { continue }
                setIntField(event, 55, 30)  // kCGSEventDockControl
                setIntField(event, 110, 23)  // Dock swipe HID gesture
                setIntField(event, 123, 1)  // Horizontal axis
                setIntField(event, 132, phase)  // Began / changed / ended
                setDoubleField(event, 124, progress)
                setDoubleField(event, 129, velocity)
                setDoubleField(event, 130, velocity)
                event.post(tap: .cgSessionEventTap)
            }
        }
    }

    private static func setIntField(_ event: CGEvent, _ rawField: UInt32, _ value: Int64) {
        guard let field = CGEventField(rawValue: rawField) else { return }
        event.setIntegerValueField(field, value: value)
    }

    private static func setDoubleField(_ event: CGEvent, _ rawField: UInt32, _ value: Double) {
        guard let field = CGEventField(rawValue: rawField) else { return }
        event.setDoubleValueField(field, value: value)
    }

    private static func waitForStableSpace(
        displayUUID: String,
        from origin: CGSSpaceID,
        timeoutMs: Int
    ) -> CGSSpaceID? {
        let cfUUID = displayUUID as CFString
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000

        var current = origin
        while DispatchTime.now().uptimeNanoseconds < deadline {
            current = SLSManagedDisplayGetCurrentSpace(connection, cfUUID)
            if current != origin { break }
            usleep(10_000)
        }
        guard current != origin else { return nil }

        var previous = current
        while DispatchTime.now().uptimeNanoseconds < deadline {
            usleep(16_000)
            let next = SLSManagedDisplayGetCurrentSpace(connection, cfUUID)
            if next == previous { return next }
            previous = next
        }
        return previous
    }

    private static func warpCursorToDisplayCenter(uuid: String) {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else { return }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else { return }

        for displayId in displays {
            guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayId)?.takeRetainedValue(),
                let displayUUID = CFUUIDCreateString(nil, cfUUID) as String?,
                displayUUID == uuid
            else { continue }

            let bounds = CGDisplayBounds(displayId)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
            CGWarpMouseCursorPosition(center)
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
            return
        }
    }

    /// Harvests `kAXWindowsAttribute` elements for apps visible on the newly-landed Space so
    /// subsequent switches to this Space hit the persistent cache directly.
    private static func harvestSpace(_ spaceId: CGSSpaceID) {
        var setTags = 0
        var clearTags = 0
        guard
            let wids = CGSCopyWindowsWithOptionsAndTags(
                connection,
                0,
                [spaceId] as CFArray,
                0x2,
                &setTags,
                &clearTags
            ) as? [CGWindowID],
            !wids.isEmpty,
            let result = SLSWindowQueryWindows(connection, wids as CFArray, Int32(wids.count))?.takeRetainedValue(),
            let iterator = SLSWindowQueryResultCopyWindows(result)?.takeRetainedValue()
        else { return }

        let selfPid = getpid()
        var pids = Set<pid_t>()
        while SLSWindowIteratorAdvance(iterator) {
            let pid = SLSWindowIteratorGetPID(iterator)
            if pid != selfPid { pids.insert(pid) }
        }
        WindowDiscovery.harvestCurrentSpace(pids: Array(pids))
    }
}
