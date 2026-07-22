import Foundation
import ServiceManagement
import os

/// Registers or unregisters `Hither` as a login item via `SMAppService` (macOS 13+).
enum LaunchAtLogin {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Brings the login-item registration in line with the desired state, if it isn't already.
    static func setEnabled(_ enabled: Bool) {
        do {
            let status = SMAppService.mainApp.status
            if enabled {
                guard status != .enabled else { return }
                try SMAppService.mainApp.register()
            } else {
                // Unregister a pending (`.requiresApproval`) registration too — otherwise toggling
                // off while macOS is still waiting on Login Items approval would silently no-op and
                // the item would spring to life once the user approves it.
                guard status == .enabled || status == .requiresApproval else { return }
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.app.error("failed to set launch-at-login to \(enabled): \(String(describing: error), privacy: .public)")
        }
    }

}
