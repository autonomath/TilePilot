import Foundation

/// Who listens for what: TilePilot takes every shortcut it can, and skhd.zig gets the rest.
struct ShortcutPlan: Equatable, Sendable {
    struct HelperLine: Equatable, Sendable {
        /// Where it starts in skhdrc.
        var line: Int
        var text: String
        var isShortcut: Bool
    }

    /// What TilePilot listens for itself.
    var own: [ShortcutBinding] = []
    /// What skhd.zig listens for, with the names and options that needs. Empty when it has no work.
    var helper: [HelperLine] = []
    /// Lines that never run because an earlier one uses the same keys for something else.
    var repeats: [ShortcutFile.Problem] = []

    var helperShortcutCount: Int { helper.filter(\.isShortcut).count }

    /// "unreadable" are lines skhd.zig turned down.
    init(
        _ file: ShortcutFile,
        helperTakesAll: Bool = false,
        unreadable: Set<Int> = []
    ) {
        let takesAll = helperTakesAll || file.statements.contains { $0.content == .mode }
        // A key can't have two listeners: skhd.zig would take the press before TilePilot sees it.
        var shared: Set<ShortcutChord> = []
        for statement in file.statements {
            if case .extra(let chords) = statement.content, let first = chords.first { shared.insert(first) }
        }

        var firstLines: [[ShortcutChord]: ShortcutBinding] = [:]
        var helperNeeded = false
        for statement in file.statements {
            var line = HelperLine(line: statement.line, text: statement.text, isShortcut: true)
            switch statement.content {
            case .shortcut(let binding):
                if let first = firstLines[binding.chords] {
                    if first.apps != binding.apps || first.elsewhere != binding.elsewhere {
                        repeats.append(.init(line: binding.line, text: "Never runs, because line \(first.line) already uses these keys."))
                    }
                    continue
                }
                firstLines[binding.chords] = binding
                guard takesAll || binding.chords.contains(where: shared.contains) else {
                    own.append(binding)
                    continue
                }
            case .extra, .mode:
                break
            case .definition, .setting:
                line.isShortcut = false
            }
            guard !unreadable.contains(statement.line) else { continue }
            helperNeeded = helperNeeded || line.isShortcut
            helper.append(line)
        }
        if !helperNeeded { helper = [] }
    }

    /// skhd.zig's config file. "commandFolder" goes first on its path, so shortcuts written for
    /// yabai reach TilePilot's own command.
    func helperConfig(commandFolder: String) -> (text: String, lines: [Int]) {
        var text = ["# Written by TilePilot from ~/.config/skhd/skhdrc. Edit that file instead.", ".path \"\(commandFolder)\""]
        var lines = [0, 0]
        for entry in helper {
            for piece in entry.text.split(separator: "\n", omittingEmptySubsequences: false) {
                text.append(String(piece))
                lines.append(entry.line)
            }
        }
        return (text.joined(separator: "\n") + "\n", lines)
    }
}
