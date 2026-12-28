<h1 align="center">
  <img src="icon/icon.svg" width="144" height="144"/>
</h1>

<p align="center">
  <a href="https://github.com/fefedimoraes/centerd/releases/latest">
    <img alt="GitHub release (latest SemVer)" src="https://img.shields.io/github/v/release/fefedimoraes/centerd?sort=semver">
  </a>
  <img src="https://img.shields.io/github/downloads/fefedimoraes/centerd/total" alt="Downloads" />
  <img src="https://img.shields.io/github/license/fefedimoraes/centerd" alt="MIT License" />
</p>

# centerd

`centerd` is a macOS background agent that lets you bind global keyboard shortcuts to
specific applications, so you can jump straight to the app you want instead of cycling
through everything with <kbd>⌘</kbd> + <kbd>Tab</kbd>.

Press a binding and `centerd`:

- **Switches straight to the app** if it has a single window — across Spaces, displays,
  and native-fullscreen Spaces — and optionally centers the mouse cursor in that window
  (hence the name).
- **Shows an MRU window switcher** if the app has multiple windows: an Alt-Tab-style HUD
  ordered by recency. Quick-tap to flip immediately without flashing the HUD, or hold to
  cycle, reverse-cycle, filter, close, minimize, or quit.
- **Launches the app** if it is not running (when `launch_application` is enabled).

## Features

- **Reliable window discovery across Spaces & Electron/Chromium apps:** discovers windows
  via the macOS window server (`CGSCopyWindowsWithOptionsAndTags` + `SLSWindowQueryWindows`)
  paired with `AXManualAccessibility` and persistent element/title caches — eliminating
  missing Chrome, Arc, VS Code, and Slack windows.
- **MRU ordering & cross-Space / fullscreen focus:** tracks per-app window recency via
  live `AXObserver`s and focuses windows reliably off the main thread using
  `_SLPSSetFrontProcessWithOptions`, synthetic make-key events, `AXRaise`, origin-Space
  front-app restoration, and an instant Space-switch fallback for native fullscreen.
- **Native Settings window:** manage behavior toggles, Launch at Login (`SMAppService`),
  HUD size/theme/truncation/placement/delay, configurable in-switcher action keys, and
  app keybindings with a running-app + `.app` browse picker, live shortcut recorder, and
  duplicate/conflict/system-shortcut warnings.
- **TOML configuration with bi-directional live sync:** stored in
  `~/.config/centerd/centerd.toml`. Changes in Settings save automatically, and external
  file edits hot-reload into both the running agent and open Settings UI.
- **Zero-restart first-run onboarding:** guided setup with drag-and-drop into
  **System Settings → Privacy & Security → Accessibility** that auto-arms global shortcuts
  the instant permission is granted — no restart needed.

## Installation

Requires macOS 14.0+ (Sonoma).

### Homebrew (recommended)

```sh
brew install --cask fefedimoraes/tap/centerd
```

To upgrade or uninstall:

```sh
brew upgrade --cask centerd
brew uninstall --cask centerd        # keep ~/.config/centerd/centerd.toml
brew uninstall --cask --zap centerd  # also remove configuration and preferences
```

### Manual download

Download the latest `centerd-<version>.zip` archive from
[GitHub Releases](https://github.com/fefedimoraes/centerd/releases/latest), unzip it,
and move `centerd.app` into `/Applications`.

Because `centerd` is self-signed rather than Apple-notarized, manual downloads may be
flagged by Gatekeeper on first launch. If macOS blocks opening it, strip the quarantine
attribute:

```sh
xattr -dr com.apple.quarantine /Applications/centerd.app
```

## The window switcher

When a bound app has more than one window:

- **Default selection** mirrors <kbd>⌘</kbd> + <kbd>Tab</kbd>: the second most-recently-used
  window when the app is already frontmost, otherwise the most recent window.
- **Current-window indicator:** a leading green dot (or checkmark when *Differentiate
  Without Color* is enabled) marks the active window.
- **Quick-tap delay:** releasing the shortcut faster than `show_delay_ms` (default
  `120 ms`) flips directly to the target window without flashing the HUD.
- **Navigation:** tap the main key or <kbd>↓</kbd> to cycle forward; hold <kbd>⇧</kbd> +
  main key (when Shift isn't part of the chord) or press <kbd>↑</kbd> to reverse-cycle;
  press <kbd>⎋</kbd> to cancel.
- **In-switcher action keys** (configurable in Settings and TOML, active when the filter is
  empty): <kbd>W</kbd> closes the selected window, <kbd>M</kbd> minimizes it, and
  <kbd>Q</kbd> quits the app.
- **Type-to-filter:** start typing to fuzzy-filter windows by title, or press <kbd>/</kbd>
  to enter **pinned filter mode** (release modifiers and type freely, then press
  <kbd>↩</kbd> to switch or <kbd>⎋</kbd> to cancel).

## Configuration

`centerd` auto-generates and reads `~/.config/centerd/centerd.toml`:

```toml
[general]
center_mouse_cursor = true
launch_application = true
hot_reload_config = true
launch_at_login = false
include_minimized_windows = true

[ui.picker]
size = "regular"          # compact | regular | large
appearance = "system"     # system | light | dark
truncation = "middle"     # head | middle | tail
screen = "cursor"         # cursor | focused | primary
position = "center"       # center | top | bottom
show_delay_ms = 120       # 0 = always show immediately

[ui.picker.actions]
close = "w"
minimize = "m"
quit = "q"

[[keybindings]]
name = "Google Chrome"
bundle_id = "com.google.Chrome"
shortcut = ["control", "shift", "b"]
enabled = true
```

Supported modifier tokens: `control` (`ctrl`), `option` (`opt`, `alt`), `shift`,
`command` (`cmd`). At least one modifier is required. Main keys match the unshifted
character produced by your active keyboard layout (letters, digits, punctuation, and
named keys such as `space`, `tab`, `return`, `f1`–`f20`).

## Permissions

`centerd` requires **Accessibility** permission to listen for global shortcuts, discover
windows across Spaces, raise windows, and center the cursor. On first launch, the
onboarding window lets you drag and drop `centerd.app` directly into
**System Settings → Privacy & Security → Accessibility** and activates automatically
without restarting.

## Building & testing

Requires macOS 14.0+ (Sonoma) and Xcode. Run via `just` or `xcodebuild`:

```sh
just dev-cert    # one-time local code-signing cert (preserves Accessibility across rebuilds)
just lint        # strict swift-format check
just build       # Debug build
just run         # build and launch Debug app (or `just run release`)
just test        # XCTest unit suite
just check       # lint + build + test
just release     # Release build
```
