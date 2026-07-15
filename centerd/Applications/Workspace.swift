import Cocoa
import SwiftUI

/// An immutable snapshot of a running application, holding only what the switcher needs.
/// (`@unchecked Sendable` so it can pass from the background scan queue back to the main actor; its
/// `activate` closure wraps a thread-safe `NSRunningApplication`.)
public struct Application: @unchecked Sendable {

    /// Whether the application is currently frontmost.
    let isActive: Bool

    /// The localized, user-facing name of the application.
    let localizedName: String?

    /// The `CFBundleIdentifier`, or nil if the application has no `Info.plist`.
    let bundleIdentifier: String?

    /// The process identifier (pid) of the application.
    let processIdentifier: pid_t

    /// The application's icon.
    let icon: Image?

    /// Requests activation of the application. Returns `true` if the request was sent.
    let activate: () -> Bool

}

extension Application {

    init(_ app: NSRunningApplication) {
        self.isActive = app.isActive
        self.localizedName = app.localizedName
        self.bundleIdentifier = app.bundleIdentifier
        self.processIdentifier = app.processIdentifier
        self.icon = Image(nsImage: app.icon)
        self.activate = { app.activate() }
    }

}

public protocol Workspace {

    /// Currently running applications with the given bundle identifier, or an empty array if none.
    func getRunningApplications(withBundleIdentifier bundleIdentifier: String) -> [Application]

    /// Launches the application with the given bundle identifier, if one is installed.
    func launchApplication(withBundleIdentifier bundleIdentifier: String)

    /// Requests termination of every running instance with the given bundle identifier.
    func terminateApplications(withBundleIdentifier bundleIdentifier: String)

}

public class SystemWorkspace: Workspace {

    public func getRunningApplications(withBundleIdentifier bundleIdentifier: String) -> [Application] {
        return NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        ).map { Application($0) }
    }

    public func launchApplication(withBundleIdentifier bundleIdentifier: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    public func terminateApplications(withBundleIdentifier bundleIdentifier: String) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier) {
            app.terminate()
        }
    }

}
