import os

/// Unified `os.Logger` categories for `centerd`.
nonisolated enum Log {
    private static let subsystem = "com.fefedimoraes.centerd"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let config = Logger(subsystem: subsystem, category: "config")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let shortcuts = Logger(subsystem: subsystem, category: "shortcuts")
    static let windows = Logger(subsystem: subsystem, category: "windows")
    static let registry = Logger(subsystem: subsystem, category: "registry")
    static let activator = Logger(subsystem: subsystem, category: "activator")
    static let spaces = Logger(subsystem: subsystem, category: "spaces")
    static let switcher = Logger(subsystem: subsystem, category: "switcher")
    static let settings = Logger(subsystem: subsystem, category: "settings")
}
