import os

/// Unified logging for the whole app, replacing the old DEBUG-only `/tmp/hither-debug.log` file
/// (`DebugLog`). `Logger` interpolation is lazy and near-zero cost when nothing is listening, so
/// these calls ship in Release: users can capture diagnostics without a dev build via
/// `log stream --predicate 'subsystem == "com.bearforge.hither"' --debug` (or `log collect`
/// after the fact).
///
/// PRIVACY: window titles and app/display names are user content — interpolate them with
/// `privacy: .private` so they are redacted in captured logs unless the user opts in. Numeric
/// ids (wid/pid/space) and internal state are fine as-is.
///
/// One category per subsystem area, matching the bracket tags the old log lines used
/// (e.g. `[hud]`, `[space]`), so a migration is a one-line change:
/// `DebugLog.write("[hud] present …")` becomes `Log.hud.debug("present …")`.
enum Log {

    // `nonisolated`: the module defaults to `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, which would
    // otherwise make these statics MainActor-isolated — but they're read from the nonisolated
    // window-server functions (SpaceManager/WindowActivator/etc.), which emitted actor-isolation
    // warnings (and would become errors under Swift 6 mode). `Logger` and immutable `String` are
    // Sendable and thread-safe, so `nonisolated` is precise and has no runtime effect.
    nonisolated private static let subsystem = "com.bearforge.hither"

    /// Switcher HUD panel lifecycle (present/dismiss, visibility watchdog).
    nonisolated static let hud = Logger(subsystem: subsystem, category: "hud")

    /// CGEvent tap health (creation, watchdog re-enable/recreate).
    nonisolated static let tap = Logger(subsystem: subsystem, category: "tap")

    /// Space enumeration and switching (direct focus, swipe traversal).
    nonisolated static let space = Logger(subsystem: subsystem, category: "space")

    /// Window activation (same-space raise, cross-space focus/swipe).
    nonisolated static let activate = Logger(subsystem: subsystem, category: "activate")

    /// Always-on window registry (tracking, seeding, AX observers).
    nonisolated static let registry = Logger(subsystem: subsystem, category: "registry")

    /// Window resolution and switching decisions (the controller's scan/resolve path).
    nonisolated static let windows = Logger(subsystem: subsystem, category: "windows")

    /// Command palette (enumeration, filtering, execution).
    nonisolated static let palette = Logger(subsystem: subsystem, category: "palette")

    /// Config load/save/watch and shortcut parsing.
    nonisolated static let config = Logger(subsystem: subsystem, category: "config")

    /// Update checking.
    nonisolated static let updates = Logger(subsystem: subsystem, category: "updates")

    /// App lifecycle and everything without a more specific category.
    nonisolated static let app = Logger(subsystem: subsystem, category: "app")

}
