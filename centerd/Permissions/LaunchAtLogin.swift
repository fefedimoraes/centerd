import Foundation
import ServiceManagement

/// Registers or unregisters `centerd` as a login item via `SMAppService` (macOS 13+).
enum LaunchAtLogin {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Brings the login-item registration in line with the desired state, if it isn't already.
    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                guard SMAppService.mainApp.status != .enabled else { return }
                try SMAppService.mainApp.register()
            } else {
                guard SMAppService.mainApp.status == .enabled else { return }
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("centerd: failed to set launch-at-login to \(enabled): \(error)")
        }
    }

}
