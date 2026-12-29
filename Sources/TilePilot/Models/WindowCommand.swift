import Foundation

/// A window or desktop command written for yabai that TilePilot can carry out itself.
/// Shortcuts and keyboard layers keep yabai's words, so they work the same whether it runs or not.
enum WindowCommand: Equatable, Sendable {
    enum Direction: String, Sendable {
        case west, south, north, east
    }

    enum Place: Equatable, Sendable {
        case next, previous, first, last
        case number(Int)

        init?(_ word: String) {
            switch word {
            case "next": self = .next
            case "prev": self = .previous
            case "first": self = .first
            case "last": self = .last
            default:
                guard let number = Int(word), number > 0 else { return nil }
                self = .number(number)
            }
        }

        /// The place this names in `all`, counting from `current`.
        func resolved(from current: Int, in all: [Int]) -> Int? {
            switch self {
            case .first: return all.first
            case .last: return all.last
            case .number(let number): return all.contains(number) ? number : nil
            case .next, .previous:
                guard let index = all.firstIndex(of: current) else { return nil }
                let target = index + (self == .next ? 1 : -1)
                return all.indices.contains(target) ? all[target] : nil
            }
        }
    }

    enum Edge: Sendable {
        case left, right, top, bottom
    }

    case focusToward(Direction)
    case focusWindow
    case close
    case minimize
    case raise
    case toggleFloating
    case fill
    case resize(Edge, dx: Double, dy: Double)
    case resizeTo(width: Double, height: Double)
    case moveBy(dx: Double, dy: Double)
    case moveTo(x: Double, y: Double)
    case grid(rows: Int, columns: Int, x: Int, y: Int, width: Int, height: Int)
    case sendToDesktop(Place, follow: Bool)
    case sendToDisplay(Place, follow: Bool)
    case focusDesktop(Place)
    case focusDisplay(Place)
    /// "desktop" is nil for the current one.
    case setLayout(String, desktop: Int?)
    /// Something among tiles, so it means nothing on a floating desktop.
    case rearrangeTiles

    /// Whether a tiled window needs other treatment. Asking yabai about tiles takes a while.
    var dependsOnTiles: Bool {
        switch self {
        case .focusWindow, .close, .minimize, .raise, .focusDesktop, .focusDisplay, .setLayout: false
        default: true
        }
    }

    /// One command, the window it names (nil for the focused one), and yabai's own words for it.
    struct Step: Equatable, Sendable {
        var command: WindowCommand
        var windowID: Int?
        var words: [String]
    }

    /// Reads what follows `yabai -m`. One message can hold several commands, like
    /// `window --toggle float --grid 4:4:1:1:2:2`. Nil when any of them is something only yabai knows.
    static func parse(_ arguments: [String]) -> [Step]? {
        guard let domain = arguments.first else { return nil }
        var rest = arguments.dropFirst()
        let target = rest.first.flatMap { Int($0) }
        if target != nil { rest = rest.dropFirst() }

        var parts: [[String]] = []
        for word in rest {
            if word.hasPrefix("--") {
                parts.append([word])
            } else if parts.isEmpty {
                return nil
            } else {
                parts[parts.count - 1].append(word)
            }
        }

        var steps: [Step] = []
        for part in parts {
            // "--space next --focus" sends the window and goes along.
            if part == ["--focus"], let last = steps.last, let following = last.command.followed {
                steps[steps.count - 1].command = following
                steps[steps.count - 1].words += part
                continue
            }
            guard part.count <= 2, let (command, windowID) = read(domain, part[0], part.count > 1 ? part[1] : "", target: target) else {
                return nil
            }
            steps.append(Step(command: command, windowID: windowID, words: [domain] + (target.map { [String($0)] } ?? []) + part))
        }
        return steps.isEmpty ? nil : steps
    }

