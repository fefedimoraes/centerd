<h1 align="center">
  <img src="icon/icon.svg" width="144" height="144"/>
</h1>

<!-- TODO: update fefedimoraes/centerd URLs throughout once the GitHub repo is renamed
     (old URLs 301-redirect, so they keep working in the meantime). -->
<p align="center">
  <a href="https://github.com/fefedimoraes/centerd/releases/latest">
    <img alt="GitHub release (latest SemVer)" src="https://img.shields.io/github/v/release/fefedimoraes/centerd?sort=semver">
  </a>
  <img src="https://img.shields.io/github/downloads/fefedimoraes/centerd/total" alt="Downloads" />
  <img src="https://img.shields.io/github/license/fefedimoraes/centerd" alt="MIT License" />
</p>

# Hither

**Hither** (formerly `centerd`) is a macOS background agent that lets you bind keyboard
shortcuts to specific applications, so you can jump straight to the app you want instead of
cycling through everything with <kbd>⌘</kbd> + <kbd>Tab</kbd>. Come hither: the window comes
to you.

Press a binding and Hither:

- **Switches to the app** if it is running with a single window — and (optionally) centers
  the mouse cursor in that window, so you are immediately ready to use it.
- **Shows a window switcher** if the app has multiple windows: an Alt-Tab-style vertical
  list of window titles. Hold the modifiers and tap the main key to cycle the selection;
  release the modifiers to commit.
- **Launches the app** if it is not running (when `launch-application` is enabled).

Fullscreen windows on other desktops are supported — Hither switches Spaces to reach a
native-fullscreen window living on another desktop.

## Installation

### Homebrew (recommended)

```sh
brew install --cask fefedimoraes/tap/hither
```

The app is **self-signed and not notarized** (there is no Apple Developer account behind it),
so Gatekeeper would normally block it. The cask removes the quarantine attribute on install,
so it launches without any prompt. Upgrade later with `brew upgrade --cask hither`. The old
`centerd` cask is deprecated and points at `hither`.

### Direct download

1. Download `hither-<version>.zip` from the
   [latest release](https://github.com/fefedimoraes/centerd/releases/latest) and unzip it into
   `/Applications`.
2. Verify the download if you like: each release page lists the archive's SHA-256 — compare it
   against `shasum -a 256 hither-<version>.zip`.
3. Because the app is not notarized, Gatekeeper blocks the first launch. On **macOS 15 and
   later**, right-click → Open no longer bypasses this; the only supported path is:
   1. Double-click `Hither.app` — macOS says it can't verify the app. Click **Done** (not
      "Move to Trash").
   2. Open **System Settings → Privacy & Security**, scroll down to the security section, and
      click **Open Anyway** next to the Hither message.
   3. Confirm **Open Anyway** in the follow-up dialog.

## Getting started

On first launch Hither shows a short setup window that walks you through the one
permission it needs (**Accessibility**), with a button that opens the right pane in System
Settings. As soon as you grant it, Hither starts working immediately — **no restart
required**. A configuration file is created for you automatically, so there is nothing to
hand-write to begin with.

Upgrading from centerd? Hither migrates your config and settings automatically on first
launch (your old `~/.config/centerd/config.json` is copied, not deleted). Because the app's
bundle identifier changed, macOS treats Hither as a new app — you will need to grant
Accessibility once more.

Add your first shortcut from **Settings → App Switcher → Shortcuts**: pick an app and record a
key combination.

## The window switcher

When a bound app has more than one window, a floating panel appears with the app's icon
and name as a header, followed by its window titles in a vertical list. While the modifiers
are held you can:

