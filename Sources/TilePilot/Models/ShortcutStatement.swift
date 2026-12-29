import Foundation

/// One shortcut in skhdrc as text: its keys, and what they do in which apps. Actions & Shortcuts
/// shows and changes it, and ShortcutFile turns it into something to listen for.
struct ShortcutStatement: Hashable, Codable, Sendable {
    struct Complaint: Error {
        var text: String
        init(_ text: String) { self.text = text }
    }

    enum Action: Hashable, Codable, Sendable {
        /// A shell command.
        case run(String)
        /// Presses other keys instead.
        case press(String)
        case switchMode(String)
        /// Leaves the keys to the app.
        case leave

        fileprivate var text: String {
            switch self {
            case .run(let command): ": \(command)"
            case .press(let keys): "| \(keys)"
            case .switchMode(let mode): "; \(mode)"
            case .leave: "~"
            }
        }
    }

    struct AppRule: Hashable, Codable, Sendable {
        /// As written. "@name" is a group that skhd.zig knows.
        var app: String
        var action: Action
    }

    /// Where a shortcut works.
    enum Reach: Hashable, Sendable {
        case everyApp
        case except([String])
        case only([String])
        /// It does different things in different apps, which only skhdrc can show.
        case mixed
    }

    var modes: [String] = []
    /// One for each press in a row, spelled the way skhdrc does.
    var presses: [String]
    /// The app gets the keys as well.
    var passesOn = false
    var apps: [AppRule] = []
    /// What happens in every other app.
    var elsewhere: Action?

    init(presses: [String], elsewhere: Action) {
        self.presses = presses
        self.elsewhere = elsewhere
    }

    // MARK: - Reading

    /// Reads one statement, cut out by ShortcutFile.split.
    init(_ source: String) throws {
        // The keys end where the action starts.
        guard let end = source.firstIndex(where: { ":[;|~".contains($0) }) else {
            throw Complaint("There’s no command after the keys. Write a colon, then what to run.")
        }
        let sign = source[end]
        let body = source[source.index(after: end)...]
        var head = Self.trimmed(source[..<end])
        if sign == "~", head.isEmpty || head.hasSuffix("-") { throw Self.backtickComplaint }
        if let separator = head.firstIndex(of: "<") {
            modes = head[..<separator].split(separator: ",").map(Self.trimmed)
            head = Self.trimmed(head[head.index(after: separator)...])
        }
        if head.hasSuffix("->") {
            passesOn = true
            head = Self.trimmed(head.dropLast(2))
        }
        presses = head.split(separator: ",", omittingEmptySubsequences: false).map(Self.trimmed)
        switch sign {
        case ":": elsewhere = .run(try Self.command(body))
        case "|": elsewhere = .press(Self.trimmed(body))
        case ";": elsewhere = .switchMode(Self.trimmed(body))
        case "~": elsewhere = .leave
        default: try readApps(body)
        }
    }

    private mutating func readApps(_ body: Substring) throws {
        guard body.hasSuffix("]") else { throw Complaint("The list of apps has no closing bracket.") }
        let nothingToRun = Complaint("An app has nothing to run. Write a colon and a command, or ~ to leave the key to it.")
        var rest = body.dropLast()
        while true {
            rest = rest.drop(while: \.isWhitespace)
            guard let first = rest.first else { break }
            var app: String?
            switch first {
            case "\"":
                guard let close = rest.dropFirst().firstIndex(of: "\"") else { throw Complaint("An app name has no closing quote.") }
                app = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
            case "@":
                let name = rest.prefix { !$0.isWhitespace && !":~|;".contains($0) }
                app = String(name)
                rest = rest[name.endIndex...]
            case "*":
                rest = rest.dropFirst()
            default:
                throw Complaint("Put app names in quotes, or write * for every other app.")
            }
            rest = rest.drop(while: \.isWhitespace)
            guard let sign = rest.popFirst() else { throw nothingToRun }
            let action: Action
            switch sign {
            case ":":
                let command = Self.commandPrefix(of: rest)
                rest = rest[command.endIndex...]
                action = .run(try Self.command(command))
            case "|", ";":
                let text = rest.prefix { !"\n\"*@".contains($0) }
                rest = rest[text.endIndex...]
                action = sign == "|" ? .press(Self.trimmed(text)) : .switchMode(Self.trimmed(text))
            case "~":
                action = .leave
            default:
                throw nothingToRun
            }
            if let app { apps.append(AppRule(app: app, action: action)) } else { elsewhere = action }
        }
        guard !apps.isEmpty || elsewhere != nil else { throw Complaint("The list of apps is empty.") }
    }

