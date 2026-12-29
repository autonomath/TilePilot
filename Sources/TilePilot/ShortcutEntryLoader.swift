import Foundation

struct ShortcutLoadResult: Sendable {
    let entries: [ShortcutEntry]
    let filePath: String
    let issues: [String]
    /// False when there was no file, or none that could be read.
    var wasRead = true
}

/// Reads skhdrc into the rows Actions & Shortcuts lists.
final class ShortcutEntryLoader: Sendable {
    func loadShortcuts() async -> ShortcutLoadResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: self.loadShortcutsSync())
            }
        }
    }

    private func loadShortcutsSync() -> ShortcutLoadResult {
        let path = ShortcutFile.path
        guard let text = ConfigFileStore.readableText(at: path) else {
            return ShortcutLoadResult(entries: [], filePath: path, issues: ["There is no skhdrc at \(path) yet."], wasRead: false)
        }
        return read(text, filePath: path)
    }

    func read(_ raw: String, filePath path: String) -> ShortcutLoadResult {
        let lines = raw.components(separatedBy: "\n")
        var entries: [ShortcutEntry] = []
        var issues: [String] = []
        for piece in ShortcutFile.split(raw) where !piece.text.hasPrefix(".") && !piece.text.hasPrefix("::") {
            do {
                let statement = try ShortcutStatement(piece.text)
                // A shortcut that only presses other keys has a place of its own.
                guard let command = statement.command else { continue }
                entries.append(entry(for: statement, command: stripTrailingComment(command), line: piece.line, above: lines, filePath: path))
            } catch {
                let reason = (error as? ShortcutStatement.Complaint)?.text ?? "TilePilot can’t read this line."
                issues.append("Line \(piece.line): \(reason)")
            }
        }

        return ShortcutLoadResult(entries: entries, filePath: path, issues: Array(issues.prefix(50)))
    }

    private func entry(for statement: ShortcutStatement, command: String, line: Int, above lines: [String], filePath: String) -> ShortcutEntry {
        // A feature marker labels only what starts right below it.
        let marker = line > 1 ? lines[line - 2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let prefix = ShortcutEntry.managedFeatureMarkerPrefix
        return ShortcutEntry(
            id: UUID(),
            combo: statement.keys,
            command: command,
            category: categorize(command: command),
            sourceLine: line,
            sourceFile: filePath,
            warning: missingProgramWarning(for: command),
            managedFeatureID: marker.hasPrefix(prefix) ? String(marker.dropFirst(prefix.count)) : nil,
            statement: statement
        )
    }

    private func stripTrailingComment(_ rhs: String) -> String {
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        for index in rhs.indices {
            let ch = rhs[index]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                continue
            }
            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                continue
            }
            if ch == "#" && !inSingleQuote && !inDoubleQuote {
                let before = String(rhs[..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                return before.isEmpty ? rhs : before
            }
        }

        return rhs.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func categorize(command: String) -> String {
        let c = command.lowercased()
        if c.contains("yabai -m space") { return "Spaces" }
        if c.contains("yabai -m window") { return "Windows" }
        if c.contains("yabai -m display") { return "Displays" }
        if c.contains("skhd -k") { return "Macros" }
        if c.hasPrefix("open ") || c.contains(" open ") { return "Apps" }
        if c.contains("osascript") { return "Automation" }
        return "Other"
    }

    private func missingProgramWarning(for command: String) -> String? {
        guard let path = ShortcutFile.programPath(in: command), !FileManager.default.fileExists(atPath: path) else { return nil }
        return "Referenced path not found: \(path)"
    }
}