- **Tap the main key** to move the selection down; wraps around at the bottom.
- **Hold <kbd>Shift</kbd>** (when Shift isn't part of the shortcut) to move up, or use
  <kbd>↑</kbd> / <kbd>↓</kbd> / <kbd>Tab</kbd>.
- **Type** to filter the window list by title.
- **Press <kbd>Esc</kbd>** to dismiss without switching.
- Optionally bind keys to **close, minimize, or quit** the highlighted window.

Releasing the modifier keys raises the highlighted window and (optionally) centers the mouse
on it. A quick tap-and-release switches instantly without showing the switcher at all — the
panel only appears if you keep holding past a short, configurable delay.

## Settings

Hither lives in the menu bar. Its status item opens:

- **Settings…** — a native settings window with a grouped sidebar:
  - **Home** — your switcher at a glance.
  - **General** — config file, launch at login, and update checking.
  - **App Switcher** — **Behavior** (display delay, screen placement, in-switcher action
    keys), **Shortcuts** (add, edit, enable/disable, and delete app bindings, with an app
    picker that fills in the bundle identifier for you and a live shortcut recorder), and
    **Appearance** (theme, size, and transparency of the switcher overlay).
  - **Desktop Switcher** — bind shortcuts to desktops by their left-to-right position.
  - **Search Switcher** — **Behavior** and **Appearance** of the search-every-window palette.
  - **Help & About** — a quick guide to building shortcuts, and bug reports / feature
    requests / supporting development.
- **Check for Updates…** — compare the running version against the latest GitHub release.
- **Open Config File** — open `~/.config/hither/config.json` in your editor.
- **Reload Config** — re-read the configuration file on demand.
- **Grant Permissions…** — re-open the setup window (shown while a permission is missing).
- **Quit Hither** — exit the agent.

## Configuration

Everything the settings window changes is stored in `~/.config/hither/config.json` (migrated
automatically from `~/.config/centerd/config.json` on first launch). With
`hot-reload-config` enabled, the file is watched and changes apply automatically — so you can
edit it by hand or let another tool manage it.

```json
{
  "options": {
    "center-mouse-cursor": true,
    "launch-application": true,
    "hot-reload-config": true,
    "launch-at-login": false,
    "include-minimized-windows": true,
    "reverse-cycle-with-shift": true,
    "type-to-filter": true,
    "hud-display-delay-ms": 200,
    "hud-placement": "mouse-screen",
    "appearance": {
      "scale": 1.0,
      "theme": "system",
      "truncate-titles": true
    },
    "actions": {
      "close-window": "w",
      "minimize-window": "m",
      "quit-app": "q"
    }
  },
  "applications": {
    "Google Chrome": {
      "bundle-id": "com.google.Chrome",
      "shortcut": ["control", "shift", "b"],
      "enabled": true
    }
  }
}
```

Any option may be omitted — missing keys fall back to their defaults, and a malformed file is
ignored (the last good configuration is kept).

### Options

| Option                      | Default        | Description                                                                                  |
| --------------------------- | -------------- | -------------------------------------------------------------------------------------------- |
| `center-mouse-cursor`       | `true`         | Center the mouse cursor in the destination window after switching (vs. leaving it untouched).|
| `launch-application`        | `true`         | Launch a bound application that is not currently running.                                    |
| `hot-reload-config`         | `true`         | Watch the config file and reload it automatically when it changes.                           |
| `check-for-updates`         | `true`         | Check GitHub for a newer release on launch and daily, and notify (never self-installs).      |
| `launch-at-login`           | `false`        | Register Hither to start automatically at login.                                             |
| `include-minimized-windows` | `true`         | List minimized windows in the switcher and restore them on commit.                           |
| `reverse-cycle-with-shift`  | `true`         | Hold Shift while cycling to move the selection up (when Shift isn't part of the shortcut).   |
| `type-to-filter`            | `true`         | Filter the switcher's window list by typing part of a title.                                 |
| `hud-display-delay-ms`      | `200`          | Milliseconds to hold before the switcher appears; a quicker tap switches without it. `0` = instant. |
| `hud-placement`             | `mouse-screen` | Which screen shows the switcher: `mouse-screen` or `menu-bar-screen`.                        |
| `appearance.scale`          | `1.0`          | Size multiplier for the switcher (0.8–1.5).                                                   |
| `appearance.theme`          | `system`       | Switcher color scheme: `system`, `light`, or `dark`.                                         |
| `appearance.truncate-titles`| `true`         | Truncate long window titles in the middle instead of wrapping.                               |
| `actions.close-window`      | —              | Key that closes the highlighted window while the switcher is open (omit to disable).         |
| `actions.minimize-window`   | —              | Key that minimizes the highlighted window (omit to disable).                                 |
| `actions.quit-app`          | —              | Key that quits the target application (omit to disable).                                     |

### Applications

Each entry under `applications` is keyed by the app's display name and accepts:

| Key         | Required | Description                                                                                                       |
| ----------- | -------- | ----------------------------------------------------------------------------------------------------------------- |
| `bundle-id` | Yes      | The application's bundle identifier (e.g. `com.google.Chrome`). Used for precise targeting.                       |
| `shortcut`  | Yes      | The shortcut tokens. All but the last are modifiers; the last is the main key — e.g. `["control", "shift", "b"]`. |
| `enabled`   | No       | Set to `false` to keep the binding but not install it (defaults to `true`).                                      |

A shortcut needs **at least one modifier** plus a single main key. Supported modifier tokens:
`control` (`ctrl`), `shift`, `command` (`cmd`), `option` (`opt`, `alt`). The main key is any
letter or digit, matched against the character your keyboard produces, so bindings work across
keyboard layouts.

## Permissions

Hither requires only **Accessibility** permission: it covers reading window titles, focusing
and raising windows, moving the mouse, and the active event tap that watches for the global
shortcuts (macOS gates active taps behind Accessibility, not Input Monitoring). The setup window
shows its status and links straight to the relevant System Settings pane; grant it and the agent
begins working without a relaunch. Without this permission the agent cannot function.

## Running

Hither runs as a background agent (`LSUIElement`): it has no Dock icon and no main window.
It lives in the menu bar, where the status item icon reflects whether it's active or still
needs permissions.

## Diagnostics

Hither logs through the unified logging system under the `com.bearforge.hither` subsystem:

```sh
log stream --predicate 'subsystem == "com.bearforge.hither"'
```

## Building

Open the project in Xcode and build/run the `Hither` scheme, or from the command line:

```sh
xcodebuild -project Hither.xcodeproj -scheme Hither -configuration Debug build
```

## Architecture

- **Platform:** macOS 14.0+ (Sonoma), built with Swift, SwiftUI (the switcher, settings, and
  onboarding UI), and AppKit (system integration, menu bar, accessibility).
- **Global shortcuts:** a `CGEvent` tap intercepts the configured chords, swallowing only
  matching keystrokes, and routes keys to the switcher while a session is active (cycling,
  filtering, in-HUD actions). It detects modifier release to commit.
- **Window discovery:** the Accessibility API (`AXUIElementCreateApplication`) plus the private
  `_AXUIElementCreateWithRemoteToken` to find windows spread across multiple Spaces.
- **Cross-Space focus:** private SkyLight functions (`_SLPSSetFrontProcessWithOptions`,
  `SLPSPostEventRecordTo`) front a specific window so macOS switches to its Space — including
  a native-fullscreen desktop — followed by `AXRaise`.
- **Mouse centering:** computes the destination window's center and snaps the cursor there with
  `CGWarpMouseCursorPosition`.
- **Configuration:** a `SettingsStore` is the single in-memory source of truth shared by the
  menu-bar side and the SwiftUI settings window; it wraps a `FileConfigStore` that reads, writes
  atomically, and watches the config file.

The code is organized into small, protocol-backed services (`Workspace`, `Accessibility`,
`WindowFinder`, `ConfigStore`, `ShortcutTap`, `Permissions`) wired together by `AppDelegate`,
with a `SwitcherController` driving the interaction state machine.
