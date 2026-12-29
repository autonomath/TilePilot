import Carbon.HIToolbox
import Foundation

/// Where the current keyboard layout has each letter and digit, so "alt - j" means the key that
/// types j.
@MainActor
enum KeyboardLayoutKeys {
    static let changeNotification = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    static func current() -> [Character: UInt16] {
        // Layouts that type digits with Shift, like French, still have them on the number row.
        var keys: [Character: UInt16] = [
            "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
        ]
        var found: Set<Character> = []
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return keys }
        let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        layout.withUnsafeBytes { bytes in
            guard let pointer = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in typingKeyCodes {
                var deadKeys: UInt32 = 0
                var length = 0
                var typed = [UniChar](repeating: 0, count: 4)
                guard UCKeyTranslate(
                    pointer, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, typed.count, &length, &typed
                ) == noErr, length == 1, let scalar = UnicodeScalar(typed[0]) else { continue }
                let character = Character(scalar)
                guard character.isASCII, character.isLetter || character.isNumber, found.insert(character).inserted else { continue }
                keys[character] = code
            }
        }
        return keys
    }

    /// In skhd.zig's order, which decides when two keys type the same character.
    private static let typingKeyCodes: [UInt16] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
        29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 50, 24, 27, 30, 33, 39, 41, 42, 43, 47, 44, 10,
    ]
}
