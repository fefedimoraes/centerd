import Cocoa
import CoreGraphics
import os

/// Receives global shortcut triggers and active-session keyboard input on the main actor.
@MainActor
public protocol ShortcutTapDelegate: AnyObject {
    var isSessionActive: Bool { get }
    func shortcutTriggered(_ binding: ShortcutBinding)
    /// Handles a key-down while a switcher session is active. Return `true` to swallow the event.
    func handleSessionKeyDown(key: String, filterText: String?, modifiers: ShortcutModifiers) -> Bool
    func modifiersChanged(_ modifiers: ShortcutModifiers)
}

/// Global keyboard event tap abstraction.
@MainActor
public protocol ShortcutTap: AnyObject {
    var isRunning: Bool { get }
    var isSuspended: Bool { get set }

    @discardableResult
    func start() -> Bool
    func stop()
    func update(shortcuts: [ParsedShortcut: ShortcutBinding])
}

/// Active `CGEventTap` (`.defaultTap`) installed on the main run loop.
///
/// The callback executes synchronously in sub-millisecond time and never performs Accessibility or
/// window-server IPC — avoiding macOS tap timeouts and dropped shortcuts.
@MainActor
public final class SystemShortcutTap: ShortcutTap {

    private weak var delegate: ShortcutTapDelegate?

    // Accessed exclusively on the main thread (the CFRunLoopSource runs on CFRunLoopGetMain()).
    nonisolated(unsafe) private var shortcuts: [ParsedShortcut: ShortcutBinding] = [:]
    nonisolated(unsafe) private var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var suspendedFlag = false

    public var isRunning: Bool { eventTap != nil }

    public var isSuspended: Bool {
        get { suspendedFlag }
        set { suspendedFlag = newValue }
    }

    public init(delegate: ShortcutTapDelegate) {
        self.delegate = delegate
    }

    public func update(shortcuts: [ParsedShortcut: ShortcutBinding]) {
        self.shortcuts = shortcuts
    }

    @discardableResult
    public func start() -> Bool {
        guard eventTap == nil else { return true }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: systemShortcutTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else {
            Log.shortcuts.warning("Failed to create CGEventTap (Accessibility permission missing or blocked)")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        Log.shortcuts.info("Global CGEventTap started (\(self.shortcuts.count) active shortcut(s))")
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
        Log.shortcuts.info("Global CGEventTap stopped")
    }

    nonisolated fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if suspendedFlag {
            return Unmanaged.passUnretained(event)
        }

        let modifiers = ShortcutModifiers(cgFlags: event.flags)

        if type == .flagsChanged {
            MainActor.assumeIsolated {
                guard let delegate, delegate.isSessionActive else { return }
                delegate.modifiersChanged(modifiers)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        guard let key = KeyboardLayoutMapper.canonicalKey(for: event) else {
            return Unmanaged.passUnretained(event)
        }

        let filterText = KeyboardLayoutMapper.printableFilterText(for: event)
        let sessionActive = MainActor.assumeIsolated { delegate?.isSessionActive ?? false }

        if sessionActive {
            let consumed = MainActor.assumeIsolated {
                delegate?.handleSessionKeyDown(key: key, filterText: filterText, modifiers: modifiers) ?? false
            }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }

        guard let parsed = ParsedShortcut(modifiers: modifiers, key: key),
            let binding = shortcuts[parsed]
        else {
            return Unmanaged.passUnretained(event)
        }

        MainActor.assumeIsolated {
            delegate?.shortcutTriggered(binding)
        }
        return nil
    }
}

nonisolated private func systemShortcutTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<SystemShortcutTap>.fromOpaque(refcon).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
