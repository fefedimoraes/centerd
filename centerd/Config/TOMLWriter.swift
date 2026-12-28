import Foundation

/// Serializes `CenterdConfig` into a clean, deterministic, human-readable TOML document.
nonisolated public enum TOMLWriter {

    public static func encode(_ config: CenterdConfig) -> String {
        var lines: [String] = [
            "# centerd configuration",
            "# Changes made in Settings are saved here automatically, and edits hot-reload.",
            "",
            "[general]",
            "center_mouse_cursor = \(formatBool(config.general.centerMouseCursor))",
            "launch_application = \(formatBool(config.general.launchApplication))",
            "hot_reload_config = \(formatBool(config.general.hotReloadConfig))",
            "launch_at_login = \(formatBool(config.general.launchAtLogin))",
            "include_minimized_windows = \(formatBool(config.general.includeMinimizedWindows))",
            "",
            "[ui.picker]",
            "size = \(formatString(config.ui.picker.size.rawValue))",
            "appearance = \(formatString(config.ui.picker.appearance.rawValue))",
            "truncation = \(formatString(config.ui.picker.truncation.rawValue))",
            "screen = \(formatString(config.ui.picker.screen.rawValue))",
            "position = \(formatString(config.ui.picker.position.rawValue))",
            "show_delay_ms = \(config.ui.picker.showDelayMs)",
            "",
            "[ui.picker.actions]",
            "close = \(formatString(config.ui.picker.actions.close))",
            "minimize = \(formatString(config.ui.picker.actions.minimize))",
            "quit = \(formatString(config.ui.picker.actions.quit))",
        ]

        if !config.keybindings.isEmpty {
            for binding in config.keybindings {
                lines.append("")
                lines.append("[[keybindings]]")
                lines.append("name = \(formatString(binding.name))")
                lines.append("bundle_id = \(formatString(binding.bundleId))")
                lines.append("shortcut = \(formatStringArray(binding.shortcut))")
                lines.append("enabled = \(formatBool(binding.enabled))")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func formatBool(_ value: Bool) -> String {
        return value ? "true" : "false"
    }

    static func formatString(_ value: String) -> String {
        var escaped = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case "\u{0008}": escaped += "\\b"
            case "\u{000C}": escaped += "\\f"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    escaped += String(format: "\\u%04X", scalar.value)
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        escaped += "\""
        return escaped
    }

    static func formatStringArray(_ values: [String]) -> String {
        let formatted = values.map(formatString).joined(separator: ", ")
        return "[\(formatted)]"
    }
}
