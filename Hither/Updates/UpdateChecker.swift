import AppKit
import Combine

/// Checks GitHub Releases for a newer version and reports the result. Hither never self-modifies —
/// installing an update is done via Homebrew (`brew upgrade --cask hither`) or the releases page — so
/// this only compares versions and surfaces a notice. No dependency, no Info.plist changes, HTTPS only.
@MainActor
final class UpdateChecker: ObservableObject {

    /// The single app-wide checker (mirrors `SettingsStore.shared`): AppDelegate's silent checks and
    /// the General pane's manual check share one `state`, so the settings badge reflects a result from
    /// either path instead of each owner re-fetching into its own instance.
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    /// The version the user chose to "Skip This Version" for. Silent checks don't surface a skipped
    /// version passively (menu item / tooltip); user-initiated checks ignore it. A strictly newer
    /// release supersedes the skip automatically (the user skipped one version, not all updates).
    @Published private(set) var skippedVersion: String?

    private static let skippedVersionKey = "hither.skippedUpdateVersion"

    // TODO: update to the renamed repo once fefedimoraes/centerd is renamed on GitHub (the old
    // name keeps working via GitHub's 301 redirect until then).
    private let owner = "fefedimoraes"
    private let repo = "centerd"

    private init() {
        LegacyDefaults.migrateIfNeeded()  // carry over a pre-rebrand "centerd.*" skip
        skippedVersion = UserDefaults.standard.string(forKey: UpdateChecker.skippedVersionKey)
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The latest release's web URL, kept from the last successful check for the "View Release" action.
    /// TODO: update once the GitHub repo is renamed (the old URL 301-redirects until then).
    private(set) var latestURL = URL(string: "https://github.com/fefedimoraes/centerd/releases/latest")!

    /// The current network check, if one is running, so concurrent callers coalesce onto it.
    private var inFlight: Task<Void, Never>?

    /// Fetches the latest published (non-draft, non-prerelease) release and compares SemVer.
    ///
    /// Concurrent calls (a menu click during the silent launch/daily check) COALESCE: the second
    /// caller awaits the in-flight check and returns once `state` is resolved, rather than bailing
    /// early. That matters because callers present UI based on `state` right after `await` — an early
    /// return would leave `state == .checking` and the manual "Check for Updates…" would show nothing.
    func check() async {
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await self.performCheck() }
        inFlight = task
        await task.value
        inFlight = nil
    }

    private func performCheck() async {
        state = .checking
        let api = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
        var request = URLRequest(url: api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("hither", forHTTPHeaderField: "User-Agent")  // GitHub requires a UA
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed("Couldn't reach GitHub.")
                return
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let tag = json?["tag_name"] as? String else {
                state = .failed("Unexpected response.")
                return
            }
            if let html = json?["html_url"] as? String, let url = URL(string: html) { latestURL = url }
            let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            // A release newer than the one the user skipped clears the skip — they opted out of ONE
            // version, not out of updates.
            if let skipped = skippedVersion, UpdateChecker.isNewer(latest, than: skipped) {
                clearSkippedVersion()
            }
            state = UpdateChecker.isNewer(latest, than: currentVersion) ? .available(latest) : .upToDate
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Records "Skip This Version" so silent checks stop surfacing this release passively.
    func skipVersion(_ version: String) {
        skippedVersion = version
        UserDefaults.standard.set(version, forKey: Self.skippedVersionKey)
    }

    private func clearSkippedVersion() {
        skippedVersion = nil
        UserDefaults.standard.removeObject(forKey: Self.skippedVersionKey)
    }

    /// The version silent (non-user-initiated) surfaces may show: the available one unless skipped.
    var availableVersionForPassiveUI: String? {
        guard case .available(let version) = state, version != skippedVersion else { return nil }
        return version
    }

    /// Pure dotted-numeric SemVer compare ("1.10.0" > "1.9.9"); missing components read as 0.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
        }
        let (x, y) = (parts(a), parts(b))
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
