import Foundation

/// One key press, or one click of a mouse button, with the modifiers held.
struct ShortcutChord: Hashable, Sendable {
    enum Trigger: Hashable, Sendable {
        /// A physical key.
        case key(UInt16)
        /// 1 is the left button, 2 the right, 3 the wheel, 4 goes back, and 5 goes forward.
        case mouseButton(Int)
    }

    var trigger: Trigger
    var modifiers: KeyboardLayerModifiers = []
}

enum ShortcutResponse: Hashable, Sendable {
    /// A shell command.
    case run(String)
    /// Presses another key instead.
    case press(ShortcutChord)
}

/// A shortcut from skhdrc that TilePilot can listen for.
struct ShortcutBinding: Hashable, Sendable {
    struct AppRule: Hashable, Sendable {
        /// Lowercased, because upper and lower case count as the same.
        var app: String
        /// Nil leaves the key to the app.
        var response: ShortcutResponse?
    }

    /// Where it starts in the file, counting from 1.
    var line: Int
    /// One chord, or several to press one after the other.
    var chords: [ShortcutChord]
    var apps: [AppRule] = []
    /// For every app without a rule of its own. Nil leaves the key to the app.
    var elsewhere: ShortcutResponse?

    /// "names" are the names the app in front goes by, lowercased.
    func response(inApp names: Set<String>) -> ShortcutResponse? {
        if let rule = apps.first(where: { names.contains($0.app) }) { return rule.response }
        return elsewhere
    }
}

/// What skhdrc says. A line that can't be read costs only that line.
struct ShortcutFile: Equatable, Sendable {
    struct Problem: Equatable, Sendable {
        var line: Int
        var text: String
    }

    struct Statement: Equatable, Sendable {
        enum Content: Equatable, Sendable {
            case shortcut(ShortcutBinding)
            /// Something only skhd.zig can listen for. "chords" are its keys, with left and right
            /// modifiers taken as the same.
            case extra(chords: [ShortcutChord])
            /// Modes decide what every other shortcut means, so skhd.zig then runs the whole file.
            case mode
            /// A name that skhd.zig's lines may use.
            case definition
            /// An option that applies to every shortcut.
            case setting
        }

        var line: Int
        var text: String
        var content: Content
        /// The shortcut as written, when this is one.
        var shortcut: ShortcutStatement?
        /// TilePilot's marker on the line right above.
        var marker: String?
    }

    struct QuietApp: Hashable, Sendable {
        /// As written.
        var name: String
        var line: Int
    }

    /// A statement as cut out of the file, without comments. Lines count from 1.
    struct Piece: Equatable, Sendable {
        var line: Int
        var lastLine: Int
        var text: String
    }

    var statements: [Statement] = []
    /// Apps where every shortcut is off.
    var quietApps: [QuietApp] = []
    /// How long to wait for the next key of a shortcut pressed in a row, when the file says so.
    var sequenceTimeout: TimeInterval?
    var shell: String?
    var searchPaths: [String] = []
    var problems: [Problem] = []
    /// The lines between TilePilot's markers, which are TilePilot's to change.
    private(set) var managedLines = 0..<0

