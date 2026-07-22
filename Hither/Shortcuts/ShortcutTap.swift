import Cocoa
import CoreGraphics
import os

/// A resolved binding: a parsed shortcut plus the application it should target.
nonisolated public struct ShortcutBinding: Sendable {

    /// The display name of the bound application (e.g. `"Google Chrome"`).
    let displayName: String

    /// The `CFBundleIdentifier` of the bound application.
    let bundleId: String

    /// The shortcut that triggers this binding.
    let shortcut: ParsedShortcut

}

/// Receives shortcut events from the tap. All callbacks arrive on the main actor.
@MainActor
public protocol ShortcutTapDelegate: AnyObject {

    /// Whether a switching session is currently active (the HUD is shown or pending). While active,
    /// the tap routes every key-down to `sessionKeyDown` instead of matching bindings, so keys can
    /// drive cycling, filtering, and in-HUD actions.
    var isSessionActive: Bool { get }

    /// A configured shortcut's full chord (modifiers + main key) was pressed while idle. `keyCode` is
    /// the trigger's hardware key, so the controller can detect a re-tap independent of Shift/layout.
    func shortcutTriggered(_ binding: ShortcutBinding, keyCode: Int64)

    /// A Space shortcut was pressed while idle — switch to the Space at the given 1-based
    /// left-to-right position.
    func spaceShortcutTriggered(_ position: Int)

    /// Whether the command palette is currently open. While open, the tap passes every key through
    /// (so the search field types) and matches no chord.
    var isPaletteOpen: Bool { get }

    /// The palette hotkey was pressed (opens the palette, or closes it if already open).
    func paletteToggleTriggered()

    /// A key was pressed while a session is active. `character` is the layout-independent lowercased
    /// character (if any); `keyCode` is the hardware key code. Returns `true` to swallow the event.
    func sessionKeyDown(character: Character?, keyCode: Int64, flags: CGEventFlags) -> Bool

    /// The modifiers of the most recently triggered shortcut were released.
    func modifiersReleased()

}

public protocol ShortcutTap {

    /// Installs the event tap. Returns `false` if the process is not trusted or tap creation fails.
    func start() -> Bool

    /// Removes the event tap.
    func stop()

    /// Replaces the set of active shortcut bindings.
    func update(shortcuts: [ParsedShortcut: ShortcutBinding])

    /// Replaces the set of active Space-position bindings.
    func update(spaceShortcuts: [ParsedShortcut: Int])

    /// Replaces the command palette hotkey (`nil` disables it).
    func update(paletteShortcut: ParsedShortcut?)

    /// Re-enables the tap if the system has disabled it (e.g. macOS disabled our `.defaultTap`
    /// with `kCGEventTapDisabledByUserInput` after `SpaceManager` posts synthetic Dock-swipes).
    /// Idempotent; must be called on the main thread. Returns the tap's enabled state afterward.
    @discardableResult
    func ensureEnabled() -> Bool

}

public final class SystemShortcutTap: ShortcutTap {

    private weak var delegate: ShortcutTapDelegate?

    // These are only ever read/written on the main thread: the tap's run-loop source is
    // installed on the main run loop, so its callback fires on the main thread.
    nonisolated(unsafe) private var shortcuts: [ParsedShortcut: ShortcutBinding] = [:]
    nonisolated(unsafe) private var spaceShortcuts: [ParsedShortcut: Int] = [:]
    nonisolated(unsafe) private var paletteShortcut: ParsedShortcut?
    nonisolated(unsafe) private var engagedModifiers: CGEventFlags = []
    nonisolated(unsafe) private var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?

    init(delegate: ShortcutTapDelegate) {
        self.delegate = delegate
    }

    public func update(shortcuts: [ParsedShortcut: ShortcutBinding]) {
        self.shortcuts = shortcuts
    }

    public func update(spaceShortcuts: [ParsedShortcut: Int]) {
        self.spaceShortcuts = spaceShortcuts
    }

    public func update(paletteShortcut: ParsedShortcut?) {
        self.paletteShortcut = paletteShortcut
    }

