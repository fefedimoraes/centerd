import AppKit
import Foundation
import ServiceManagement
import os

/// Status of the app's Launch at Login registration.
nonisolated public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable
}

/// Manages auto-launching `centerd` at macOS login via `SMAppService`.
@MainActor
public protocol LaunchAtLoginService {
    var status: LaunchAtLoginStatus { get }
    func setEnabled(_ enabled: Bool) throws
    func openLoginItemsSettings()
}

@MainActor
public final class SystemLaunchAtLoginService: LaunchAtLoginService {

    public init() {}

    public var status: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .disabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        let current = SMAppService.mainApp.status
        if enabled {
            guard current != .enabled else { return }
            try SMAppService.mainApp.register()
            Log.app.info("Registered launch at login via SMAppService")
        } else {
            guard current == .enabled || current == .requiresApproval else { return }
            try SMAppService.mainApp.unregister()
            Log.app.info("Unregistered launch at login via SMAppService")
        }
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
