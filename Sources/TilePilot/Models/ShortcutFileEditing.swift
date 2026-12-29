import Foundation

/// Changes to skhdrc that leave every other line exactly as it was.
extension ShortcutFile {
    /// The file with one shortcut changed, or taken out when "change" returns nil. Nil when "line" no
    /// longer starts a shortcut with those keys, or that shortcut shares a line with something else.
    static func changing(
        shortcutAt line: Int,
        keys: String,
        in text: String,
        _ change: (ShortcutStatement) -> ShortcutStatement?
    ) -> String? {
        guard let piece = split(text).first(where: { $0.line == line }),
              let statement = try? ShortcutStatement(piece.text),
              ShortcutComboIdentity.normalized(statement.keys) == ShortcutComboIdentity.normalized(keys) else { return nil }
        var lines = text.components(separatedBy: "\n")
        let range = piece.line - 1..<piece.lastLine
        guard range.upperBound <= lines.count, split(lines[range].joined(separator: "\n")).count == 1 else { return nil }
        let written = lines[range].joined(separator: "\n")
        lines.replaceSubrange(range, with: change(statement).map { [rewriting(written, from: statement, to: $0)] } ?? [])
        return lines.joined(separator: "\n")
    }

    /// New keys go in front of the rest exactly as it was written, with its comments. Any other change
    /// writes the shortcut anew.
    private static func rewriting(_ written: String, from old: ShortcutStatement, to new: ShortcutStatement) -> String {
        var onlyNewKeys = old
        onlyNewKeys.presses = new.presses
        guard onlyNewKeys == new, let sign = written.firstIndex(where: { ":[;|~".contains($0) }), !written[..<sign].contains("#") else {
            return new.text
        }
        return "\(written.prefix { $0 == " " || $0 == "\t" })\(new.keys)\(new.passesOn ? " ->" : "") \(written[sign...])"
    }
}

/// Changes to TilePilot's own part of skhdrc. Each thing it keeps there sits below a marker line.
enum ManagedShortcuts {
    static let beginMarker = "# >>> TILEPILOT MANAGED BEGIN"
    static let endMarker = "# <<< TILEPILOT MANAGED END"
    /// Apps where every shortcut is off.
    static let quietAppsMarker = "# TILEPILOT_OFF_IN_APPS"
    static let quitTwiceMarker = "# TILEPILOT_QUIT_TWICE"
    static let quitTwice = "cmd - q, cmd - q | cmd - q"

    static func isQuitTwice(_ shortcut: ShortcutStatement) -> Bool {
        let quit = ShortcutComboIdentity.normalized("cmd - q")
        return shortcut.isPressedTwice && ShortcutComboIdentity.normalized(shortcut.presses[0]) == quit
            && shortcut.pressedInstead.map(ShortcutComboIdentity.normalized) == quit
    }

    static func featureMarker(_ id: String) -> String { ShortcutEntry.managedFeatureMarkerPrefix + id }

    /// The statement right below a marker.
    static func statement(below marker: String, in body: String) -> String? {
        location(of: marker, in: body).flatMap { found in found.piece?.text }
    }

    /// Puts a statement below its marker, in place of the one there. Nil takes out both.
    static func setting(_ statement: String?, below marker: String, in body: String) -> String {
        var lines = body.components(separatedBy: "\n")
        guard let found = location(of: marker, in: body) else {
            return statement.map { adding("\(marker)\n\($0)", to: body) } ?? body
        }
        let range = found.index..<(found.piece?.lastLine ?? found.index + 1)
        if let statement {
            lines.replaceSubrange(range, with: [marker, statement])
            return lines.joined(separator: "\n")
        }
        lines.removeSubrange(range)
        if found.index < lines.count, isBlank(lines[found.index]) { lines.remove(at: found.index) }
        // An older version may have left the same marker twice.
        return setting(nil, below: marker, in: lines.joined(separator: "\n"))
    }

    static func adding(_ text: String, to body: String) -> String {
        guard let last = body.components(separatedBy: "\n").last, !(body.isEmpty || isBlank(last)) else { return body + text }
        return "\(body)\n\n\(text)"
    }

    static func quietAppsStatement(_ apps: [String]) -> String? {
        apps.isEmpty ? nil : ".blacklist [\(apps.map { "\"\($0.filter { $0 != "\"" })\"" }.joined(separator: " "))]"
    }

    private static func location(of marker: String, in body: String) -> (index: Int, piece: ShortcutFile.Piece?)? {
        let lines = body.components(separatedBy: "\n")
        guard let index = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == marker }) else { return nil }
        // Counting from 1, the marker is line index + 1 and its statement starts right after.
        return (index, ShortcutFile.split(body).first { $0.line == index + 2 })
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
}
