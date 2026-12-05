import Foundation

/// The yabai or skhd binary TilePilot runs, as found by the setup check.
struct HelperBinaryUsage: Equatable, Sendable {
    let helper: ManagedHelperKind
    let path: String
    /// First line of `--version`, such as `yabai-v7.1.17`.
    let versionOutput: String?
    let isManaged: Bool
    /// The version this TilePilot build bundles, if it bundles this helper.
    let bundledVersion: String?

    var installedVersion: String? {
        versionOutput
            .flatMap(HelperVersion.numbers(in:))
            .map { $0.map(String.init).joined(separator: ".") }
    }

    /// Set when TilePilot runs another copy of a helper it bundles.
    var externalNote: ExternalHelperNote? {
        guard !isManaged, let bundledVersion else { return nil }
        let folder = (path as NSString).deletingLastPathComponent
        let using = installedVersion.map { "Using \(helper.displayName) \($0) from \(folder)." }
            ?? "Using \(helper.displayName) from \(folder)."
        return ExternalHelperNote(
            detail: "\(using) TilePilot includes \(bundledVersion).",
            isOlderThanBundled: installedVersion.map { HelperVersion.isOlder($0, than: bundledVersion) } ?? false
        )
    }
}

struct ExternalHelperNote: Equatable, Sendable {
    let detail: String
    let isOlderThanBundled: Bool
}

enum HelperVersion {
    /// The first dotted version in text such as `yabai-v7.1.17` or `0.3.9`.
    static func numbers(in text: String) -> [Int]? {
        let runs = text.split { !(($0.isASCII && $0.isNumber) || $0 == ".") }
        for run in runs {
            let parts = run.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            if parts.count >= 2, parts.allSatisfy({ $0 != nil }) {
                return parts.compactMap { $0 }
            }
        }
        return nil
    }

    static func isOlder(_ installed: String, than bundled: String) -> Bool {
        guard let lhs = numbers(in: installed), let rhs = numbers(in: bundled) else { return false }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

enum ExternalHelperLaunchAgent {
    /// True when a LaunchAgent plist starts this helper's executable, whatever the file is called.
    static func starts(_ helper: ManagedHelperKind, plistData: Data) -> Bool {
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let dictionary = plist as? [String: Any],
              let program = (dictionary["Program"] as? String) ?? (dictionary["ProgramArguments"] as? [String])?.first else {
            return false
        }
        return URL(fileURLWithPath: program).lastPathComponent == helper.executableName
    }

    /// Where a replaced helper's LaunchAgent file is kept, so it no longer loads at login.
    static func backupURL(for agent: URL, in directory: URL, date: Date, exists: (URL) -> Bool) -> URL {
        let plain = directory.appendingPathComponent(agent.lastPathComponent)
        guard exists(plain) else { return plain }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = agent.deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent("\(stem)-\(formatter.string(from: date)).plist")
    }
}
