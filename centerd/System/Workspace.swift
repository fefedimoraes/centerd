import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import os

/// Snapshot of a running macOS application used by the switcher and Settings app picker.
public struct RunningApp: Identifiable, Equatable {
    public let pid: pid_t
    public let bundleId: String
    public let localizedName: String
    public let isActive: Bool
    public let isHidden: Bool
    public let bundleURL: URL?

    public var id: pid_t { pid }

    public init(
        pid: pid_t,
        bundleId: String,
        localizedName: String,
        isActive: Bool = false,
        isHidden: Bool = false,
        bundleURL: URL? = nil
    ) {
        self.pid = pid
        self.bundleId = bundleId
        self.localizedName = localizedName
        self.isActive = isActive
        self.isHidden = isHidden
        self.bundleURL = bundleURL
    }
}

/// Protocol abstracting `NSWorkspace` / `NSRunningApplication` for testability.
@MainActor
public protocol Workspace {
    func runningRegularApplications() -> [RunningApp]
    func runningApplication(bundleId: String) -> RunningApp?
    func frontmostApplicationPid() -> pid_t?
    func icon(forBundleId bundleId: String, pid: pid_t?) -> NSImage?
    func launchApplication(bundleId: String)
    @discardableResult
    func activateApplication(pid: pid_t) -> Bool
    @discardableResult
    func terminateApplication(pid: pid_t) -> Bool
    func openInTextEditor(_ fileURL: URL)
    func revealInFinder(_ fileURL: URL)
}

@MainActor
public final class SystemWorkspace: Workspace {

    public init() {}

    public func runningRegularApplications() -> [RunningApp] {
        var seenBundles = Set<String>()
        var result: [RunningApp] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isTerminated {
            guard let bundleId = app.bundleIdentifier, !bundleId.isEmpty else { continue }
            guard seenBundles.insert(bundleId).inserted else { continue }
            result.append(Self.makeRunningApp(app, bundleId: bundleId))
        }
        return result.sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
    }

    public func runningApplication(bundleId: String) -> RunningApp? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { !$0.isTerminated }
        // Prefer the active instance or any regular-policy instance when multiple helpers share a bundle id.
        let chosen =
            apps.first(where: \.isActive)
            ?? apps.first(where: { $0.activationPolicy == .regular })
            ?? apps.first
        guard let chosen else { return nil }
        return Self.makeRunningApp(chosen, bundleId: bundleId)
    }

    public func frontmostApplicationPid() -> pid_t? {
        return NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    public func icon(forBundleId bundleId: String, pid: pid_t? = nil) -> NSImage? {
        if let pid, let running = NSRunningApplication(processIdentifier: pid), let icon = running.icon {
            return icon
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }

    public func launchApplication(bundleId: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            Log.app.warning("Could not locate application for bundle id \(bundleId, privacy: .public)")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                Log.app.error("Failed to launch \(bundleId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    @discardableResult
    public func activateApplication(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.activate()
    }

    @discardableResult
    public func terminateApplication(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.terminate()
    }

    /// Opens a config file in a text editor rather than Xcode (which macOS often binds to `.toml`).
    public func openInTextEditor(_ fileURL: URL) {
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: fileURL)
        let defaultBundleId = defaultApp.flatMap { Bundle(url: $0)?.bundleIdentifier }

        let targetEditor: URL?
        if let defaultApp, defaultBundleId != "com.apple.dt.Xcode" {
            targetEditor = defaultApp
        } else {
            let plainTextApp = NSWorkspace.shared.urlForApplication(toOpen: .plainText)
            let plainTextBundleId = plainTextApp.flatMap { Bundle(url: $0)?.bundleIdentifier }
            if let plainTextApp, plainTextBundleId != "com.apple.dt.Xcode" {
                targetEditor = plainTextApp
            } else {
                targetEditor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
            }
        }

        if let targetEditor {
            NSWorkspace.shared.open(
                [fileURL],
                withApplicationAt: targetEditor,
                configuration: NSWorkspace.OpenConfiguration()
            )
        } else {
            NSWorkspace.shared.open(fileURL)
        }
    }

    public func revealInFinder(_ fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    private static func makeRunningApp(_ app: NSRunningApplication, bundleId: String) -> RunningApp {
        return RunningApp(
            pid: app.processIdentifier,
            bundleId: bundleId,
            localizedName: app.localizedName ?? bundleId,
            isActive: app.isActive,
            isHidden: app.isHidden,
            bundleURL: app.bundleURL
        )
    }
}