    /// Whether a shell command asks yabai for something that takes yabai.
    static func needsYabai(_ command: String) -> Bool {
        let withoutComments = command.replacingOccurrences(of: #"(^|\s)#[^\n]*"#, with: "", options: .regularExpression)
        let parts = withoutComments.components(separatedBy: CharacterSet(charactersIn: ";&|(){}`\n"))
        return parts.contains { part in
            let words = part.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            guard let message = words.firstIndex(where: { ["-m", "--message"].contains($0) }), message > 0,
                  words[message - 1].hasSuffix("yabai") else { return false }
            // What follows a > is a file, and a variable is usually a number.
            let arguments = words[(message + 1)...].prefix { !$0.contains(">") }.map { $0.contains("$") ? "1" : $0 }
            return arguments.first != "query" && parse(arguments) == nil
        }
    }

    private var followed: WindowCommand? {
        switch self {
        case .sendToDesktop(let place, _): .sendToDesktop(place, follow: true)
        case .sendToDisplay(let place, _): .sendToDisplay(place, follow: true)
        default: nil
        }
    }

    private static func read(_ domain: String, _ name: String, _ value: String, target: Int?) -> (WindowCommand, Int?)? {
        switch (domain, name) {
        case ("window", "--focus"):
            if value.isEmpty { return target.map { (.focusWindow, $0) } }
            if let direction = Direction(rawValue: value) { return (.focusToward(direction), target) }
            if tileOrder.contains(value) { return (.rearrangeTiles, target) }
            return Int(value).map { (.focusWindow, $0) }
        case ("window", "--close"), ("window", "--minimize"), ("window", "--raise"):
            // Taking "--close recent" for the window in front would close the wrong one.
            guard value.isEmpty || Int(value) != nil else { return nil }
            return (name == "--close" ? .close : name == "--minimize" ? .minimize : .raise, Int(value) ?? target)
        case ("window", "--toggle"):
            switch value {
            case "float": return (.toggleFloating, target)
            case "zoom-fullscreen": return (.fill, target)
            case "zoom-parent", "split": return (.rearrangeTiles, target)
            default: return nil
            }
        case ("window", "--resize"): return resize(value).map { ($0, target) }
        case ("window", "--move"): return move(value).map { ($0, target) }
        case ("window", "--grid"):
            let cells = value.split(separator: ":").compactMap { Int($0) }
            guard cells.count == 6, cells.allSatisfy({ (0...1000).contains($0) }), cells[0] > 0, cells[1] > 0 else { return nil }
            return (.grid(rows: cells[0], columns: cells[1], x: cells[2], y: cells[3], width: cells[4], height: cells[5]), target)
        case ("window", "--space"): return Place(value).map { (.sendToDesktop($0, follow: false), target) }
        case ("window", "--display"): return Place(value).map { (.sendToDisplay($0, follow: false), target) }
        case ("window", "--warp"), ("window", "--swap"), ("window", "--stack"), ("window", "--insert"), ("window", "--ratio"):
            return (.rearrangeTiles, target)
        case ("space", "--layout"):
            return ["bsp", "stack", "float"].contains(value) ? (.setLayout(value, desktop: target), nil) : nil
        case ("space", _) where target != nil, ("display", _) where target != nil:
            return nil
        case ("space", "--focus"): return Place(value).map { (.focusDesktop($0), nil) }
        case ("space", "--balance"), ("space", "--equalize"), ("space", "--rotate"), ("space", "--mirror"),
             ("space", "--padding"), ("space", "--gap"):
            return (.rearrangeTiles, nil)
        case ("space", "--toggle"): return ["padding", "gap"].contains(value) ? (.rearrangeTiles, nil) : nil
        case ("display", "--focus"): return Place(value).map { (.focusDisplay($0), nil) }
        default: return nil
        }
    }

    /// Places in yabai's own order of tiles.
    private static let tileOrder: Set<String> = [
        "next", "prev", "first", "last", "stack.next", "stack.prev", "stack.first", "stack.last",
    ]

    /// Points on a screen. Anything beyond, or not a number, would overflow further on.
    private static func points(_ text: String) -> Double? {
        Double(text).flatMap { abs($0) <= 100_000 ? $0 : nil }
    }

    private static func resize(_ value: String) -> WindowCommand? {
        let parts = value.split(separator: ":").map(String.init)
        guard parts.count == 3, let dx = points(parts[1]), let dy = points(parts[2]) else { return nil }
        switch parts[0] {
        case "abs": return .resizeTo(width: dx, height: dy)
        case "left": return .resize(.left, dx: dx, dy: dy)
        case "right": return .resize(.right, dx: dx, dy: dy)
        case "top": return .resize(.top, dx: dx, dy: dy)
        case "bottom": return .resize(.bottom, dx: dx, dy: dy)
        default: return nil
        }
    }

    private static func move(_ value: String) -> WindowCommand? {
        let parts = value.split(separator: ":").map(String.init)
        guard parts.count == 3, let x = points(parts[1]), let y = points(parts[2]) else { return nil }
        return parts[0] == "abs" ? .moveTo(x: x, y: y) : parts[0] == "rel" ? .moveBy(dx: x, dy: y) : nil
    }

    /// The frame a move, resize, or grid command asks for. `area` is where grids go.
    func frame(from frame: CGRect, area: CGRect) -> CGRect? {
        switch self {
        case .resize(.left, let dx, _):
            let width = max(1, frame.width - dx)
            return CGRect(x: frame.maxX - width, y: frame.minY, width: width, height: frame.height)
        case .resize(.right, let dx, _):
            return CGRect(x: frame.minX, y: frame.minY, width: max(1, frame.width + dx), height: frame.height)
        case .resize(.top, _, let dy):
            let height = max(1, frame.height - dy)
            return CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        case .resize(.bottom, _, let dy):
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(1, frame.height + dy))
        case .resizeTo(let width, let height):
            return CGRect(x: frame.minX, y: frame.minY, width: max(1, width), height: max(1, height))
        case .moveBy(let dx, let dy):
            return frame.offsetBy(dx: dx, dy: dy)
        case .moveTo(let x, let y):
            return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
        case .grid(let rows, let columns, let x, let y, let width, let height):
            let cell = CGSize(width: area.width / CGFloat(columns), height: area.height / CGFloat(rows))
            return CGRect(
                x: area.minX + cell.width * CGFloat(min(x, columns - 1)),
                y: area.minY + cell.height * CGFloat(min(y, rows - 1)),
                width: cell.width * CGFloat(max(1, min(width, columns - x))),
                height: cell.height * CGFloat(max(1, min(height, rows - y)))
            ).integral
        default:
            return nil
        }
    }
}
