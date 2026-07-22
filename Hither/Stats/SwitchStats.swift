import AppKit
import Combine

/// A tiny, local, privacy-safe tally of how often you switch to each app — persisted in `UserDefaults`
/// (no network, no file beyond the standard defaults). Powers the Home pane's at-a-glance insights.
/// Counts are keyed by bundle id; the display name/icon are resolved live at read time.
@MainActor
final class SwitchStats: ObservableObject {

    static let shared = SwitchStats()

    private let countsKey = "hither.switchCounts"
    private let totalKey = "hither.switchTotal"

    /// bundleId → number of switches. Published so the Home pane refreshes live while open.
    @Published private(set) var counts: [String: Int]
    @Published private(set) var total: Int

    private init() {
        LegacyDefaults.migrateIfNeeded()  // carry over pre-rebrand "centerd.*" stats
        let defaults = UserDefaults.standard
        self.counts = (defaults.dictionary(forKey: countsKey) as? [String: Int]) ?? [:]
        self.total = defaults.integer(forKey: totalKey)
    }

    /// Records one switch to the given app. No-op for an empty/unknown bundle id.
    func record(bundleId: String?) {
        guard let bundleId, !bundleId.isEmpty else { return }
        counts[bundleId, default: 0] += 1
        total += 1
        let defaults = UserDefaults.standard
        defaults.set(counts, forKey: countsKey)
        defaults.set(total, forKey: totalKey)
    }

    /// The most-switched apps, highest first, resolved to a display name + icon where still installed.
    func topApps(limit: Int) -> [(bundleId: String, name: String, icon: NSImage?, count: Int)] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { entry in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.key)
                let name =
                    url.flatMap { FileManager.default.displayName(atPath: $0.path) }
                    .map { $0.replacingOccurrences(of: ".app", with: "") } ?? entry.key
                let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                return (bundleId: entry.key, name: name, icon: icon, count: entry.value)
            }
    }

    /// Clears all recorded stats.
    func reset() {
        counts = [:]
        total = 0
        UserDefaults.standard.removeObject(forKey: countsKey)
        UserDefaults.standard.removeObject(forKey: totalKey)
    }
}
