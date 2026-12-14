import Carbon
import Foundation

/// Finds which physical key types "v" in the current keyboard layout, so hold ⌘V, ⌥V and
/// ClipPill's own ⌘V keystroke follow the layout (for example Dvorak) instead of assuming
/// the US key position.
enum KeyboardLayout {
    /// Key code that gives "v" while ⌘ is held. "Dvorak – QWERTY ⌘" style layouts switch
    /// to QWERTY positions under ⌘, so this can differ from `plainV`.
    static var commandV: CGKeyCode { current.commandV }
    /// Key code that gives "v" with no modifiers.
    static var plainV: CGKeyCode { current.plainV }
    /// Key codes that give "c" and "x" while ⌘ is held (copy and cut).
    static var commandC: CGKeyCode { current.commandC }
    static var commandX: CGKeyCode { current.commandX }

    private struct Keys {
        var commandV: CGKeyCode = 9, plainV: CGKeyCode = 9, commandC: CGKeyCode = 8, commandX: CGKeyCode = 7
    }

    // Changed on the main thread, also read on KeyInterceptor's thread.
    private static let lock = NSLock()
    private static var keys = Keys()
    private static var current: Keys { lock.withLock { keys } }

    static func refresh() {
        let found = Keys(commandV: keyCode(for: "v", modifiers: UInt32(cmdKey)) ?? 9,
                         plainV: keyCode(for: "v", modifiers: 0) ?? 9,
                         commandC: keyCode(for: "c", modifiers: UInt32(cmdKey)) ?? 8,
                         commandX: keyCode(for: "x", modifiers: UInt32(cmdKey)) ?? 7)
        lock.withLock { keys = found }
    }

    /// Looks in the current layout unless another one is given (tests).
    static func keyCode(for character: Character, modifiers: UInt32, in other: TISInputSource? = nil) -> CGKeyCode? {
        guard let source = other ?? TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layout = layoutData(source)
                ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource().flatMap({ layoutData($0.takeRetainedValue()) })
        else { return nil }
        let target = String(character)
        let modifierState = (modifiers >> 8) & 0xFF
        return layout.withUnsafeBytes { raw -> CGKeyCode? in
            guard let base = raw.baseAddress else { return nil }
            let keyboard = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            for code in 0..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(keyboard, UInt16(code), UInt16(kUCKeyActionDisplay), modifierState,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                            &deadKeyState, chars.count, &length, &chars)
                if status == noErr, length > 0,
                   String(utf16CodeUnits: chars, count: length).lowercased() == target {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }

    private static func layoutData(_ source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }
}
