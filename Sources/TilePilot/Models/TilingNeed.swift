import Foundation

/// When yabai has to run. It tiles windows, and TilePilot does everything else itself, so with
/// nothing tiled it stays off.
struct TilingNeed: Equatable, Sendable {
    /// Desktops switched to tiled (true) or floating (false).
    var desktopPreferences: [Int: Bool] = [:]
    /// Desktops yabai is tiling right now.
    var tiledDesktops: Set<Int> = []
    /// The desktops there are, or nil while unknown. One that was removed needs no tiling.
    var desktops: Set<Int>?
    var hasTiledWorkSet = false
    /// Hover focus and a cursor that follows focus. Only yabai offers them.
    var usesFocusFeatures = false
    /// Shortcuts with commands that take yabai, such as going back to the last desktop.
    var hasShortcutsForYabai = false
    var config = YabaiConfigNeed()

    var isNeeded: Bool {
        desktopPreferences.contains { $0.value && desktops?.contains($0.key) != false }
            // A desktop switched to floating is about to stop tiling.
            || tiledDesktops.contains { desktopPreferences[$0] != false }
            || hasTiledWorkSet
            || usesFocusFeatures
            || hasShortcutsForYabai
            || config.usesFocusFeatures
            || config.tilesDesktops
            || config.hasOwnAutomation
    }
}

/// What the user's yabairc asks of yabai, read from the whole file.
struct YabaiConfigNeed: Equatable, Sendable {
    /// New desktops tile by default, or one of them is set to.
    var tilesDesktops = false
    /// Hover focus, or a cursor that follows focus.
    var usesFocusFeatures = false
    /// Signals, or rules that do more than decide what tiles. These work without tiling.
    var hasOwnAutomation = false

    init() {}

    init(content: String) {
        var defaultLayoutTiles = false
        var tilesOneDesktop = false
        var hoverFocus = false
        var cursorFollows = false
        for words in YabaiConfigCommands.words(in: content) {
            func value(after name: String) -> String? {
                words.firstIndex(of: name).flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil }
            }
            switch words[0] {
            case "config":
                // The last line about a setting wins.
                if let mode = value(after: "focus_follows_mouse") { hoverFocus = mode != "off" }
                if let state = value(after: "mouse_follows_focus") { cursorFollows = state != "off" }
                guard let layout = value(after: "layout") else { continue }
                let tiles = layout == "bsp" || layout == "stack"
                if words.contains("--space") {
                    tilesOneDesktop = tilesOneDesktop || tiles
                } else {
                    defaultLayoutTiles = tiles
                }
            case "space":
                let layout = value(after: "--layout")
                tilesOneDesktop = tilesOneDesktop || layout == "bsp" || layout == "stack"
            case "signal":
                hasOwnAutomation = hasOwnAutomation || words.contains("--add")
            case "rule":
                hasOwnAutomation = hasOwnAutomation || words.contains("--add")
                    && words.contains { word in Self.lastingEffects.contains { word.hasPrefix($0 + "=") } }
            default:
                continue
            }
        }
        tilesDesktops = defaultLayoutTiles || tilesOneDesktop
        usesFocusFeatures = hoverFocus || cursorFollows
    }

    /// What a rule can do to windows on a floating desktop.
    private static let lastingEffects = [
        "space", "display", "grid", "native-fullscreen", "mouse_follows_focus", "sticky", "sub-layer", "opacity", "scratchpad",
    ]
}

/// The commands in a yabairc, each as the words after "yabai -m".
enum YabaiConfigCommands {
    static func words(in content: String) -> [[String]] {
        var result: [[String]] = []
        var command = ""
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if command.isEmpty, line.hasPrefix("#") { continue }
            // yabai's own example spreads one command over many lines.
            if line.hasSuffix("\\") {
                command += line.dropLast() + " "
                continue
            }
            let words = (command + line).split(whereSeparator: \.isWhitespace)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"';")) }
            command = ""
            if let message = words.firstIndex(where: { ["-m", "--message"].contains($0) }), message + 2 < words.count { result.append(Array(words[(message + 1)...])) }
        }
        return result
    }
}