    private static func command(_ text: Substring) throws -> String {
        let command = trimmed(text)
        guard !command.isEmpty else { throw Complaint("There’s no command after the colon.") }
        return command
    }

    /// The command at the start of the text, up to the end of its line.
    private static func commandPrefix(of text: Substring) -> Substring {
        var index = text.startIndex
        while index < text.endIndex, text[index] != "\n" {
            if text[index] == "\\", text.index(after: index) < text.endIndex { index = text.index(after: index) }
            index = text.index(after: index)
        }
        return text[..<index]
    }

    private static func trimmed(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let backtickComplaint = Complaint("Write 0x32 for the backtick key.")

    // MARK: - Writing

    /// The keys alone, which also identify the shortcut.
    var keys: String {
        (modes.isEmpty ? "" : modes.joined(separator: ", ") + " < ") + presses.joined(separator: ", ")
    }

    var text: String {
        let head = keys + (passesOn ? " ->" : "")
        guard !apps.isEmpty else { return "\(head) \((elsewhere ?? .leave).text)" }
        let rules = apps.map { rule in
            let name = rule.app.hasPrefix("@") ? rule.app : "\"\(rule.app.filter { $0 != "\"" })\""
            return "    \(name) \(rule.action.text)"
        }
        return ([head + " ["] + rules + (elsewhere.map { ["    * \($0.text)"] } ?? []) + ["]"]).joined(separator: "\n")
    }

    // MARK: - Changing

    var isPressedTwice: Bool {
        presses.count == 2 && ShortcutComboIdentity.normalized(presses[0]) == ShortcutComboIdentity.normalized(presses[1])
    }

    /// Puts new keys in place. A shortcut that is pressed twice stays that way.
    mutating func record(_ keys: String) {
        presses = Array(repeating: keys, count: isPressedTwice ? 2 : 1)
    }

    /// What it does, wherever it works.
    var mainAction: Action? {
        ([elsewhere].compactMap { $0 } + apps.map(\.action)).first { $0 != .leave }
    }

    var command: String? {
        if case .run(let command)? = mainAction { return command }
        return nil
    }

    /// The keys it presses instead of running something.
    var pressedInstead: String? {
        if case .press(let keys)? = mainAction { return keys }
        return nil
    }

    /// Gives it something else to do in the same apps.
    mutating func setMainAction(_ action: Action) {
        guard let old = mainAction else { return }
        if elsewhere == old { elsewhere = action }
        for index in apps.indices where apps[index].action == old { apps[index].action = action }
    }

    var reach: Reach {
        guard let first = apps.first else { return .everyApp }
        let names = apps.map(\.app)
        guard apps.allSatisfy({ $0.action == first.action }), !names.contains(where: { $0.hasPrefix("@") }) else { return .mixed }
        let others = elsewhere ?? .leave
        if first.action == .leave { return others == .leave ? .mixed : .except(names) }
        return others == .leave ? .only(names) : .mixed
    }

    /// Does the same thing in other apps. An empty list means every app.
    mutating func setReach(_ reach: Reach) {
        guard let action = mainAction else { return }
        switch reach {
        case .except(let names) where !names.isEmpty:
            apps = names.map { AppRule(app: $0, action: .leave) }
            elsewhere = action
        case .only(let names) where !names.isEmpty:
            apps = names.map { AppRule(app: $0, action: action) }
            elsewhere = nil
        case .mixed:
            break
        default:
            apps = []
            elsewhere = action
        }
    }
}
