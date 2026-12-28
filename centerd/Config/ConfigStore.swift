import Foundation
import os

/// Persistent storage and hot-reload watcher for `~/.config/centerd/centerd.toml`.
@MainActor
public protocol ConfigStore: AnyObject {
    var fileURL: URL { get }
    var current: CenterdConfig { get }
    var lastError: String? { get }
    var onExternalChange: ((CenterdConfig) -> Void)? { get set }
    var onErrorChange: ((String?) -> Void)? { get set }

    func loadOrCreateDefault() -> CenterdConfig
    @discardableResult
    func reload() -> CenterdConfig
    func save(_ config: CenterdConfig) throws
    func startWatching()
    func stopWatching()
}

/// File-backed TOML configuration store with atomic writes, self-write suppression, and
/// directory-level filesystem watching (survives atomic rename-replace saves by text editors).
@MainActor
public final class TOMLConfigStore: ConfigStore {

    public let fileURL: URL
    private let directoryURL: URL

    public private(set) var current: CenterdConfig = .default
    public private(set) var lastError: String?

    public var onExternalChange: ((CenterdConfig) -> Void)?
    public var onErrorChange: ((String?) -> Void)?

    private var lastWrittenContent: String?
    private var source: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?

    nonisolated public static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("centerd", isDirectory: true)
    }

    nonisolated public static var defaultFileURL: URL {
        defaultDirectoryURL.appendingPathComponent("centerd.toml", isDirectory: false)
    }

    public init(fileURL: URL = TOMLConfigStore.defaultFileURL) {
        self.fileURL = fileURL
        self.directoryURL = fileURL.deletingLastPathComponent()
    }

    /// Loads `centerd.toml`, or creates the config directory and writes a default file on first run.
    public func loadOrCreateDefault() -> CenterdConfig {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                try save(.default)
                Log.config.info("Created default config at \(self.fileURL.path, privacy: .private)")
            } catch {
                Log.config.error("Failed to create default config: \(error.localizedDescription, privacy: .public)")
            }
            return current
        }
        return reload()
    }

    @discardableResult
    public func reload() -> CenterdConfig {
        guard let rawText = try? String(contentsOf: fileURL, encoding: .utf8) else {
            Log.config.warning("Config file missing or unreadable at \(self.fileURL.path, privacy: .private)")
            return current
        }

        // Suppress reload echo caused by our own atomic save.
        if let lastWritten = lastWrittenContent, rawText == lastWritten {
            clearErrorIfNeeded()
            return current
        }

        do {
            let document = try TOMLDocument.parse(rawText)
            let decoded = CenterdConfig(document: document)
            let changed = decoded != current
            current = decoded
            lastWrittenContent = nil
            clearErrorIfNeeded()
            if changed {
                Log.config.info("Reloaded config from disk (\(decoded.keybindings.count) binding(s))")
                onExternalChange?(decoded)
            }
        } catch {
            let message = error.localizedDescription
            Log.config.error("Failed to parse TOML config: \(message, privacy: .public)")
            setError(message)
        }
        return current
    }

    public func save(_ config: CenterdConfig) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoded = TOMLWriter.encode(config)
        guard let data = encoded.data(using: .utf8) else { return }

        lastWrittenContent = encoded
        current = config
        try data.write(to: fileURL, options: .atomic)
        clearErrorIfNeeded()
        Log.config.debug("Saved config to \(self.fileURL.path, privacy: .private)")
    }

    public func startWatching() {
        guard current.general.hotReloadConfig else { return }
        guard source == nil else { return }

        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let descriptor = open(directoryURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            Log.config.error("Unable to watch config directory \(self.directoryURL.path, privacy: .private)")
            return
        }

        let newSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        newSource.setEventHandler { [weak self] in
            self?.scheduleReload()
        }
        newSource.setCancelHandler {
            close(descriptor)
        }
        newSource.resume()
        self.source = newSource
        Log.config.debug("Started watching \(self.directoryURL.path, privacy: .private)")
    }

    public func stopWatching() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        source?.cancel()
        source = nil
    }

    private func scheduleReload() {
        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.reload()
        }
        debounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: workItem)
    }

    private func setError(_ message: String) {
        if lastError != message {
            lastError = message
            onErrorChange?(message)
        }
    }

    private func clearErrorIfNeeded() {
        if lastError != nil {
            lastError = nil
            onErrorChange?(nil)
        }
    }
}
