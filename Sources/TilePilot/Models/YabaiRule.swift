import Foundation

/// One rule from "yabai -m rule --list".
struct YabaiRule: Decodable, Equatable, Sendable {
    let app: String
    let title: String
    let role: String
    let subrole: String
    /// Whether the windows it matches tile, or nil when it says nothing about that.
    let manage: Bool?
    let isOneShot: Bool
    let flags: String

    private enum CodingKeys: String, CodingKey {
        case app, title, role, subrole, manage, flags
        case isOneShot = "one-shot"
    }

    static func list(from json: String) -> [YabaiRule] {
        (try? JSONDecoder().decode([YabaiRule].self, from: Data(json.utf8))) ?? []
    }

    /// What follows "rule --apply" to repeat only the tiling part of this rule, or nil when it has
    /// none. The rest of a rule may move a window or make it full screen.
    var tilingArguments: [String]? {
        guard let manage, !isOneShot, let flags = UInt32(flags.dropFirst(2), radix: 16) else { return nil }
        // The flags tell app=Finder from app!=Finder.
        let filters: [(name: String, pattern: String, excludes: UInt32)] = [
            ("app", app, 0x10), ("title", title, 0x20), ("role", role, 0x40), ("subrole", subrole, 0x80),
        ]
        return filters.filter { !$0.pattern.isEmpty }.map { $0.name + (flags & $0.excludes == 0 ? "=" : "!=") + $0.pattern }
            + ["manage=\(manage ? "on" : "off")"]
    }
}
