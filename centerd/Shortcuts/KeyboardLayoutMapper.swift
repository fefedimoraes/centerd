import AppKit
import Carbon
import CoreGraphics
import Foundation

/// Translates physical `CGKeyCode` values into layout-aware canonical key tokens using the active
/// macOS keyboard layout (`UCKeyTranslate` with zeroed modifier state).
///
/// Zeroing `modifierKeyState` guarantees that `Ctrl+1`, `Ctrl+Shift+1` (reverse-cycle), `Opt+B`,
/// and non-US keyboard layouts (AZERTY, Dvorak, ABNT2, etc.) all resolve to their true unshifted
/// base key rather than shifted punctuation or Option dead-key glyphs.
nonisolated public enum KeyboardLayoutMapper {

    private static let namedKeyCodes: [UInt16: String] = [
        UInt16(kVK_Space): "space",
        UInt16(kVK_Tab): "tab",
        UInt16(kVK_Return): "return",
        UInt16(kVK_ANSI_KeypadEnter): "return",
        UInt16(kVK_Escape): "escape",
        UInt16(kVK_Delete): "delete",
        UInt16(kVK_ForwardDelete): "delete",
        UInt16(kVK_UpArrow): "up",
        UInt16(kVK_DownArrow): "down",
        UInt16(kVK_LeftArrow): "left",
        UInt16(kVK_RightArrow): "right",
        UInt16(kVK_F1): "f1",
        UInt16(kVK_F2): "f2",
        UInt16(kVK_F3): "f3",
        UInt16(kVK_F4): "f4",
        UInt16(kVK_F5): "f5",
        UInt16(kVK_F6): "f6",
        UInt16(kVK_F7): "f7",
        UInt16(kVK_F8): "f8",
        UInt16(kVK_F9): "f9",
        UInt16(kVK_F10): "f10",
        UInt16(kVK_F11): "f11",
        UInt16(kVK_F12): "f12",
        UInt16(kVK_F13): "f13",
        UInt16(kVK_F14): "f14",
        UInt16(kVK_F15): "f15",
        UInt16(kVK_F16): "f16",
        UInt16(kVK_F17): "f17",
        UInt16(kVK_F18): "f18",
        UInt16(kVK_F19): "f19",
        UInt16(kVK_F20): "f20",
    ]

    /// Resolves the canonical key token (e.g. `"b"`, `"1"`, `"/"`, `"space"`, `"up"`) for `keyCode`.
    public static func canonicalKey(forKeyCode keyCode: UInt16) -> String? {
        if let named = namedKeyCodes[keyCode] {
            return named
        }
        return unshiftedLayoutCharacter(forKeyCode: keyCode)
    }

    /// Resolves the canonical key token from a `CGEvent` key-down event.
    public static func canonicalKey(for event: CGEvent) -> String? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if let mapped = canonicalKey(forKeyCode: keyCode) {
            return mapped
        }
        if let fallback = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased(),
            fallback.count == 1
        {
            return fallback
        }
        return nil
    }

    /// Extracts printable text suitable for type-to-filter input from a `CGEvent`.
    public static func printableFilterText(for event: CGEvent) -> String? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if keyCode == UInt16(kVK_Space) {
            return " "
        }
        if namedKeyCodes[keyCode] != nil {
            return nil
        }
        guard let character = unshiftedLayoutCharacter(forKeyCode: keyCode), character.count == 1 else {
            return nil
        }
        guard let scalar = character.unicodeScalars.first, scalar.value >= 0x20 && scalar.value != 0x7F else {
            return nil
        }
        return character
    }

    private static func unshiftedLayoutCharacter(forKeyCode keyCode: UInt16) -> String? {
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let rawData = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let layoutData = unsafeBitCast(rawData, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let keyboardLayout = UnsafePointer<UCKeyboardLayout>(OpaquePointer(bytes))

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0

        let status = UCKeyTranslate(
            keyboardLayout,
            keyCode,
            UInt16(kUCKeyActionDown),
            0,  // Zero modifier state → layout's true base key
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            chars.count,
            &length,
            &chars
        )

        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length).lowercased()
        guard text.count == 1 else { return nil }
        return text
    }
}
