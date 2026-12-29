import AppKit
import Foundation

enum DesktopScrubModifier: String, CaseIterable, Sendable, Hashable, Identifiable {
    case shift
    case control
    case option
    case command

    static let defaultSelection: [DesktopScrubModifier] = [.shift, .control, .option]
    static let minimumSelectionCount = 2

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shift: return "Shift"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        }
    }

    var symbol: String {
        switch self {
        case .shift: return "⇧"
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }

    var chipLabel: String {
        "\(symbol) \(displayName)"
    }

    var modifierFlag: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .control: return .control
        case .option: return .option
        case .command: return .command
        }
    }

    static func normalize(_ modifiers: [DesktopScrubModifier]) -> [DesktopScrubModifier] {
        allCases.filter { modifiers.contains($0) }
    }

    static func loadFromUserDefaults(rawValues: [String]?) -> [DesktopScrubModifier] {
        let parsed = normalize((rawValues ?? []).compactMap(Self.init(rawValue:)))
        return parsed.count >= minimumSelectionCount ? parsed : defaultSelection
    }

    static func flags(for modifiers: [DesktopScrubModifier]) -> NSEvent.ModifierFlags {
        normalize(modifiers).reduce(into: NSEvent.ModifierFlags()) { result, modifier in
            result.insert(modifier.modifierFlag)
        }
    }

    static func symbolsText(for modifiers: [DesktopScrubModifier]) -> String {
        let normalized = normalize(modifiers)
        guard !normalized.isEmpty else { return "None" }
        return normalized.map(\.symbol).joined(separator: " ")
    }
}

enum DesktopScrubCharacterKey: String, CaseIterable, Sendable, Hashable, Identifiable {
    case none
    case a, b, c, d, e, f, g, h, i, j, k, l, m
    case n, o, p, q, r, s, t, u, v, w, x, y, z
    case zero, one, two, three, four, five, six, seven, eight, nine

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "None"
        case .zero: return "0"
        case .one: return "1"
        case .two: return "2"
        case .three: return "3"
        case .four: return "4"
        case .five: return "5"
        case .six: return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine: return "9"
        default: return rawValue.uppercased()
        }
    }

    var keyDisplayText: String {
        displayName
    }

    var keyCode: Int64? {
        switch self {
        case .none: return nil
        case .a: return 0
        case .b: return 11
        case .c: return 8
        case .d: return 2
        case .e: return 14
        case .f: return 3
        case .g: return 5
        case .h: return 4
        case .i: return 34
        case .j: return 38
        case .k: return 40
        case .l: return 37
        case .m: return 46
        case .n: return 45
        case .o: return 31
        case .p: return 35
        case .q: return 12
        case .r: return 15
        case .s: return 1
        case .t: return 17
        case .u: return 32
        case .v: return 9
        case .w: return 13
        case .x: return 7
        case .y: return 16
        case .z: return 6
        case .zero: return 29
        case .one: return 18
        case .two: return 19
        case .three: return 20
        case .four: return 21
        case .five: return 23
        case .six: return 22
        case .seven: return 26
        case .eight: return 28
        case .nine: return 25
        }
    }
}
