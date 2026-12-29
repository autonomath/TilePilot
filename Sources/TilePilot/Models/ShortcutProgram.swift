import Foundation

/// A shortcut's command that TilePilot can carry out itself, which saves starting a shell, the
/// yabai script, or a link. Anything it doesn't fully understand is left to the shell.
struct ShortcutProgram: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        /// What follows "yabai -m".
        case window([String])
        /// A tilepilot:// link.
        case link(URL)
    }

    enum Condition: Equatable, Sendable {
        case always, afterSuccess, afterFailure
    }

    struct Part: Equatable, Sendable {
        var condition: Condition
        var step: Step
    }

    var parts: [Part] = []

    init?(_ command: String) {
        var words: [String] = []
        var condition = Condition.always

        func finish(next: Condition) -> Bool {
            guard let step = Self.step(words) else { return false }
            parts.append(Part(condition: condition, step: step))
            words = []
            condition = next
            return true
        }

        var rest = Substring(command)
        while let character = rest.first {
            if character == " " || character == "\t" {
                rest.removeFirst()
            } else if character == ";" {
                rest.removeFirst()
                guard finish(next: .always) else { return nil }
            } else if rest.hasPrefix("&&") {
                rest.removeFirst(2)
                guard finish(next: .afterSuccess) else { return nil }
            } else if rest.hasPrefix("||") {
                rest.removeFirst(2)
                guard finish(next: .afterFailure) else { return nil }
            } else if character == "\"" || character == "'" {
                rest.removeFirst()
                guard let close = rest.firstIndex(of: character) else { return nil }
                let word = String(rest[..<close])
                rest = rest[rest.index(after: close)...]
                // Quotes next to other text, and anything the shell would fill in, belong to the shell.
                guard rest.first.map({ " \t;&|".contains($0) }) ?? true, !word.contains(where: { "$`\\!".contains($0) }) else { return nil }
                words.append(word)
            } else {
                let word = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || ":.,_=-/+".contains($0)) }
                guard !word.isEmpty else { return nil }
                rest = rest[word.endIndex...]
                guard rest.first.map({ " \t;&|".contains($0) }) ?? true else { return nil }
                words.append(String(word))
            }
        }
        // A trailing semicolon ends the last command. Nothing else may be left open.
        if words.isEmpty {
            guard !parts.isEmpty, condition == .always else { return nil }
        } else {
            guard finish(next: .always) else { return nil }
        }
    }

    /// Carries out the parts as a shell would. Returns the last failure that nothing made up for.
    @MainActor
    func run(window: ([String]) async -> CommandResult, link: (URL) -> Void) async -> CommandResult? {
        var succeeded = true
        var failure: CommandResult?
        for part in parts {
            switch part.condition {
            case .afterSuccess where !succeeded, .afterFailure where succeeded: continue
            case .afterFailure: failure = nil
            default: break
            }
            switch part.step {
            case .window(let words):
                let result = await window(words)
                succeeded = result.isSuccess
                if !succeeded { failure = result }
            case .link(let url):
                link(url)
                succeeded = true
            }
        }
        return failure
    }

    private static func step(_ words: [String]) -> Step? {
        if words.count > 2, words[0] == "yabai", words[1] == "-m" {
            let command = Array(words.dropFirst(2))
            return WindowCommand.parse(command) == nil ? nil : .window(command)
        }
        if words.count == 3, ["open", "/usr/bin/open"].contains(words[0]), words[1] == "-g",
           let url = URL(string: words[2]), url.scheme?.lowercased() == "tilepilot" {
            return .link(url)
        }
        return nil
    }

    /// Whether it does a single thing.
    var isOneCommand: Bool {
        guard parts.count == 1, case .window(let words) = parts[0].step else { return parts.count == 1 }
        return WindowCommand.parse(words)?.count == 1
    }

    /// Whether holding the keys should keep going: moving, sizing, and stepping through windows.
    var repeatsWhileHeld: Bool {
        guard let first = parts.first, case .window(let words) = first.step, let steps = WindowCommand.parse(words) else { return false }
        return steps.allSatisfy {
            switch $0.command {
            case .resize, .moveBy, .focusToward: true
            default: false
            }
        }
    }
}
