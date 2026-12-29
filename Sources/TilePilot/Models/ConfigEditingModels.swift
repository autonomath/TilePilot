import Foundation

struct ConfigBackupInfo: Identifiable, Codable, Sendable {
    let id: UUID
    let path: String
    let createdAt: Date
    let sizeBytes: Int64
}

struct EditorTarget: Equatable, Sendable {
    let path: String
    let line: Int?
}

enum EditableFileKind: String, Codable, CaseIterable, Sendable {
    case yabairc
    case skhdrc
    case script
    case other

    var displayName: String {
        switch self {
        case .yabairc: return "yabairc"
        case .skhdrc: return "skhdrc"
        case .script: return "script"
        case .other: return "file"
        }
    }
}

struct EditableConfigFile: Identifiable, Codable, Sendable, Hashable {
    let path: String
    let displayName: String
    let kind: EditableFileKind
    let exists: Bool

    var id: String { path }

    init(path: String) {
        self.path = path
        displayName = (path as NSString).lastPathComponent
        exists = FileManager.default.fileExists(atPath: path)
        switch path {
        case YabaiRulesConfigService.path: kind = .yabairc
        case ShortcutFile.path: kind = .skhdrc
        default: kind = (path as NSString).pathExtension.lowercased() == "sh" ? .script : .other
        }
    }
}

struct EditableFileDocumentState: Sendable {
    let file: EditableConfigFile
    let content: String
    let backups: [ConfigBackupInfo]
}
