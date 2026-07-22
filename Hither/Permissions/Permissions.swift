import Cocoa

/// The system permission `Hither` needs to function:
/// - **Accessibility** to read window titles, focus/raise windows, move the mouse, AND observe the
///   global key events that drive the shortcuts.
///
/// Input Monitoring is intentionally NOT required: Hither's `CGEventTap` is an ACTIVE session tap
/// (`kCGEventTapOptionDefault`, it consumes matched chords), which macOS gates behind Accessibility —
/// not Input Monitoring (that governs listen-only taps). Requesting it added a confusing empty row in
/// System Settings and — because `allGranted` required it — kept the event tap from ever arming.
public enum Permission: CaseIterable {
    case accessibility

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        }
    }

    var explanation: String {
        switch self {
        case .accessibility:
            return "Lets Hither detect your shortcuts, focus and raise windows, and center the cursor."
        }
    }
}

public protocol Permissions {

    /// `true` when the given permission is currently granted.
    func isGranted(_ permission: Permission) -> Bool

    /// `true` when every required permission is granted.
    var allGranted: Bool { get }

    /// Triggers the system prompt for the permission (adding Hither to the relevant list).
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
        }
    }

    public func request(_ permission: Permission) {
        switch permission {
        case .accessibility:
            let options: NSDictionary = [
                kAXTrustedCheckOptionPrompt.takeRetainedValue() as NSString: true
            ]
            AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
    }

    public func openSettings(for permission: Permission) {
        let anchor: String
        switch permission {
        case .accessibility: anchor = "Privacy_Accessibility"
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
        else { return }
        NSWorkspace.shared.open(url)
    }

}
