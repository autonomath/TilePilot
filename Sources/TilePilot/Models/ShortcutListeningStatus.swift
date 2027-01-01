import Foundation

/// How shortcuts reach TilePilot right now, for the Settings tab.
struct ShortcutListeningStatus: Equatable, Sendable {
    /// How many shortcuts TilePilot listens for itself, and how many skhd.zig has.
    var own = 0
    var helped = 0
    /// The user asked skhd.zig to take every shortcut.
    var helperTakesAll = false
    var helper = ShortcutHelper.State.off
    /// The program of another shortcut tool. Whichever started last gets the keys first.
    var otherListener: String?
    var needsAccessibility = false
    var problems: [ShortcutFile.Problem] = []

    var checkStatus: SystemCheckStatus {
        if case .stopped = helper { return .error }
        if needsAccessibility || !problems.isEmpty { return .warning }
        return own + helped == 0 || otherListener != nil ? .notice : .good
    }

    var summary: String {
        var sentences: [String] = []
        switch (own, helped) {
        case (0, 0):
            sentences.append("You have no shortcuts yet. Set one in TilePilot’s Shortcuts tab.")
        case (_, 0):
            sentences.append("TilePilot is listening for \(Self.count(own)).")
        case (0, _):
            sentences.append("skhd.zig is listening for \(Self.count(helped)).")
            if !helperTakesAll { sentences.append("Your skhdrc uses modes, which TilePilot can’t listen for itself.") }
        default:
            sentences.append("TilePilot is listening for \(Self.count(own)), and skhd.zig for \(helped) more.")
        }
        if case .stopped(let reason) = helper { sentences.append(reason) }
        if let otherListener { sentences.append("Another shortcut tool is running, so it can take keys before TilePilot does. It runs from \(otherListener).") }
        if needsAccessibility { sentences.append("Without Accessibility access for TilePilot, other apps can take the same keys first.") }
        if let first = problems.first {
            sentences.append("Line \(first.line) of skhdrc: \(first.text)")
            if problems.count > 1 { sentences.append("Another \(problems.count - 1) need a look too.") }
        }
        return sentences.joined(separator: " ")
    }

    private static func count(_ number: Int) -> String {
        number == 1 ? "1 shortcut" : "\(number) shortcuts"
    }
}
