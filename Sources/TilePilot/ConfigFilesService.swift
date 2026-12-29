import AppKit
import Foundation

/// The files behind TilePilot's Config Files tab: yabairc, skhdrc, and the scripts shortcuts run.
final class ConfigFilesService: Sendable {
    func discoverFiles(shortcuts: [ShortcutEntry]) async -> [EditableConfigFile] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: Self.files(for: shortcuts)) }
        }
    }

    func loadDocument(path: String) async throws -> EditableFileDocumentState {
        try await ConfigFileStore.inBackground { try Self.document(path) }
    }

    /// Returns the file as it is now.
    func saveFile(path: String, content: String) async throws -> EditableFileDocumentState {
        try await ConfigFileStore.inBackground {
            try Self.store(for: path).save(content, to: path)
            return try Self.document(path)
        }
    }

    func restoreBackup(filePath: String, backupPath: String) async throws -> EditableFileDocumentState {
        try await ConfigFileStore.inBackground {
            try Self.store(for: filePath).restore(backupPath, to: filePath)
            return try Self.document(filePath)
        }
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private static func document(_ path: String) throws -> EditableFileDocumentState {
        EditableFileDocumentState(
            file: EditableConfigFile(path: path), content: try ConfigFileStore.text(at: path), backups: store(for: path).backups()
        )
    }

    private static func files(for shortcuts: [ShortcutEntry]) -> [EditableConfigFile] {
        let core = [YabaiRulesConfigService.path, ShortcutFile.path]
        let scriptFolder = URL(fileURLWithPath: YabaiRulesConfigService.path).deletingLastPathComponent().appendingPathComponent("scripts")
        let scripts = ((try? FileManager.default.contentsOfDirectory(
            at: scriptFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []).filter { $0.pathExtension.lowercased() == "sh" }.map(\.path)
        let used = shortcuts.compactMap { ShortcutFile.programPath(in: $0.command) }.filter { !isBinary($0) }
        let others = Set(scripts + used).subtracting(core).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return (core + others).map(EditableConfigFile.init(path:))
    }

    /// Shortcut commands often start with a system tool such as `/usr/bin/open`. Those are
    /// programs, not editable scripts, so they stay out of the file list. Missing files are kept
    /// (they show as missing) and text scripts are kept.
    private static func isBinary(_ path: String) -> Bool {
        if ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/", "/System/"].contains(where: path.hasPrefix) { return true }
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return ((try? handle.read(upToCount: 512)) ?? Data()).contains(0)
    }

    /// Each file has a backup folder of its own, named so that files of the same name stay apart.
    private static func store(for path: String) -> ConfigFileStore {
        let name = (path as NSString).lastPathComponent.replacingOccurrences(of: " ", with: "_")
        let hash = path.utf8.reduce(UInt64(5381)) { (($0 << 5) &+ $0) &+ UInt64($1) }
        let root = NSString(string: "~/.config/tilepilot/backups/files").expandingTildeInPath
        return ConfigFileStore(backupFolder: "\(root)/\(name)-\(String(hash, radix: 16))")
    }
}