    public func start() -> Bool {
        guard eventTap == nil else { return true }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: shortcutTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else {
            Log.tap.error("failed to create event tap (missing Accessibility permission?)")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        engagedModifiers = []
    }

    @discardableResult
    public func ensureEnabled() -> Bool {
        guard let tap = eventTap else { return false }  // not armed yet
        if CGEvent.tapIsEnabled(tap: tap) { return true }  // healthy — no-op
        CGEvent.tapEnable(tap: tap, enable: true)
        if CGEvent.tapIsEnabled(tap: tap) {
            Log.tap.info("watchdog re-enabled tap")
            return true
        }
        // Re-enable didn't stick: after a synthetic Dock-swipe flood macOS can wedge the port so
        // toggling enable is a no-op. Recreate the tap wholesale (Karabiner's recovery). Safe here
        // because ensureEnabled() only runs on the main thread OUTSIDE the tap callback.
        Log.tap.info("re-enable failed; recreating tap")
        stop()
        let ok = start()
        Log.tap.info("watchdog recreated tap (ok=\(ok))")
        return ok
    }

    /// Synchronously handles a tapped event. Runs on the main thread (main run loop).
    /// Returns `nil` to swallow the event, or the event itself to pass it through.
    nonisolated fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables the tap on timeout or heavy input; re-enable and pass through.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            // Never swallow modifier changes. Detect release of the engaged chord.
            if !engagedModifiers.isEmpty,
                !event.flags.intersection(ParsedShortcut.significantMask).isSuperset(of: engagedModifiers)
            {
                engagedModifiers = []
                MainActor.assumeIsolated { delegate?.modifiersReleased() }
            }
            return Unmanaged.passUnretained(event)
        }

        // keyDown. Resolve the main key to its CANONICAL character: a named key (F1–F20, Tab, arrows,
        // Home/End/Page, Delete, Space, …) derives from the hardware keyCode, so matching is independent
        // of the Shift-mangled `charactersIgnoringModifiers` (Shift+Tab reports back-tab; Option+Space
        // reports U+00A0). Ordinary keys use the layout-dependent typed character so non-US layouts still
        // bind correctly. This mirrors how the recorder stores named keys (by keyCode).
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let character: Character?
        if let token = NamedKey.token(forKeyCode: keyCode), let named = NamedKey.character(for: token) {
            character = named
        } else {
            character = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased().first
        }
        let flags = event.flags
        let passthrough = Unmanaged.passUnretained(event)

        return MainActor.assumeIsolated { () -> Unmanaged<CGEvent>? in
            guard let delegate else { return passthrough }

            // While the settings UI is recording a shortcut, pass everything through so the recorder
            // captures the chord and no bound shortcut (app or desktop) fires — otherwise recording
            // ⌃⌘8 would switch to desktop 8 and never reach the recorder.
            if ShortcutRecording.isActive { return passthrough }

            // Palette hotkey: toggles the command palette. Matched whether idle OR the palette is open
            // (re-press closes), but NOT during a chord switcher session (those keys belong to it). The
            // space key is matched by HARDWARE keycode (49) rather than `charactersIgnoringModifiers`,
            // which some input sources don't report as " " when a modifier is held — so the default
            // ⌥Space is robust across layouts. Non-space keys still match by character.
            if !delegate.isSessionActive, let ps = paletteShortcut, ps.matches(flags: flags) {
                let spaceKeyCode: Int64 = 49
                let matches = ps.key == " " ? keyCode == spaceKeyCode : (character != nil && ps.key == character)
                if matches {
                    delegate.paletteToggleTriggered()
                    return nil  // swallow so Space isn't typed / the app doesn't see the hotkey
                }
            }

            // While the palette owns the keyboard, pass everything else through to its search field and
            // match no chord (so an app/space shortcut can't double-fire while typing a search).
            if delegate.isPaletteOpen { return passthrough }

            // While a session is live, every key-down drives the switcher (cycle/filter/action).
            if delegate.isSessionActive {
                return delegate.sessionKeyDown(character: character, keyCode: keyCode, flags: flags)
                    ? nil : passthrough
            }

            guard let character else { return passthrough }

            // A Space shortcut is a one-shot action — switch Space, no session.
            if let position = matchingSpace(character: character, flags: flags) {
                delegate.spaceShortcutTriggered(position)
                return nil
            }

            // Otherwise, match against configured app shortcuts to (possibly) begin a session.
            guard let binding = matchingBinding(character: character, flags: flags) else {
                return passthrough
            }
            engagedModifiers = binding.shortcut.modifiers
            delegate.shortcutTriggered(binding, keyCode: keyCode)
            return nil  // swallow: the focused app must not also receive this key
        }
    }

    nonisolated private func matchingBinding(character: Character, flags: CGEventFlags) -> ShortcutBinding? {
        for (shortcut, binding) in shortcuts where shortcut.key == character && shortcut.matches(flags: flags) {
            return binding
        }
        return nil
    }

    nonisolated private func matchingSpace(character: Character, flags: CGEventFlags) -> Int? {
        for (shortcut, position) in spaceShortcuts
        where shortcut.key == character && shortcut.matches(flags: flags) {
            return position
        }
        return nil
    }

}

/// Top-level C callback for the event tap. Must be `nonisolated` (a C function pointer cannot
/// carry actor isolation) and recovers the tap instance via the `Unmanaged` refcon pattern.
nonisolated private func shortcutTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<SystemShortcutTap>.fromOpaque(refcon).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
