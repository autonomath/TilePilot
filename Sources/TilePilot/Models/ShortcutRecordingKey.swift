import AppKit

enum ShortcutRecordingKey {
    /// What skhdrc calls the key or mouse button just pressed.
    static func combo(for event: NSEvent) -> String? {
        guard event.type == .otherMouseDown else {
            return combo(keyCode: event.keyCode, modifiers: event.modifierFlags, unmodifiedCharacters: event.characters(byApplyingModifiers: []))
        }
        // skhdrc counts the left button as 1, and has names for buttons up to 5.
        guard (2...4).contains(event.buttonNumber) else { return nil }
        let names = modifierNames(event.modifierFlags)
        return (names.isEmpty ? "" : names.joined(separator: " + ") + " - ") + "mouse\(event.buttonNumber + 1)"
    }

    static func cancelsRecording(_ event: NSEvent) -> Bool {
        event.type == .keyDown && cancelsRecording(keyCode: event.keyCode, modifiers: event.modifierFlags)
    }

    static func blocksTyping(_ event: NSEvent) -> Bool {
        event.type == .keyDown && blocksTyping(keyCode: event.keyCode, modifiers: event.modifierFlags)
    }

    private static func modifierNames(_ modifiers: NSEvent.ModifierFlags) -> [String] {
        let known: [(NSEvent.ModifierFlags, String)] = [(.control, "ctrl"), (.shift, "shift"), (.option, "alt"), (.command, "cmd")]
        return known.filter { modifiers.contains($0.0) }.map(\.1)
    }

    static func combo(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, unmodifiedCharacters: String?) -> String? {
        // Modifier-only events are not shortcuts. Other physical keys can always
        // be written as a hexadecimal key code, including keypad and non-US keys.
        guard keyCode < 128, !(54...63).contains(keyCode) else { return nil }
        let literal = literalKeys[keyCode]
        let token = literal ?? characterToken(keyCode: keyCode, characters: unmodifiedCharacters)
            ?? String(format: "0x%02X", keyCode)

        var names = modifierNames(modifiers)
        // Navigation keys and F-keys carry Fn without saying so.
        if modifiers.contains(.function), !implicitFunctionKeys.contains(keyCode) { names.append("fn") }
        return names.isEmpty ? token : "\(names.joined(separator: " + ")) - \(token)"
    }

    static func cancelsRecording(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        keyCode == 53 && modifiers.intersection([.control, .shift, .option, .command, .function]).isEmpty
    }

    /// A shortcut takes its key from every app, so it needs Control, Option, or Command
    /// unless it is a function key, which types nothing.
    static func blocksTyping(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.control, .option, .command]).isEmpty && literalKeys[keyCode]?.hasPrefix("f") != true
    }

    private static func characterToken(keyCode: UInt16, characters: String?) -> String? {
        // skhdrc names a key by what it types on the current keyboard layout,
        // but not on the keypad, and only by a one-byte character.
        guard printableKeyCodes.contains(keyCode), let characters, characters.utf8.count == 1 else { return nil }
        let token = characters.lowercased()
        // Punctuation means something else in skhdrc, so it is never a key's name.
        guard "abcdefghijklmnopqrstuvwxyz0123456789".contains(token) else { return nil }
        return token
    }

    private static let printableKeyCodes: Set<UInt16> = Set(0...50).subtracting([36, 48, 49])
    private static let literalKeys: [UInt16: String] = [
        36: "return", 48: "tab", 49: "space", 51: "backspace", 53: "escape",
        64: "f17", 79: "f18", 80: "f19", 90: "f20",
        96: "f5", 97: "f6", 98: "f7", 99: "f3", 100: "f8", 101: "f9", 103: "f11",
        105: "f13", 106: "f16", 107: "f14", 109: "f10", 111: "f12", 113: "f15",
        114: "insert", 115: "home", 116: "pageup", 117: "delete", 118: "f4", 119: "end",
        120: "f2", 121: "pagedown", 122: "f1", 123: "left", 124: "right", 125: "down", 126: "up",
    ]
    private static let implicitFunctionKeys = Set(literalKeys.keys).subtracting([36, 48, 49, 51, 53])

    /// skhdrc's names for keys that aren't letters or digits.
    static let keyCodesByName: [String: UInt16] = {
        var codes = Dictionary(uniqueKeysWithValues: literalKeys.map { ($0.value, $0.key) })
        codes["backtick"] = 50
        return codes
    }()

    /// Whether the key sends Fn by itself, like arrows and F-keys do.
    static func carriesFn(_ keyCode: UInt16) -> Bool { implicitFunctionKeys.contains(keyCode) }
}
