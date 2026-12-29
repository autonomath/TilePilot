import Foundation

/// Reads and replaces the files TilePilot edits for the user. Each is backed up before it changes.
struct ConfigFileStore: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    let backupFolder: String

    /// Runs file work off the main thread.
    static func inBackground<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(with: Result(catching: work)) }
        }
    }

    // MARK: - Reading

    /// A file to edit, or empty text when there is none. Its lines end in "\n" here, whatever the file has.
    static func text(at path: String) throws -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        do {
            return withPlainLineEnds(try String(contentsOfFile: path, encoding: .utf8))
        } catch {
            throw Failure("Failed to read \(name(of: path)): \(error.localizedDescription)")
        }
    }

    /// A file to look at. One bad byte costs only its own character, not the whole file.
    static func readableText(at path: String) -> String? {
        FileManager.default.contents(atPath: path).map { withPlainLineEnds(String(decoding: $0, as: UTF8.self)) }
    }

    private static func withPlainLineEnds(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    private static func name(of path: String) -> String { (path as NSString).lastPathComponent }

    // MARK: - Writing

    func save(_ content: String, to path: String) throws {
        // People keep their settings elsewhere and link to them. The link stays, and its file changes.
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let manager = FileManager.default
        let draft = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).tmp-\(UUID().uuidString)")
        var backup: URL?
        do {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard manager.fileExists(atPath: file.path) else {
                try content.write(to: file, atomically: true, encoding: .utf8)
                return
            }
            backup = try backUp(file, named: Self.name(of: path))
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            // In Swift "\r\n" is one character, so this finds files where every line ends that way.
            let hasWindowsLineEnds = old.contains("\r\n") && !old.contains(Character("\n"))
            try (hasWindowsLineEnds ? content.replacingOccurrences(of: "\n", with: "\r\n") : content)
                .write(to: draft, atomically: true, encoding: .utf8)
            // This keeps the file's permissions.
            _ = try manager.replaceItemAt(file, withItemAt: draft)
        } catch {
            try? manager.removeItem(at: draft)
            if let backup, !manager.fileExists(atPath: file.path) { try? manager.copyItem(at: backup, to: file) }
            throw Failure("Failed to write \(Self.name(of: path)): \(error.localizedDescription)")
        }
    }

    // MARK: - Backups

    func restore(_ backupPath: String, to path: String) throws {
        guard FileManager.default.fileExists(atPath: backupPath) else { throw Failure("Selected backup file no longer exists.") }
        try save(Self.text(at: backupPath), to: path)
    }

    /// Newest first.
    func backups() -> [ConfigBackupInfo] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: backupFolder), includingPropertiesForKeys: keys, options: .skipsHiddenFiles
        )) ?? []
        return files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return ConfigBackupInfo(
                id: UUID(), path: file.path, createdAt: values.contentModificationDate ?? .distantPast, sizeBytes: Int64(values.fileSize ?? 0)
            )
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    private func backUp(_ file: URL, named name: String) throws -> URL {
        let folder = URL(fileURLWithPath: backupFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let copy = folder.appendingPathComponent("\(name)-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6)).bak")
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }
}
