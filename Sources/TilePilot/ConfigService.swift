import Foundation

struct ConfigDocumentState: Sendable {
    let filePath: String
    let fileExists: Bool
    let fullContent: String
    let managedSectionBody: String
    let hasManagedSection: Bool
    let backups: [ConfigBackupInfo]
}

/// TilePilot's part of skhdrc.
final class ConfigService: Sendable {
    private let section = ManagedSection(beginMarker: ManagedShortcuts.beginMarker, endMarker: ManagedShortcuts.endMarker)
    private let store = ConfigFileStore(backupFolder: NSString(string: "~/.config/tilepilot/backups/skhdrc").expandingTildeInPath)

    func loadConfigDocument() async throws -> ConfigDocumentState {
        try await ConfigFileStore.inBackground { [self] in
            let content = try ConfigFileStore.text(at: ShortcutFile.path)
            let body = try section.body(in: content)
            return ConfigDocumentState(
                filePath: ShortcutFile.path,
                fileExists: FileManager.default.fileExists(atPath: ShortcutFile.path),
                fullContent: content,
                managedSectionBody: body ?? DefaultShortcutProfile.managedSectionBody(),
                hasManagedSection: body != nil,
                backups: store.backups()
            )
        }
    }

    func saveManagedSection(body: String) async throws {
        try await ConfigFileStore.inBackground { [self] in
            // A line that can't be read costs only that line, and Actions & Shortcuts names it.
            try store.save(section.setting(body, in: ConfigFileStore.text(at: ShortcutFile.path)), to: ShortcutFile.path)
        }
    }

    func restoreBackup(path: String) async throws {
        try await ConfigFileStore.inBackground { [self] in try store.restore(path, to: ShortcutFile.path) }
    }

    /// `~` has another meaning in skhdrc, but older release defaults wrote `… - ~ :` for the
    /// backtick key. 0x32 is the same key.
    static func repairedManagedSectionBody(_ body: String) -> String {
        body.replacingOccurrences(of: #"(?m)^([^#:\n]*)-[ \t]*~([ \t]*:)"#, with: "$1- 0x32$2", options: .regularExpression)
    }
}