    /// "keyCode" finds a letter or digit on the current keyboard layout. "folder" is where the file
    /// is, for the files it loads.
    init(_ text: String, folder: String = "", keyCode: (Character) -> UInt16?) {
        let lines = text.components(separatedBy: "\n")
        if let begin = lines.firstIndex(where: { $0.contains(ManagedShortcuts.beginMarker) }),
           let end = lines[begin...].firstIndex(where: { $0.contains(ManagedShortcuts.endMarker) }) {
            managedLines = begin + 1..<end + 1
        }
        for piece in Self.split(text) {
            do {
                guard var statement = try read(piece, folder: folder, keyCode: keyCode) else { continue }
                let above = piece.line > 1 ? lines[piece.line - 2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                statement.marker = above.hasPrefix("# TILEPILOT_") ? above : nil
                statements.append(statement)
            } catch {
                let text = (error as? Complaint)?.text ?? "TilePilot can’t read this line."
                problems.append(Problem(line: piece.line, text: text))
            }
        }
    }

    private typealias Complaint = ShortcutStatement.Complaint

    // MARK: - Splitting

    /// Cuts the file into statements: a line, or everything up to the bracket that closes a list.
    static func split(_ text: String) -> [Piece] {
        let characters = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var result: [Piece] = []
        var index = 0
        var line = 1

        func skipLine() {
            while index < characters.count, characters[index] != "\n" { index += 1 }
        }
        /// Moves past a command, which runs to the end of the line, or further after a backslash.
        func skipCommand() {
            while index < characters.count, characters[index] != "\n" {
                if characters[index] == "\\", index + 1 < characters.count {
                    if characters[index + 1] == "\n" { line += 1 }
                    index += 1
                }
                index += 1
            }
        }
        /// The next character that means something, without moving there.
        func upcoming() -> Character? {
            var position = index
            while position < characters.count {
                if characters[position] == "#" {
                    while position < characters.count, characters[position] != "\n" { position += 1 }
                } else if characters[position].isWhitespace {
                    position += 1
                } else {
                    return characters[position]
                }
            }
            return nil
        }

        while index < characters.count {
            let character = characters[index]
            if character == "\n" { line += 1; index += 1; continue }
            if character.isWhitespace { index += 1; continue }
            if character == "#" { skipLine(); continue }

            let start = line
            var source = ""
            var depth = 0
            var isComplete = false
            /// Definitions and options carry no key, so their line end is the end.
            let isDirective = character == "."
            if character == ":", index + 1 < characters.count, characters[index + 1] == ":" {
                source = "::"
                index += 2
                isComplete = true
            }
            scan: while index < characters.count {
                let character = characters[index]
                switch character {
                case "#":
                    skipLine()
                    continue scan
                case "\n":
                    if depth == 0 {
                        if isComplete || isDirective { break scan }
                        guard let next = upcoming(), "[:;|~+-<>,".contains(next) else { break scan }
                    }
                    line += 1
                case "\"":
                    let begin = index
                    index += 1
                    while index < characters.count, characters[index] != "\"", characters[index] != "\n" { index += 1 }
                    if index < characters.count, characters[index] == "\"" { index += 1 }
                    source += String(characters[begin..<index])
                    continue scan
                case "[", "{":
                    depth += 1
                case "]", "}":
                    depth -= 1
                    if depth <= 0 {
                        source.append(character)
                        index += 1
                        guard isDirective else { break scan }
                        // ".remap key [device] { … }" goes on after its first bracket closes.
                        depth = 0
                        continue scan
                    }
                case ":" where !source.contains("{"):
                    let begin = index
                    skipCommand()
                    source += String(characters[begin..<index])
                    if depth == 0 { break scan }
                    continue scan
                case ";", "|", "~":
                    isComplete = true
                default:
                    break
                }
                source.append(character)
                index += 1
            }
            // Whatever follows a closing bracket on its line starts a statement of its own.
            result.append(Piece(line: start, lastLine: line, text: source.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return result
    }

    // MARK: - Reading

    /// Nil for a line that asks for nothing.
    private mutating func read(_ piece: Piece, folder: String, keyCode: (Character) -> UInt16?) throws -> Statement? {
        let source = piece.text
        if source.hasPrefix("::") { return Statement(line: piece.line, text: source, content: .mode) }
        if source.hasPrefix(".") {
            let option = try readOption(source, line: piece.line, folder: folder)
            return Statement(line: piece.line, text: option.text, content: option.content)
        }
        let shortcut = try ShortcutStatement(source)
        if shortcut.apps.isEmpty, shortcut.elsewhere == .leave { return nil }
        let content = try Self.content(of: shortcut, line: piece.line, keyCode: keyCode)
        return Statement(line: piece.line, text: source, content: content, shortcut: shortcut)
    }

    private static func content(of shortcut: ShortcutStatement, line: Int, keyCode: (Character) -> UInt16?) throws -> Statement.Content {
        let actions = shortcut.apps.map(\.action) + [shortcut.elsewhere].compactMap { $0 }
        let switchesMode = actions.contains { if case .switchMode = $0 { true } else { false } }
        guard shortcut.modes.isEmpty || shortcut.modes == ["default"], !switchesMode else { return .mode }

        // "->" and groups of apps are skhd.zig's. A hotkey can't let its keys go on to the app.
        var needsHelper = shortcut.passesOn || shortcut.apps.contains { $0.app.hasPrefix("@") }
        var chords: [ShortcutChord] = []
        for press in shortcut.presses {
            let reading = try chord(press, keyCode: keyCode)
            needsHelper = needsHelper || !reading.isOwn
            if let chord = reading.chord { chords.append(chord) }
        }
        func response(to action: ShortcutStatement.Action?) throws -> ShortcutResponse? {
            switch action {
            case .run(let command):
                // "@name" runs a command that .define wrote out for skhd.zig.
                needsHelper = needsHelper || command.hasPrefix("@")
                return .run(command)
            case .press(let keys):
                let target = try target(keys, keyCode: keyCode)
                needsHelper = needsHelper || target == nil
                return target.map(ShortcutResponse.press)
            case .switchMode, .leave, nil:
                return nil
            }
        }
        let binding = ShortcutBinding(
            line: line, chords: chords,
            apps: try shortcut.apps.map { .init(app: $0.app.lowercased(), response: try response(to: $0.action)) },
            elsewhere: try response(to: shortcut.elsewhere)
        )
        return needsHelper ? .extra(chords: chords) : .shortcut(binding)
    }

    private mutating func readOption(_ source: String, line: Int, folder: String) throws -> (text: String, content: Statement.Content) {
        let name = source.dropFirst().prefix { $0.isLetter || $0 == "_" }
        let value = source.dropFirst(name.count + 1).trimmingCharacters(in: .whitespacesAndNewlines)
        // Every other piece between quotes is a value.
        let strings = value.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        switch name {
        case "blacklist":
            guard !strings.isEmpty else { throw Complaint("Put app names in quotes, between brackets.") }
            quietApps += strings.map { QuietApp(name: $0, line: line) }
            return (source, .setting)
        case "sequence_timeout":
            let digits = value.prefix(while: \.isNumber)
            let unit = value.dropFirst(digits.count)
            guard let number = Double(digits), number > 0, ["", "ms", "s"].contains(unit) else {
                throw Complaint("Write the time as 300ms or 1s.")
            }
            sequenceTimeout = unit == "s" ? number : number / 1000
            return (source, .setting)
        case "shell":
            guard let first = strings.first else { throw Complaint("Put the shell’s path in quotes.") }
            shell = first
            return (source, .setting)
        case "path":
            guard !strings.isEmpty else { throw Complaint("Put the folder in quotes.") }
            searchPaths += strings
            return (source, .setting)
        case "load":
            guard let first = strings.first else { throw Complaint("Put the file’s path in quotes.") }
            let path = NSString(string: first).expandingTildeInPath
            return (".load \"\(path.hasPrefix("/") || folder.isEmpty ? path : folder + "/" + path)\"", .extra(chords: []))
        case "define", "alias":
            return (source, .definition)
        case "remap", "taphold", "device":
            throw Complaint("TilePilot can’t remap keys from here. Use a Keyboard Layer for that.")
        default:
            throw Complaint("TilePilot doesn’t know an option called “.\(name)”.")
        }
    }

    // MARK: - Keys

    /// "chord" is nil when only skhd.zig can name the key.
    private static func chord(_ text: String, keyCode: (Character) -> UInt16?) throws -> (chord: ShortcutChord?, isOwn: Bool) {
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let key = parts.last, !key.isEmpty else { throw Complaint("A key is missing.") }
        var modifiers: KeyboardLayerModifiers = []
        var isOwn = true
        var usesFn = false
        if parts.count == 2 {
            for name in parts[0].split(separator: "+", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
                switch name {
                case "ctrl": modifiers.insert(.control)
                case "shift": modifiers.insert(.shift)
                case "alt": modifiers.insert(.option)
                case "cmd": modifiers.insert(.command)
                case "hyper": modifiers.formUnion(.hyper)
                case "meh": modifiers.formUnion([.control, .shift, .option])
                case "fn": usesFn = true
                case "lctrl", "rctrl": modifiers.insert(.control); isOwn = false
                case "lshift", "rshift": modifiers.insert(.shift); isOwn = false
                case "lalt", "ralt": modifiers.insert(.option); isOwn = false
                case "lcmd", "rcmd": modifiers.insert(.command); isOwn = false
                case let name where name.hasPrefix("$"): return (nil, false)
                case "": throw Complaint("A modifier is missing.")
                case "option", "opt": throw Complaint("Write “alt” for the Option key.")
                case "command": throw Complaint("Write “cmd” for the Command key.")
                case "control": throw Complaint("Write “ctrl” for the Control key.")
                default: throw Complaint("TilePilot doesn’t know a modifier called “\(name)”.")
                }
            }
        }
        if key.hasPrefix("$") || mediaKeys.contains(key) { return (nil, false) }
        if key.hasPrefix("mouse"), let button = Int(key.dropFirst(5)), (1...5).contains(button) {
            // Taking over the left or right button could lock someone out of their Mac.
            return (ShortcutChord(trigger: .mouseButton(button), modifiers: modifiers), isOwn && !usesFn && button > 2)
        }
        let code: UInt16
        if key.count == 1, let character = key.lowercased().first, character.isASCII, character.isLetter || character.isNumber {
            guard let found = keyCode(character) else { throw Complaint("The current keyboard layout has no \(key.uppercased()) key.") }
            code = found
        } else if key.lowercased().hasPrefix("0x"), let number = UInt16(key.dropFirst(2), radix: 16) {
            code = number
        } else if let named = ShortcutRecordingKey.keyCodesByName[key] {
            code = named
        } else if key == "~" || key == "`" {
            throw ShortcutStatement.backtickComplaint
        } else {
            throw Complaint("TilePilot doesn’t know a key called “\(key)”.")
        }
        // Arrows, navigation keys, and F-keys always carry Fn. With any other key it has to be held.
        if usesFn, !ShortcutRecordingKey.carriesFn(code) { isOwn = false }
        return (ShortcutChord(trigger: .key(code), modifiers: modifiers), isOwn)
    }

    /// The key a shortcut presses instead, or nil when only skhd.zig can press it.
    private static func target(_ text: String, keyCode: (Character) -> UInt16?) throws -> ShortcutChord? {
        let reading = try chord(text, keyCode: keyCode)
        if case .mouseButton = reading.chord?.trigger { return reading.chord }
        return reading.isOwn ? reading.chord : nil
    }

    private static let mediaKeys: Set<String> = [
        "sound_up", "sound_down", "mute", "play", "previous", "next", "rewind", "fast",
        "brightness_up", "brightness_down", "illumination_up", "illumination_down",
    ]
}

extension ShortcutFile {
    var bindings: [ShortcutBinding] {
        statements.compactMap { if case .shortcut(let binding) = $0.content { binding } else { nil } }
    }

    func statement(below marker: String) -> Statement? {
        statements.first { $0.marker == marker }
    }

    /// Shortcuts that press other keys instead of running something.
    var keySenders: [Statement] {
        statements.filter { $0.shortcut?.pressedInstead != nil }
    }
}
