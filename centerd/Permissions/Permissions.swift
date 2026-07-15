import Cocoa
import IOKit.hid

/// The two system permissions `centerd` needs to function:
/// - **Accessibility** to read window titles, focus/raise windows, and move the mouse.
/// - **Input Monitoring** to observe the global key events that drive the shortcuts.
public enum Permission: CaseIterable {
    case accessibility
    case inputMonitoring

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "Input Monitoring"
        }
    }

    var explanation: String {
        switch self {
        case .accessibility:
            return "Lets centerd focus and raise windows, and center the mouse cursor."
        case .inputMonitoring:
            return "Lets centerd detect the global keyboard shortcuts you bind to apps."
        }
    }
}

public protocol Permissions {

    /// `true` when the given permission is currently granted.
    func isGranted(_ permission: Permission) -> Bool

    /// `true` when every required permission is granted.
    var allGranted: Bool { get }

    /// Triggers the system prompt for the permission (adding centerd to the relevant list).
    func request(_ permission: Permission)

    /// Opens the relevant pane in System Settings → Privacy & Security.
    func openSettings(for permission: Permission)

}

extension Permissions {
    public var allGranted: Bool {
        Permission.allCases.allSatisfy { isGranted($0) }
    }
}

public final class SystemPermissions: Permissions {

    public init() {}

    public func isGranted(_ permission: Permission) -> Bool {
        switch permission {
        case .accessibility:
            return AXIsProcessTrusted()
        case .inputMonitoring:
            return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        }
    }

    public func request(_ permission: Permission) {
        switch permission {
        case .accessibility:
            let options: NSDictionary = [
                kAXTrustedCheckOptionPrompt.takeRetainedValue() as NSString: true
            ]
            AXIsProcessTrustedWithOptions(options as CFDictionary)
        case .inputMonitoring:
            // Shows the system prompt the first time; afterward it is a no-op and the user must use
            // System Settings, so we also open it as a fallback.
            if !IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
                openSettings(for: .inputMonitoring)
            }
        }
    }

    public func openSettings(for permission: Permission) {
        let anchor: String
        switch permission {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .inputMonitoring: anchor = "Privacy_ListenEvent"
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
        else { return }
        NSWorkspace.shared.open(url)
    }

}
