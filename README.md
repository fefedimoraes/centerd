<p align="center">
  <img src="icon/icon.svg" width="128" height="128" alt="centerd icon" />
</p>

<h1 align="center">centerd</h1>

<p align="center">
  Jump straight to any macOS app — and its windows — with a single keyboard shortcut.
</p>

<p align="center">
  <a href="https://github.com/fefedimoraes/centerd/releases/latest">
    <img alt="GitHub release (latest SemVer)" src="https://img.shields.io/github/v/release/fefedimoraes/centerd?sort=semver">
  </a>
  <img src="https://img.shields.io/github/downloads/fefedimoraes/centerd/total" alt="Downloads" />
  <img src="https://img.shields.io/github/license/fefedimoraes/centerd" alt="MIT License" />
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/switcher-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/switcher-light.png">
    <img alt="centerd window switcher HUD" src="docs/screenshots/switcher-light.png" width="540">
  </picture>
</p>

`centerd` is a lightweight macOS menu bar app that lets you bind global keyboard shortcuts
to the applications you use most, so you can jump straight where you want instead of
cycling through everything with <kbd>⌘</kbd> + <kbd>Tab</kbd>.

Press a shortcut and `centerd`:

- **Switches straight to the app** if it has a single window — across Spaces, displays,
  and full-screen windows — and optionally centers your mouse cursor in it (hence the
  name).
- **Opens a window switcher** if the app has multiple windows, ordered by most recently
  used. Quick-tap to flip back and forth instantly, or hold to browse, filter, close,
  minimize, or quit.
- **Launches the app** automatically if it isn't running yet.

## Features

- **Works across every app & Space:** reliably finds and switches to windows across
  virtual desktops, multiple displays, and full-screen Spaces — including Chrome, Arc,
  VS Code, Slack, and other Electron apps.
- **Fast window switcher:** ordered by most recently used, with instant quick-tap
  flipping, fuzzy type-to-filter, and single-key window actions (close, minimize, quit).
- **Optional cursor centering:** automatically moves the mouse cursor to the center of
  the focused window so you're ready to click or scroll right away.
- **Native macOS Settings:** pick apps from a list, record shortcuts with conflict
  warnings, customize the switcher's theme, size, and placement, and toggle Launch at
  Login.
- **Dotfiles-friendly config:** Settings stay automatically synced with
  `~/.config/centerd/centerd.toml`, and external file edits reload live.
- **Guided, no-restart setup:** drag and drop `centerd` into Accessibility settings on
  first launch and shortcuts start working immediately.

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

Because `centerd` is self-signed rather than Apple-notarized, macOS may block opening a
manual download on first launch. If Gatekeeper flags it, clear the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/centerd.app
```

### Permissions

`centerd` needs **Accessibility** permission to listen for shortcuts, find windows across
Spaces, focus windows, and center the cursor. On first launch, the setup window lets you
drag `centerd.app` straight into **System Settings → Privacy & Security → Accessibility**
and activates immediately without restarting.

## The window switcher

When a bound app has more than one window:

- **Quick-tap vs. hold:** quick-tap the shortcut to flip straight to your target window
  without flashing the HUD (120 ms by default, adjustable in Settings); hold the modifiers
  to keep the switcher open.
- **Smart default selection:** mirrors <kbd>⌘</kbd> + <kbd>Tab</kbd> — selects your
  previous window when the app is already frontmost, or the most recent window when
  switching from another app. A green dot marks the currently active window.
- **Navigate:** tap the main key or <kbd>↓</kbd> to cycle forward; press <kbd>⇧</kbd> +
  main key (when Shift isn't part of the shortcut) or <kbd>↑</kbd> to cycle backward;
  press <kbd>⎋</kbd> to cancel.
- **Window actions:** press <kbd>W</kbd> to close the selected window, <kbd>M</kbd> to
  minimize it, or <kbd>Q</kbd> to quit the app (all customizable in Settings).
- **Type to filter:** start typing to fuzzy-filter windows by title, or press <kbd>/</kbd>
  to pin the filter bar — release your modifiers, type freely, and press <kbd>↩</kbd> to
  switch or <kbd>⎋</kbd> to cancel.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/switcher-filter-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/switcher-filter-light.png">
    <img alt="centerd window switcher in pinned filter mode" src="docs/screenshots/switcher-filter-light.png" width="540">
  </picture>
</p>

## Settings

Click the `centerd` menu bar icon and choose **Settings…** to manage shortcuts, behavior,
and switcher appearance — no manual config editing required.

### Shortcuts

Pick from running apps or browse `/Applications`, record shortcuts live with duplicate
and system-shortcut warnings, and toggle or reorder bindings anytime.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-shortcuts-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings-shortcuts-light.png">
    <img alt="centerd Shortcuts settings tab" src="docs/screenshots/settings-shortcuts-light.png" width="640">
  </picture>
</p>

### Appearance & HUD

Customize Light/Dark/System theme, HUD size, title truncation, display and vertical
placement, quick-tap delay, and in-switcher action keys with a live preview.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-appearance-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings-appearance-light.png">
    <img alt="centerd Appearance and HUD settings tab" src="docs/screenshots/settings-appearance-light.png" width="640">
  </picture>
</p>

## Configuration

Everything configured in Settings is stored in `~/.config/centerd/centerd.toml` and
reloads automatically when edited externally — handy for dotfiles:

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

Supported modifiers: `control` (`ctrl`), `option` (`opt`, `alt`), `shift`, and `command`
(`cmd`) — at least one is required. Main keys match the unshifted character on your active
keyboard layout (letters, digits, punctuation, and named keys like `space`, `tab`,
`return`, `f1`–`f20`).

## Building from source

Requires macOS 14.0+ (Sonoma) and Xcode. Run via `just` or `xcodebuild`:

```sh
just dev-cert    # one-time local cert so Accessibility persists across rebuilds
just build       # Debug build (or `just release`)
just run         # build and launch Debug app
just test        # unit test suite
just check       # lint + build + test
```
