import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import os

/// Protocol abstracting window activation & cursor centering for unit testing.
@MainActor
public protocol WindowActivating {
    func activate(_ window: AppWindow, centerMouse: Bool)
}

/// Reliably focuses a window across Spaces, displays, and native-fullscreen Spaces off the main
/// thread using `_SLPSSetFrontProcessWithOptions` + synthetic make-key + `AXRaise`, repairing
/// origin-Space front ownership and falling back to instant Space navigation when required.
@MainActor
public final class SystemWindowActivator: WindowActivating {

    nonisolated private static let activationQueue = DispatchQueue(
        label: "com.fefedimoraes.centerd.window-activation",
        qos: .userInitiated
    )
    nonisolated private static let connection = CGSMainConnectionID()

    public init() {}

    public func activate(_ window: AppWindow, centerMouse: Bool) {
        let originFrontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        Self.activationQueue.async {
            Self.performActivation(window: window, centerMouse: centerMouse, originFrontPid: originFrontPid)
        }
    }

    // MARK: - Off-main activation pipeline

    nonisolated private static func performActivation(
        window: AppWindow,
        centerMouse: Bool,
        originFrontPid: pid_t?
    ) {
        let pid = window.pid
        let wid = window.id

        let targetSpace = SpaceNavigator.spaceId(of: wid)
        let targetVisible = targetSpace.map(SpaceNavigator.isSpaceVisible) ?? true
        let needsSpaceSwitch = targetSpace != nil && !targetVisible

        // 1. Native-fullscreen cross-Space target: jump via SpaceNavigator directly so we don't
        //    burn ~1s brute-forcing an uncached fullscreen element whose AXRaise won't slide.
        if needsSpaceSwitch, let targetSpace, SpaceNavigator.isFullscreenSpace(targetSpace) {
            Log.activator.debug("Cross-Space fullscreen focus wid=\(wid) space=\(targetSpace)")
            SpaceNavigator.switchToSpace(targetSpace)
            let element =
                window.axElement
                ?? AXElementCache.shared.element(for: wid)
                ?? WindowDiscovery.currentSpaceElement(pid: pid, wid: wid)
            focusInPlace(wid: wid, pid: pid, element: element)
            if centerMouse {
                centerCursor(in: window, deferForSpaceSwitch: true)
            }
            return
        }

        // 2. Resolve AXUIElement up front so front-switch + make-key + AXRaise execute back-to-back.
        let resolvedElement =
            window.axElement
            ?? AXElementCache.shared.element(for: wid)
            ?? WindowDiscovery.resolveElement(
                pid: pid,
                wid: wid,
                allowBruteForce: needsSpaceSwitch,
                budgetMs: WindowDiscovery.switchBruteForceBudgetMs
            )

        // Un-minimize before raising so macOS allows focus and Space transition.
        if let resolvedElement, WindowDiscovery.readIsMinimized(resolvedElement) {
            AXUIElementSetAttributeValue(resolvedElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        if needsSpaceSwitch, let targetSpace, let displayUUID = SpaceNavigator.displayUUID(forSpace: targetSpace) {
            let committed = focusCrossSpace(
                wid: wid,
                pid: pid,
                element: resolvedElement,
                targetSpace: targetSpace,
                displayUUID: displayUUID,
                originFrontPid: originFrontPid
            )
            if !committed {
                Log.activator.debug("Direct cross-Space raise did not commit for wid=\(wid); using SpaceNavigator")
                SpaceNavigator.switchToSpace(targetSpace)
                let landedElement = resolvedElement ?? WindowDiscovery.currentSpaceElement(pid: pid, wid: wid)
                focusInPlace(wid: wid, pid: pid, element: landedElement)
            }
        } else {
            focusInPlace(wid: wid, pid: pid, element: resolvedElement)
        }

        if centerMouse {
            centerCursor(in: window, deferForSpaceSwitch: needsSpaceSwitch)
        }
    }

    nonisolated private static func focusInPlace(wid: CGWindowID, pid: pid_t, element: AXUIElement?) {
        var psn = ProcessSerialNumber()
        guard GetProcessForPID(pid, &psn) == noErr else {
            DispatchQueue.main.async {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
            return
        }

        _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
        postSyntheticMakeKey(psn: &psn, wid: wid)

        guard var targetElement = element else { return }
        if AXUIElementPerformAction(targetElement, kAXRaiseAction as CFString) == .invalidUIElement,
            let fresh = WindowDiscovery.resolveElement(
                pid: pid,
                wid: wid,
                allowBruteForce: true,
                budgetMs: WindowDiscovery.discoveryBruteForceBudgetMs
            )
        {
            targetElement = fresh
            AXUIElementPerformAction(targetElement, kAXRaiseAction as CFString)
        }
        promoteKeyAndMain(targetElement)
    }

    nonisolated private static func focusCrossSpace(
        wid: CGWindowID,
        pid: pid_t,
        element: AXUIElement?,
        targetSpace: CGSSpaceID,
        displayUUID: String,
        originFrontPid: pid_t?
    ) -> Bool {
        var psn = ProcessSerialNumber()
        guard GetProcessForPID(pid, &psn) == noErr else { return false }
        guard var targetElement = element else { return false }

        let cfUUID = displayUUID as CFString
        let originSpace = SLSManagedDisplayGetCurrentSpace(connection, cfUUID)
        if originSpace == targetSpace {
            focusInPlace(wid: wid, pid: pid, element: targetElement)
            return true
        }

        var committed = false
        for attempt in 0..<2 {
            _SLPSSetFrontProcessWithOptions(&psn, wid, SLPSMode.userGenerated.rawValue)
            postSyntheticMakeKey(psn: &psn, wid: wid)

            if AXUIElementPerformAction(targetElement, kAXRaiseAction as CFString) == .invalidUIElement,
                let fresh = WindowDiscovery.resolveElement(
                    pid: pid,
                    wid: wid,
                    allowBruteForce: true,
                    budgetMs: WindowDiscovery.switchBruteForceBudgetMs
                )
            {
                targetElement = fresh
                AXUIElementPerformAction(targetElement, kAXRaiseAction as CFString)
            }

            if waitForDisplaySpace(targetSpace, displayUUID: cfUUID, timeoutMs: 250) {
                promoteKeyAndMain(targetElement)
                committed = true
                break
            }

            // Re-resolve once in case Electron rebuilt its AX node since caching.
            if attempt == 0,
                let fresh = WindowDiscovery.resolveElement(
                    pid: pid,
                    wid: wid,
                    allowBruteForce: true,
                    budgetMs: WindowDiscovery.switchBruteForceBudgetMs
                )
            {
                targetElement = fresh
            }
        }

        // Always restore the origin Space's remembered front process after global front-switch.
        restoreOriginSpaceFront(originFrontPid: originFrontPid, originSpace: originSpace, targetPid: pid)
        return committed
    }

    nonisolated private static func promoteKeyAndMain(_ element: AXUIElement) {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }

    /// Synthesizes a mouse-down/up event record addressed to `wid` with an all-`0xFF` off-frame
    /// coordinate field so the window becomes key without clicking any UI controls (including
    /// Chromium/Electron top-left close buttons). Buffer is over-allocated to `0x100` bytes.
    nonisolated private static func postSyntheticMakeKey(
        psn: UnsafeMutablePointer<ProcessSerialNumber>,
        wid: CGWindowID
    ) {
        var windowId = wid
        var bytes = [UInt8](repeating: 0, count: 0x100)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: &windowId) { raw in
            for offset in 0..<MemoryLayout<UInt32>.size {
                bytes[0x3c + offset] = raw[offset]
            }
        }
        for offset in 0..<0x10 {
            bytes[0x20 + offset] = 0xFF
        }

        bytes[0x08] = 0x01  // Left mouse down
        SLPSPostEventRecordTo(psn, &bytes)
        bytes[0x08] = 0x02  // Left mouse up
        SLPSPostEventRecordTo(psn, &bytes)
    }

    nonisolated private static func waitForDisplaySpace(
        _ target: CGSSpaceID,
        displayUUID: CFString,
        timeoutMs: Int
    ) -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if SLSManagedDisplayGetCurrentSpace(connection, displayUUID) == target {
                return true
            }
            usleep(10_000)
        }
        return SLSManagedDisplayGetCurrentSpace(connection, displayUUID) == target
    }

    nonisolated private static func restoreOriginSpaceFront(
        originFrontPid: pid_t?,
        originSpace: CGSSpaceID,
        targetPid: pid_t
    ) {
        guard let originFrontPid, originFrontPid != targetPid else { return }
        var originPsn = ProcessSerialNumber()
        if GetProcessForPID(originFrontPid, &originPsn) == noErr {
            SLSSpaceSetFrontPSN(connection, originSpace, originPsn)
        }
    }

    nonisolated private static func centerCursor(in window: AppWindow, deferForSpaceSwitch: Bool) {
        let warp: @Sendable () -> Void = {
            guard let frame = window.liveFrame() else { return }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
            CGWarpMouseCursorPosition(center)
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        }
        if deferForSpaceSwitch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: warp)
        } else {
            DispatchQueue.main.async(execute: warp)
        }
    }
}
