import Foundation

enum ManagedHelperKind: String, Codable, CaseIterable, Sendable {
    case yabai
    /// skhd.zig, or whatever else listens for shortcuts under that program name.
    case shortcutListener = "skhd"

    /// The helpers launchd runs for TilePilot. TilePilot listens for shortcuts itself, and starts
    /// skhd.zig as its own child when it needs it.
    static let services: [ManagedHelperKind] = [.yabai]

    var executableName: String { rawValue }

    var launchAgentLabel: String {
        "com.klode.tilepilot.\(rawValue)"
    }

    var displayName: String {
        rawValue
    }
}

struct BundledHelperDefinition: Codable, Sendable {
    let helper: ManagedHelperKind
    let version: String
    let architecture: String
    let checksumSHA256: String
}

struct BundledHelperManifest: Codable, Sendable {
    let generatedAt: Date
    let helpers: [BundledHelperDefinition]
}

struct ManagedInstalledHelper: Codable, Sendable {
    let helper: ManagedHelperKind
    let version: String
    let architecture: String
    let installedPath: String
    let sourceChecksumSHA256: String
}

struct ManagedHelperInstallState: Codable, Sendable {
    let updatedAt: Date
    let helpers: [ManagedInstalledHelper]
    let launchAgentsInstalled: Bool
    let servicesBootstrapped: Bool
}
