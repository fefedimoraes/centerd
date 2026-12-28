import Foundation
import XCTest

@testable import centerd

@MainActor
final class ConfigTests: XCTestCase {

    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("centerd-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    func testTolerantDecodingUsesDefaultsAndClampsInvalidValues() throws {
        let partial = """
            [ui.picker]
            size = "unknown-size"
            show_delay_ms = 99999

            [[keybindings]]
            bundle_id = "com.apple.Safari"
            shortcut = ["control", "s"]
            """
        let doc = try TOMLDocument.parse(partial)
        let config = CenterdConfig(document: doc)

        XCTAssertEqual(config.general, GeneralConfig())
        XCTAssertEqual(config.ui.picker.size, .regular)
        XCTAssertEqual(config.ui.picker.showDelayMs, 1_000)
        XCTAssertEqual(config.keybindings.count, 1)
        XCTAssertEqual(config.keybindings[0].name, "com.apple.Safari")
        XCTAssertTrue(config.keybindings[0].enabled)
    }

    func testTOMLConfigStoreCreatesDefaultAndSuppressesSelfWriteEcho() throws {
        let fileURL = tempDirectory.appendingPathComponent("centerd.toml")
        let store = TOMLConfigStore(fileURL: fileURL)

        var externalCallbacks = 0
        store.onExternalChange = { _ in externalCallbacks += 1 }

        let initial = store.loadOrCreateDefault()
        XCTAssertEqual(initial, .default)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        var updated = initial
        updated.general.centerMouseCursor = false
        try store.save(updated)

        // Immediate reload of our own written bytes should be suppressed as a self-write echo.
        _ = store.reload()
        XCTAssertEqual(externalCallbacks, 0)

        // An external edit to disk triggers onExternalChange.
        var externalConfig = updated
        externalConfig.ui.picker.position = .top
        let encoded = TOMLWriter.encode(externalConfig)
        try encoded.write(to: fileURL, atomically: true, encoding: .utf8)

        let reloaded = store.reload()
        XCTAssertEqual(reloaded.ui.picker.position, .top)
        XCTAssertEqual(externalCallbacks, 1)
    }

    func testTOMLConfigStorePreservesLastValidConfigOnSyntaxError() throws {
        let fileURL = tempDirectory.appendingPathComponent("centerd.toml")
        let store = TOMLConfigStore(fileURL: fileURL)

        var valid = CenterdConfig.default
        valid.general.launchApplication = false
        try store.save(valid)

        try "[general\nbroken = !!!".write(to: fileURL, atomically: true, encoding: .utf8)
        let result = store.reload()

        XCTAssertFalse(result.general.launchApplication)
        XCTAssertNotNil(store.lastError)
    }

    func testSettingsStoreSyncsWithConfigStoreAndLaunchAtLogin() {
        let fileURL = tempDirectory.appendingPathComponent("centerd.toml")
        let configStore = TOMLConfigStore(fileURL: fileURL)
        let launchStub = StubLaunchAtLoginService()
        let settingsStore = SettingsStore(configStore: configStore, launchAtLogin: launchStub)

        settingsStore.update { cfg in
            cfg.general.launchAtLogin = true
            cfg.ui.picker.size = .compact
        }

        XCTAssertTrue(launchStub.enabledState)
        XCTAssertEqual(settingsStore.launchAtLoginStatus, .enabled)

        let diskText = try? String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertNotNil(diskText)
        XCTAssertTrue(diskText?.contains("launch_at_login = true") == true)
        XCTAssertTrue(diskText?.contains("size = \"compact\"") == true)
    }
}

@MainActor
private final class StubLaunchAtLoginService: LaunchAtLoginService {
    var enabledState = false

    var status: LaunchAtLoginStatus {
        enabledState ? .enabled : .disabled
    }

    func setEnabled(_ enabled: Bool) throws {
        enabledState = enabled
    }

    func openLoginItemsSettings() {}
}
