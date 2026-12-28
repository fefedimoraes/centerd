import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Observation
import os

/// Tracks Accessibility permission and live event-tap readiness, auto-arming the agent the moment
/// access is granted without requiring an app restart.
///
/// An active `CGEventTap` (`.defaultTap`) only requires Accessibility on macOS 14–26. If
/// Accessibility is granted yet `CGEvent.tapCreate` still fails after a brief grace period,
/// `needsInputMonitoringFallback` flips to `true` so onboarding surfaces an Input Monitoring step.
@MainActor
@Observable
public final class PermissionManager {

    public private(set) var accessibilityGranted: Bool
    public private(set) var tapArmed: Bool = false
    public private(set) var needsInputMonitoringFallback: Bool = false

    public var isReady: Bool { accessibilityGranted && tapArmed }

    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var accessibilityGrantedAt: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var tryArmTap: () -> Bool
    @ObservationIgnored public var onReadyStateChanged: ((Bool) -> Void)?

    public init(tryArmTap: @escaping () -> Bool = { false }) {
        self.accessibilityGranted = AXIsProcessTrusted()
        self.tryArmTap = tryArmTap
        subscribeToSystemNotifications()
    }

    public func setArmTapHandler(_ handler: @escaping () -> Bool) {
        self.tryArmTap = handler
    }

    /// Starts periodic polling (fast while missing permissions, slow health check once armed).
    public func startMonitoring() {
        checkNow()
        rescheduleTimer()
    }

    public func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Evaluates current trust state and attempts to arm the event tap live when trusted.
    public func checkNow() {
        let wasReady = isReady
        let trusted = AXIsProcessTrusted()
        accessibilityGranted = trusted

        if trusted {
            if accessibilityGrantedAt == nil {
                accessibilityGrantedAt = Date()
            }
            if !tapArmed {
                let armed = tryArmTap()
                tapArmed = armed
                if armed {
                    needsInputMonitoringFallback = false
                    Log.permissions.info("Accessibility granted and event tap armed live (no restart needed)")
                } else if let grantedAt = accessibilityGrantedAt, Date().timeIntervalSince(grantedAt) > 1.5 {
                    needsInputMonitoringFallback = true
                    Log.permissions.warning("Accessibility trusted but event tap still failed; surfacing Input Monitoring fallback")
                }
            }
        } else {
            accessibilityGrantedAt = nil
            needsInputMonitoringFallback = false
            if tapArmed {
                tapArmed = false
                Log.permissions.warning("Accessibility permission was revoked at runtime")
            }
        }

        if isReady != wasReady {
            rescheduleTimer()
            onReadyStateChanged?(isReady)
        }
    }

    public func openAccessibilitySettings() {
        openPrivacyPane(anchor: "Privacy_Accessibility")
    }

    public func openInputMonitoringSettings() {
        _ = CGRequestListenEventAccess()
        openPrivacyPane(anchor: "Privacy_ListenEvent")
    }

    public func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    // MARK: - Private helpers

    private func openPrivacyPane(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func rescheduleTimer() {
        pollTimer?.invalidate()
        let interval: TimeInterval = isReady ? 5.0 : 0.5
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkNow()
            }
        }
    }

    private func subscribeToSystemNotifications() {
        let distributed = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Small delay lets TCC flush its state before we re-check.
                try? await Task.sleep(for: .milliseconds(150))
                self?.checkNow()
            }
        }
        let active = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkNow()
            }
        }
        observers = [distributed, active]
    }
}
