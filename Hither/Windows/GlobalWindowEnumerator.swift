import AppKit

/// Enumerates the on-screen (and off-Space) windows of EVERY regular app — the data source for the
/// command palette (the registry only tracks configured apps). Reuses the tested per-app
/// `WindowServer.windows` path (root filter, phantom filter, cross-Space title resolution) rather than
/// re-implementing the CGS iterator, at the cost of one CGS sweep per app. Runs off-main (CGS + title
/// reads can block); the caller passes in the pid list captured on the main actor.
enum GlobalWindowEnumerator {

    /// One window with the identity needed to display and focus it.
    struct RawWindow: Sendable {
        let id: CGWindowID
        let pid: pid_t
        let title: String?
        let bounds: CGRect?
    }

    /// All windows for the given pids, flattened. Call off the main thread.
    nonisolated static func windows(forPids pids: [pid_t]) -> [RawWindow] {
        var result: [RawWindow] = []
        for pid in pids {
            guard let windows = WindowServer.windows(forPid: pid) else { continue }
            for w in windows {
                result.append(RawWindow(id: w.id, pid: pid, title: w.title, bounds: w.bounds))
            }
        }
        return result
    }
}
