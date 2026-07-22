# macOS App Best Practices Guide

A comprehensive reference for building a top-quality, smooth macOS utility — general principles grounded in Apple primary sources, with specific callouts for Hither (formerly centerd; a keyboard-driven window-switcher menu-bar app). The audit annotations below predate the rebrand and keep the "centerd" name.

All claims in this guide were adversarially verified against Apple documentation, WWDC sessions, and/or the named open-source projects' actual code.

---

## Table of Contents

1. [UX & Visual Polish](#1-ux--visual-polish)
2. [Smoothness & Performance](#2-smoothness--performance)
3. [Swift Architecture & Concurrency](#3-swift-architecture--concurrency)
4. [Shipping & Distribution](#4-shipping--distribution)
5. [Accessibility](#5-accessibility)
6. [Localization](#6-localization)
7. [Logging & Diagnostics](#7-logging--diagnostics)
8. [Testing & CI](#8-testing--ci)
9. [centerd Audit Gap List](#9-centerd-audit-gap-list)

---

## 1. UX & Visual Polish

### 1.1 Liquid Glass (macOS 26 Tahoe)

**Standard components adopt Liquid Glass automatically** when built with the latest SDK. No redesign required — SwiftUI, UIKit, and AppKit controls pick up the new material appearance on the latest OS. The `UIDesignRequiresCompatibility` opt-out is ignored starting macOS 27.

**Custom glass effects belong only in the functional layer** (controls, navigation chrome floating above content). Apple explicitly says: "Don't use Liquid Glass in the content layer." Limit custom glass to the most important functional elements — overuse distracts from content and hurts rendering performance.

**Combine custom glass in a `GlassEffectContainer`** to optimize performance and enable fluid morphing between glass shapes (e.g., selection moving between rows).

> **centerd status**: The switcher HUD correctly uses `glassEffect(.regular)` on the panel chrome only (not individual rows), and selection morphing uses `glassEffectID` within a `GlassEffectContainer` namespace. The palette also properly applies glass to its outer card. Both have pre-26 material fallbacks. This is well-aligned with the guidance.

*Sources: [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass), [HIG: Materials](https://developer.apple.com/design/human-interface-guidelines/materials), [GlassEffectContainer](https://developer.apple.com/documentation/swiftui/glasseffectcontainer)*

### 1.2 Menu Bar Extras

Apple's HIG conventions for a menu-bar utility:

1. **Display a menu, not a popover**, when the user clicks the extra — unless the functionality is too complex for a menu.
2. **The user decides** whether the extra appears — offer the choice during setup/onboarding, not forced.
3. **Template-style icons** (black + clear) sized against the 24pt menu-bar height so the system recolors for light/dark menu bars and selection states.

> **centerd status**: Uses a native `NSMenu` (correct), template SF Symbol at 15pt semibold (within 24pt bar height), and the status item is always present (no user toggle to hide it — acceptable for a utility whose sole interaction is via the menu bar). Compliant.

*Source: [HIG: The Menu Bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)*

### 1.3 Settings Window Conventions

- Use `<App Name> Settings` as the window title per HIG.
- The standard `Cmd-,` should always open settings when the app is active.
- Persist window frame with `setFrameAutosaveName` so position survives relaunch.
- For menu-bar-only apps, Peter Steinberger's 2025 writeup documents that `SettingsLink` from a `MenuBarExtra` is unreliable; the proven pattern is calling `NSApp.activate` then presenting a custom `NSWindow`.

> **centerd status**: Settings window title is just "centerd" (not "centerd Settings"). Cmd-, is removed entirely rather than remapped. No `setFrameAutosaveName` — position resets on relaunch. See audit items.

### 1.4 Onboarding

Permission-requesting onboarding should:
- Explain **why** the permission is needed before requesting it.
- Deep-link to System Settings when the system prompt is unavailable (macOS only shows it once per app).
- Poll for grant and update UI live so users see immediate feedback after toggling in System Settings.
- Provide a clear recovery path if the user dismisses the system prompt.

> **centerd status**: Polls at 1.5s (good), shows live status (good), but the "Grant..." button becomes a no-op after the one-time system prompt is dismissed — no deep-link fallback. See audit item.

---

## 2. Smoothness & Performance

### 2.1 Frame Budget

| Display | FPS | Frame interval | Main-thread budget |
|---------|-----|---------------|-------------------|
| 60 Hz | 60 | 16.67 ms | ~12 ms |
| 120 Hz (ProMotion) | 120 | 8.33 ms | **~5 ms** |

Apple advises keeping main-thread per-frame work under ~5 ms so updates are ready in time for ProMotion displays.

*Source: [Tech Talk 10855](https://developer.apple.com/videos/play/tech-talks/10855/), [Improving App Responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness)*

### 2.2 Hitch Metrics

A **hitch** is any frame appearing on screen later than expected. Smoothness is measured as hitch time ratio (hitch-ms per second):

| Ratio | Verdict |
|-------|---------|
| < 5 ms/s | Good — mostly unnoticeable |
| 5–10 ms/s | Noticeable — investigate |
| > 10 ms/s | Greatly impacts UX — fix immediately |

### 2.3 Input Latency (Hang Budgets)

| Threshold | Meaning |
|-----------|---------|
| **100 ms** | Perceptual boundary — delays above this feel like a hang |
| 250 ms | "Micro hang" — tools start reporting |
| 500 ms | "Proper hang" — demands immediate fix |

**For a window switcher, the panel must appear well within 100 ms of the hotkey press.** Any main-thread work on the hotkey-to-HUD path must complete inside that budget.

*Source: [WWDC23 10248](https://developer.apple.com/videos/play/wwdc2023/10248/), [Improving App Responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness)*

### 2.4 Main Thread Discipline

Apple's core rule: **use the main thread only to interact with UI frameworks** (UIKit/AppKit/SwiftUI). Direct all other operations to background threads, operation queues, or GCD. Don't schedule non-UI work on the main thread even asynchronously.

For a window switcher this means: AX queries, CGS/SkyLight IPC, window enumeration, and image decoding all belong on background queues.

> **centerd status**: Already defers window enumeration to background `scanQueue` and window activation to its own serial queue. The one-tick `DispatchQueue.main.async` deferral from the event-tap callback is a sound pattern. Main-thread risks are in the `present()` path — see audit items on HUD construction timing.

### 2.5 SwiftUI Performance

- **View bodies run on the main thread**. Expensive work in `body` (formatter creation, filtering, sorting) blocks UI updates. Even ~1 ms bodies compound across many views.
- **Instruments 26** ships a dedicated SwiftUI instrument with lanes for Update Groups, Long View Body Updates, Long Representable Updates, and Other Long Updates.
- **Cache outside body**: formatters, computed results, anything that doesn't change per-render.
- **Use `@Observable` over `ObservableObject`**: property-level observation avoids whole-object invalidation that causes unnecessary view redraws.

*Source: [WWDC25 306](https://developer.apple.com/videos/play/wwdc2025/306/)*

### 2.6 Task{} and .task{} Pitfall

`Task {}` created inside a view body — and the `.task {}` modifier's closure — **inherit @MainActor isolation**, so calling a synchronous long-running function inside them still blocks the main actor. This merely *delays* the hang.

**Escape patterns:**
- Make the work a `nonisolated async` function (Swift 5.7+ runs these on the concurrency thread pool, off any actor).
- Use `Task.detached` (less preferred — loses structured concurrency benefits).

**Caveat for Swift 6.2/Xcode 26**: Under the opt-in SE-0461 (`NonisolatedNonsendingByDefault`, enabled by "Approachable Concurrency" templates), plain `nonisolated async` functions run on the caller's actor. Use `@concurrent` or explicit actor isolation to escape.

*Source: [Improving App Responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness), [WWDC23 10248](https://developer.apple.com/videos/play/wwdc2023/10248/)*

### 2.7 Timer Coalescing & Energy

For always-running background apps:

- **Set `timer.tolerance`** on every repeating timer — Apple's rule of thumb: at least 10% of the interval. This allows the system to coalesce wakes and dramatically reduce energy impact.
- **Minimize steady-state polling**. If an event-driven alternative exists (notifications, AX observer callbacks), prefer it.
- **App Nap**: accessory apps (`LSUIElement`) are eligible for App Nap throttling. If the app has no visible windows and no audible output, macOS may throttle timers and defer network. Having an active CGEventTap source on the main run loop generally prevents App Nap, but be aware of the interaction.

> **centerd status**: None of the four repeating timers set `timer.tolerance`. The 1.5s permission poll and 0.5s tap watchdog run forever with zero tolerance, producing ~2.7 exact-deadline wakeups/second for the lifetime of the process. See audit item.

---

## 3. Swift Architecture & Concurrency

### 3.1 Swift 6 Migration

Swift 6 language mode is **opt-in per build target**. Migrated modules interoperate with targets still on earlier modes and with other languages. A hybrid SwiftUI+AppKit app can migrate module-by-module — settings/model targets first, AX/window-management last.

Two claims that did NOT survive verification:
- Swift 6 does NOT give blanket compile-time data-race-freedom guarantees across all code (only what the type system can prove).
- There is no single mandated "stay on Swift 5 first" migration path — the guide supports jumping directly to Swift 6 mode.

*Source: [Swift 6 Migration Guide](https://www.swift.org/migration/documentation/migrationguide)*

### 3.2 Concurrency Patterns for a Window Switcher

**Recommended patterns (from Matt Massicotte's ConcurrencyRecipes and Apple guidance):**
- Apply `@MainActor` to the entire type, not individual properties (avoid "split isolation").
- `Task.detached` is an anti-pattern for moving work off the main actor — prefer `nonisolated async` functions.
- The Swift concurrency thread pool is fixed-size — blocking those threads (with synchronous AX work or GCD-style waits) causes lag and potentially deadlock.
- Use generation counters to guard against stale async results applying to superseded state.

> **centerd status**: Uses `@MainActor` on whole classes (good), generation counters for stale-result guarding (good), and defers heavy work to serial/concurrent DispatchQueues. The `nonisolated(unsafe)` fields in `ShortcutTap` are documented as main-thread-only (the CGEventTap callback runs on the main run loop), and `MainActor.assumeIsolated` calls in `AXObserver` callbacks are correct because those are scheduled on the main run loop in `.commonModes`. The `@unchecked Sendable` on `Window` is justified by its value-type semantics with no mutable shared state.

### 3.3 SwiftUI + AppKit Hybrid Architecture

For a menu-bar utility that needs precise window-level control (non-activating panels, borderless overlays, level management):

- Use **AppKit for window lifecycle** (NSPanel subclasses, NSWindowController for settings) and **SwiftUI for view content** via `NSHostingView`.
- The SwiftUI `App` lifecycle's `Settings` scene doesn't reliably open from a `MenuBarExtra` — use a manual `NSWindow` with `NSHostingView`.
- A fresh panel per session (create → show → teardown) is a valid pattern to avoid WindowServer state accumulation, but pay the construction cost during a delay window, not at present time.

> **centerd status**: Architecture is well-chosen — AppKit panels host SwiftUI views, the Settings scene's Cmd-, is properly redirected to a custom window. The fresh-panel-per-session pattern is used for the HUD with documented rationale.

---

## 4. Shipping & Distribution

### 4.1 Developer ID + Notarization = Mandatory

Since macOS 10.15, all software distributed outside the Mac App Store with Developer ID **must be notarized** to run without friction. Since **macOS 15 Sequoia**, users can no longer Control-click to override Gatekeeper — the only supported path is System Settings > Privacy & Security > "Open Anyway" (requires password).

**Homebrew cask installs apply quarantine** (they don't strip it). Homebrew 6.x removed `--no-quarantine` as a CLI flag. A non-notarized app distributed via cask triggers full Gatekeeper assessment at first launch.

The correct distribution stack: **Developer ID certificate + Hardened Runtime + Notarization + Stapling**.

> **centerd status**: Self-signed cert, no hardened runtime, no notarization. Users must use the System Settings override flow or rely on Homebrew's (now deprecated) quarantine bypass. The direct-download path is effectively broken on macOS 15+. See audit items.

*Sources: [Notarizing macOS Software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), [Apple News Aug 2024](https://developer.apple.com/news/?id=saqachfa)*

### 4.2 TCC & Code Signing Identity

macOS tracks privacy grants (Accessibility, etc.) by recording the app's **designated requirement (DR)** and re-evaluating it on every access.

| Signing type | DR behavior | TCC grant survives updates? |
|---|---|---|
| Developer ID (same Team ID + bundle ID) | Pins Team ID + identifier | **Yes** |
| Self-signed (stable cert) | Pins certificate hash | Yes, until cert expires/rotates |
| Ad-hoc ("Sign to Run Locally") | Pins cdhash of that specific build | **No** — every rebuild resets the grant |
| Identity class change (Dev → DevID) | DR mismatch | **No** — re-authorization required |

For a utility that requires Accessibility permission to function at all, a **stable Developer ID** is the only configuration where the grant reliably survives updates.

> **centerd status**: Uses a self-signed CI cert — grants survive as long as the cert is stable, but expiry/rotation will silently break every user's Accessibility grant. See audit item.

*Source: [TN3127: Inside Code Signing Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)*

### 4.3 Sparkle vs Custom Updater vs Homebrew-Only

| Approach | Pros | Cons |
|---|---|---|
| **Sparkle 2** | EdDSA-signed archives, background download+install, UI for release notes, key rotation support, actively maintained (2.9.4, July 2026) | Adds ~2 MB framework, requires Developer ID for Library Validation, inside-out signing order (never `--deep`) |
| Custom check-only + Homebrew | Minimal code, zero dependencies | No self-update; user must run `brew upgrade` or manually download; modal NSAlert for notification is disruptive |
| Homebrew-only | Zero update code | Users must opt into your tap; no notification of available updates |

For a non-sandboxed app, Sparkle requires **zero XPC configuration** — the XPC services exist solely for sandboxed apps. Standard Xcode archive/export handles signing correctly.

> **centerd status**: Custom check-only updater hitting GitHub API + Homebrew cask. The update notification is a focus-stealing modal NSAlert with no skip-version persistence. See audit items.

*Source: [Sparkle Documentation](https://sparkle-project.org/documentation/)*

### 4.4 Hardened Runtime

Hardened Runtime is distinct from App Sandbox — it does **not** restrict file system access by default. It blocks DYLD library injection, which matters for an Accessibility-holding app (prevents malware from piggybacking on the TCC grant). It is a prerequisite for notarization and works fine with self-signed/Developer ID identities and private-framework linking.

> **centerd status**: Hardened Runtime is explicitly disabled with incorrect justification ("unnecessary without notarization"). Even without notarization, it should be enabled to block injection attacks against the Accessibility grant. See audit item.

---

## 5. Accessibility

### 5.1 System Accessibility Settings to Honor

| Setting | Environment key | When to use |
|---|---|---|
| Reduce Motion | `\.accessibilityReduceMotion` | Replace movement (scale, slide, bounce) with crossfade |
| Reduce Transparency | `\.accessibilityReduceTransparency` | Replace translucent materials with opaque fills |
| Increase Contrast | `\.accessibilityIncreaseContrast` (macOS 14+) | Strengthen borders, reduce reliance on subtle color differences |
| Differentiate Without Color | `\.accessibilityDifferentiateWithoutColor` | Add shape/icon cues alongside color-only indicators |

### 5.2 Custom Control Accessibility

Two sanctioned approaches:

1. **Custom style protocols** (e.g., `ToggleStyle`, `ButtonStyle`) — the styled control inherits accessibility automatically, provided `makeBody` composes `configuration.label`.
2. **`accessibilityRepresentation(representation:)`** — for fully custom-drawn controls, replaces default accessibility elements with synthetic elements from a hidden standard control. Available macOS 12+.

> **centerd status**: The custom gradient toggle correctly uses `accessibilityRepresentation` with a real `Toggle` (good). Palette rows lack any accessibility identity. HUD rows have labels but they're unreachable because the panel is non-activating (`canBecomeKey = false`). See audit items.

*Source: [accessibilityRepresentation](https://developer.apple.com/documentation/swiftui/view/accessibilityrepresentation(representation:)), [WWDC21 10119](https://developer.apple.com/videos/play/wwdc2021/10119/)*

### 5.3 VoiceOver for Transient Panels

A non-activating `NSPanel` with `canBecomeKey = false` is invisible to VoiceOver's cursor. For a keyboard-driven switcher this is acceptable (the panel is a visual-only HUD while the modifier key is held), but selection changes should be **announced** via:

```swift
NSAccessibility.post(
    element: panel,
    notification: .announcementRequested,
    userInfo: [
        .announcement: "\(title), \(index + 1) of \(count)",
        .priority: NSAccessibilityPriorityLevel.high.rawValue
    ]
)
```

This lets VoiceOver users hear what's selected without the panel needing focus.

### 5.4 Dynamic Type on macOS

macOS has limited Dynamic Type support compared to iOS. `@ScaledMetric` exists on macOS but only scales relative to the system text-size preference (System Settings > Accessibility > Display > Text Size, added in macOS 14). Most Mac apps use fixed sizes; a user-facing scale slider (as centerd does) is a valid alternative.

---

## 6. Localization

### 6.1 String Catalogs (.xcstrings)

Introduced in Xcode 15, String Catalogs supersede `.strings` and `.stringsdict`:

- **Automatic extraction**: every build, Xcode discovers localizable strings and syncs the catalog. New strings are added; strings removed from code but already translated are marked "Stale".
- **Requires** the "Use Compiler to Extract Swift Strings" build setting (default-on) and an existing `.xcstrings` file.
- **Pluralization** is built-in with "Vary by Plural" — Xcode adds the correct CLDR plural forms for each language (One/Other for English; One/Few/Many/Other for Russian, etc.).

### 6.2 The LocalizedStringKey Pitfall

In SwiftUI, any string literal passed to a parameter typed `LocalizedStringKey` is automatically extracted and localized at runtime. But:

- APIs taking plain `String` are **neither extracted nor localized** — they pass through verbatim.
- `String(localized:)` at the call site localizes behind a `String` parameter.
- `Text(verbatim:)` explicitly bypasses localization.

**Practical impact**: if custom view initializers take `String` parameters instead of `LocalizedStringKey`, all text flowing through them is silently opted out of localization.

> **centerd status**: No `.xcstrings` file exists. All UI strings are hardcoded English literals with hand-rolled pluralization at five sites. English-only is defensible for an indie Homebrew utility, but adopting the mechanics now (add a String Catalog, replace ternary plurals with `^[\(n) window](inflect: true)`) prevents the localization tax from growing.

*Sources: [WWDC23 10155](https://developer.apple.com/videos/play/wwdc2023/10155/), [Localizing with String Catalogs](https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog)*

---

## 7. Logging & Diagnostics

### 7.1 os.Logger

Use Apple's unified logging (`os.Logger`) instead of `NSLog` or file-based logging:

```swift
private let logger = Logger(subsystem: "com.bearforge.hither", category: "switcher")
logger.info("Session resolved: \(windows.count) windows")
logger.debug("AX element: \(elementID, privacy: .private)")
```

**Why it matters for a window switcher:**
- Near-zero cost when not being collected (no file I/O, no string formatting).
- Ships in Release — users can run `log collect --device --last 5m` or sysdiagnose to capture diagnostics for hard-to-reproduce cross-Space/fullscreen bugs.
- Privacy annotations (`privacy: .private`) redact sensitive data (window titles, app names) in collected logs unless the user explicitly opts in with `log config --mode "level:debug"`.
- Subsystems/categories (e.g., `[hud]`, `[tap]`, `[space]`, `[activate]`, `[registry]`) enable targeted filtering.

### 7.2 OSSignposter

Use `OSSignposter` to measure latency intervals (hotkey press → HUD visible):

```swift
private let signposter = OSSignposter(subsystem: "com.bearforge.hither", category: .pointsOfInterest)

// In the hotkey callback:
let id = signposter.makeSignpostID()
signposter.emitEvent("hotkey", id: id)

// When the HUD becomes visible:
signposter.emitEvent("hud-visible", id: id)
```

These show up in Instruments' Points of Interest track with zero runtime cost when not profiling.

> **centerd status**: Uses `DebugLog.write` (DEBUG-only file I/O) and bare `NSLog`. Release builds emit nothing diagnostic — users cannot provide logs for bug reports. See audit item.

---

## 8. Testing & CI

### 8.1 What to Test in a Window-Management App

The core (AX queries, CGS/SkyLight calls, event-tap behavior) is inherently integration-bound and hard to unit test. But several components are pure logic with high regression risk:

| Component | What to test |
|---|---|
| `ParsedShortcut` / `Modifiers` | Token parsing round-trips, rejection rules (modifier-less bindings), display string generation |
| `FuzzyMatcher` | Ranking invariants, edge cases (empty query, all-caps, special characters) |
| `Config` (Codable) | Decode of old/corrupt/partial JSON, backward compatibility, lenient wrapper behavior |
| `Theme` math | Share-code encode/decode round-trips, legibility check thresholds, contrast calculations |
| MRU ordering | Stability invariants, capacity bounds |
| `UpdateChecker` | Version comparison (semver edge cases) |

### 8.2 Swift Testing vs XCTest

Swift Testing (Xcode 16+) is the modern choice for new test targets. It runs alongside XCTest in the same bundle. Key advantages: parameterized tests (`@Test(arguments:)`), structured concurrency integration, better diagnostics. Use XCTest only for legacy or UI-test needs.

### 8.3 Minimal CI

A GitHub Actions workflow for a macOS Xcode project:

```yaml
name: CI
on: [push, pull_request]
jobs:
  build-test:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
      - run: sudo xcode-select -s /Applications/Xcode_16.2.app
      - run: xcodebuild build -scheme Hither -configuration Debug
      - run: xcodebuild test -scheme Hither -configuration Debug
```

No signing needed for a build-only CI job.

> **centerd status**: Zero test targets, no CI on push/PR — only a tag-triggered release workflow. The `justfile` already defines `check: lint build` but nothing runs it automatically. See audit items.

---

## 9. centerd Audit Gap List

> **⚠️ This gap list is largely STALE.** It was written before the rebrand (centerd → Hither) and the
> `ebab3dc` settings/onboarding/switching commit. A fresh audit against the current code confirmed the
> following items are **already fixed** — do not treat them as open:
>
> - **#1** update check no longer steals focus — silent checks surface passively via the status menu; only a user-initiated check is modal (AppDelegate `presentUpdateResult` / `updateStatusItem`).
> - **#2** onboarding deep-links to System Settings after the one-shot prompt (`onGrant` → `openSettings(for:)`, AppDelegate `wireOnboarding`).
> - **#3** HUD caps its height and scrolls (`SwitcherViewModel.maxPanelHeight`, `SwitcherPanel.present`).
> - **#4 / #8** `DebugLog`/`NSLog` are gone; the app uses `os.Logger` throughout (`Hither/Logging.swift`).
> - **#5** HUD construction is deferred out of the CGEventTap callback (`SwitcherController.cycle`); HUD is prewarmed.
> - **#9** ⌘, is wired via `CommandGroup(replacing: .appSettings)` (`HitherApp.swift`).
> - **#13 / #32** the palette honors Reduce Motion (`PaletteView`).
> - **#14** every repeating timer sets `.tolerance` (AppDelegate, SwitcherPanel).
> - **#15** hardened runtime: `ENABLE_HARDENED_RUNTIME = YES` (project) + `--options runtime` at release sign time. *(Ad-hoc local builds still can't carry it — Xcode strips it without a real identity.)*
> - **#17** release workflow pins third-party actions to full commit SHAs.
> - **#20 / #23** a `hitherTests` Swift Testing target exists (46 tests) — though push/PR CI wiring is still worth confirming.
> - **#21** HUD selection changes are announced to VoiceOver (`SwitcherController.announceSelection`).
> - **#24** Settings window frame is persisted (`setFrameAutosaveName`).
> - **Settings title** is "Hither Settings"; **#22 (partial)** palette rows now carry accessibility labels/traits.
>
> **Still open / partially open** (verified): **#1-class distribution** — self-signed, **not notarized** (no Developer ID) → macOS 15+ "Open Anyway" friction and TCC grant pinned to the cert, not a Team ID (needs an Apple Developer account); Reduce Transparency / Increase Contrast are now honored for custom themes but the broader a11y polish (#34 spoken keycap names) remains; no String Catalog (#33); `codesign --deep` was removed from release signing. Treat the distribution/signing posture as the main remaining shippability gap.

34 findings confirmed by adversarial verification against the live codebase (at time of writing — see the staleness note above). Sorted by severity, then effort.

### HIGH Severity

| # | Finding | Effort | Dimension |
|---|---------|--------|-----------|
| 1 | **Silent background update check steals focus with a modal NSAlert** — daily timer and launch check both call `NSApp.activate` + `alert.runModal()` from a background timer, yanking focus from whatever the user is typing in | Medium | Settings/UX |
| 2 | **Onboarding "Grant..." button is a silent no-op after the system prompt is dismissed** — `AXIsProcessTrustedWithOptions(prompt:true)` only fires once; no deep-link fallback to System Settings; the unused `openSettings(for:)` method exists but has zero call sites | Small | Onboarding |
| 3 | **Switcher HUD has no height cap or scrolling** — plain VStack with no maxHeight; 20+ windows overflow the screen with top/bottom rows off-screen and unreachable | Medium | HUD UX |
| 4 | **DebugLog.write arguments eagerly evaluate in Release** — `#if DEBUG` is inside the function body, so interpolated strings (including AX round-trips) are built at every call site in Release builds | Small | Performance |
| 5 | **HUD panel construction runs inside the CGEventTap callback on the cycle-while-pending path** — risks tap-timeout disable (CGEventTap timeout ~1s) | Small | Performance |
| 6 | **Direct-download path is broken on macOS 15+** — self-signed, non-notarized zip requires System Settings override; README has no guidance | Medium | Distribution |
| 7 | **Accessibility TCC grant anchored to self-signed cert** — cert expiry/rotation will silently break every user's grant | Small | Distribution |
| 8 | **No os.Logger anywhere** — all diagnostics are DEBUG-only; release builds are undiagnosable for the exact bugs users report (cross-Space/fullscreen focus failures) | Medium | Logging |

### MEDIUM Severity

| # | Finding | Effort | Dimension |
|---|---------|--------|-----------|
| 9 | Cmd-, does nothing when the app is active (removed rather than remapped) | Small | Settings/UX |
| 10 | Launch-at-login toggle reflects config, not actual SMAppService state; re-registers on every config change | Medium | Settings/UX |
| 11 | "What's New on update" is dead code — `Changelog.latest` has zero call sites | Medium | Settings/UX |
| 12 | HUD pays hosting-view creation + synchronous layout + glass first-composite at present time; entrance animation wraps the glass surface | Medium | HUD polish |
| 13 | PaletteView ignores Reduce Motion while SwitcherView honors it | Small | Accessibility |
| 14 | No timer sets `.tolerance` — 1.5s poll and 0.5s watchdog run forever with zero tolerance, defeating timer coalescing | Small | Energy |
| 15 | No hardened runtime — allows DYLD injection to piggyback on the Accessibility TCC grant | Small | Security |
| 16 | README claims Input Monitoring is required; code only needs Accessibility | Small | Docs |
| 17 | Release workflow pins third-party action to mutable `@v2` tag while holding signing cert + tap-push PAT | Small | Supply chain |
| 18 | Update NSAlert re-nags on every launch/daily with no per-version "Later" persistence | Medium | UX |
| 19 | Version-number hygiene: pbxproj says 1.0, tags are v0.1.x, changelog announces unreleased 1.0 | Small | Release |
| 20 | Zero test targets despite pure, high-regression-risk components (ParsedShortcut, FuzzyMatcher, Theme math, Config decoding) | Medium | Testing |
| 21 | HUD selection changes are invisible to VoiceOver (panel is non-activating so accessibility labels are unreachable) | Small | Accessibility |
| 22 | Palette rows have no accessibility identity (onTapGesture-only, no labels/traits) | Small | Accessibility |
| 23 | No CI on push/PR — only tag-triggered release build | Medium | CI |

### LOW Severity

| # | Finding | Effort | Dimension |
|---|---------|--------|-----------|
| 24 | Settings window frame not persisted across launches | Small | Settings/UX |
| 25 | Delete confirmation inconsistent between app shortcuts (confirms) and desktop shortcuts (instant) | Small | Settings/UX |
| 26 | Two independent `UpdateChecker` instances (AppDelegate vs GeneralSettingsView); pane shows stale status | Small | Settings/UX |
| 27 | Palette Escape dismisses immediately instead of clearing query first (Spotlight/Raycast convention) | Small | Palette UX |
| 28 | Palette list snaps unanimated on every arrow key (center-anchored scrollTo without animation) | Small | Palette UX |
| 29 | Title truncation inconsistent between HUD (middle, respects setting) and palette (tail, ignores setting) | Small | Polish |
| 30 | Custom themes render without legibility guardrail (hand-authored codes can have sub-AA contrast) | Small | Theming |
| 31 | HUD pays cold SwiftUI hosting at first present (only palette is prewarmed) | Small | Performance |
| 32 | Reduce Motion honored in HUD but ignored by palette entrance animation (duplicate of #13) | Small | Accessibility |
| 33 | No localization infrastructure; hand-rolled pluralization at 5 sites | Medium | Localization |
| 34 | KeyCapView's VoiceOver label is raw glyph characters (⌃⇧B) rather than spoken names ("Control Shift B") | Small | Accessibility |

### Recommended Priority Order

**Quick wins (small effort, high/medium impact):** Items 2, 4, 5, 7, 9, 14, 15, 16, 17, 19, 21, 22

**Next batch (medium effort, high impact):** Items 1, 3, 6, 8

**Foundation work (medium effort, medium impact):** Items 10, 20, 23

---

## Sources

### Apple Primary Documentation
- [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [HIG: Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- [HIG: The Menu Bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- [Improving App Responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness)
- [TN3127: Inside Code Signing Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)
- [Notarizing macOS Software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- [Localizing with String Catalogs](https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog)
- [Swift 6 Migration Guide](https://www.swift.org/migration/documentation/migrationguide)
- [accessibilityRepresentation](https://developer.apple.com/documentation/swiftui/view/accessibilityrepresentation(representation:))

### WWDC Sessions
- [Tech Talk 10855: Explore UI Animation Hitches](https://developer.apple.com/videos/play/tech-talks/10855/)
- [WWDC23 10248: Analyze Hangs with Instruments](https://developer.apple.com/videos/play/wwdc2023/10248/)
- [WWDC25 306: Demystify SwiftUI Performance](https://developer.apple.com/videos/play/wwdc2025/306/)
- [WWDC23 10155: Discover String Catalogs](https://developer.apple.com/videos/play/wwdc2023/10155/)
- [WWDC21 10119: SwiftUI Accessibility](https://developer.apple.com/videos/play/wwdc2021/10119/)

### Community & Open Source
- [Sparkle Documentation](https://sparkle-project.org/documentation/)
- [Peter Steinberger: Code Signing and Notarization (June 2025)](https://steipete.me/posts/2025/code-signing-and-notarization-sparkle-and-tears)
- [Peter Steinberger: Showing Settings from Menu Bar Items (2025)](https://steipete.me/posts/2025/showing-settings-from-macos-menu-bar-items/)
- [Matt Massicotte: Problematic Concurrency Patterns](https://www.massicotte.org/problematic-patterns)
- [Matt Massicotte: ConcurrencyRecipes](https://github.com/mattmassicotte/ConcurrencyRecipes)
- [Milen Dzhumerov: AppKit vs SwiftUI](https://milen.me/writings/appkit-vs-swiftui-stable-vs-shiny/)
- [Jacob's Tech Tavern: SwiftUI Scroll Performance](https://blog.jacobstechtavern.com/p/swiftui-scroll-performance-the-120fps)
- [AltTab macOS](https://github.com/lwouis/alt-tab-macos) — architecture reference for private-API window switcher
- [Ice](https://github.com/jordanbaird/Ice) — pure Swift/SwiftUI menu-bar utility reference
