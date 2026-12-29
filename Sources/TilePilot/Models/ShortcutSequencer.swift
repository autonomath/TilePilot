import Foundation

/// Follows shortcuts that take several presses in a row, such as ⌘Q twice.
struct ShortcutSequencer: Equatable, Sendable {
    /// What has been pressed of a shortcut that isn't finished.
    private(set) var pressed: [ShortcutChord] = []

    var isWaiting: Bool { !pressed.isEmpty }

    /// Takes one press and returns what to run now. While a longer shortcut could still follow,
    /// a shorter one waits.
    mutating func press(_ chord: ShortcutChord, among bindings: [ShortcutBinding]) -> [ShortcutBinding] {
        let soFar = pressed + [chord]
        if bindings.contains(where: { $0.chords.count > soFar.count && $0.chords.starts(with: soFar) }) {
            pressed = soFar
            return []
        }
        if let match = bindings.first(where: { $0.chords == soFar }) {
            pressed = []
            return [match]
        }
        guard isWaiting else { return [] }
        // The row was broken off. What came before runs on its own, and this press starts over.
        let shorter = giveUp(among: bindings)
        return (shorter.map { [$0] } ?? []) + press(chord, among: bindings)
    }

    /// The next press didn't come. Returns the shorter shortcut that was waiting, if there is one.
    mutating func giveUp(among bindings: [ShortcutBinding]) -> ShortcutBinding? {
        defer { pressed = [] }
        return bindings.first { $0.chords == pressed }
    }

    /// Every chord worth listening for right now.
    func wanted(among bindings: [ShortcutBinding]) -> Set<ShortcutChord> {
        var chords = Set(bindings.compactMap(\.chords.first))
        for binding in candidates(among: bindings) { chords.insert(binding.chords[pressed.count]) }
        return chords
    }

    /// The shortcuts that what was pressed so far can still become.
    func candidates(among bindings: [ShortcutBinding]) -> [ShortcutBinding] {
        guard isWaiting else { return [] }
        return bindings.filter { $0.chords.count > pressed.count && $0.chords.starts(with: pressed) }
    }

    /// Whether a shorter shortcut runs if nothing follows.
    func hasShorter(among bindings: [ShortcutBinding]) -> Bool {
        bindings.contains { $0.chords == pressed }
    }
}
