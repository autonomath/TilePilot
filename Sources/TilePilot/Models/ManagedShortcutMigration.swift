import Foundation

/// Older versions ran yabai scripts for some shortcuts. TilePilot does those things itself now, and
/// the scripts fail while yabai is off, so its own section of skhdrc moves on to the new commands.
enum ManagedShortcutMigration {
    /// "commands" maps feature IDs to what their shortcuts should run. Keys stay as they are, and so
    /// does every line without a feature marker right above it.
    static func replacingScripts(in body: String, commands: [String: String]) -> String {
        var lines = body.components(separatedBy: "\n")
        for index in lines.indices.dropFirst() where lines[index].contains("/.config/yabai/scripts/") {
            let marker = lines[index - 1].trimmingCharacters(in: .whitespaces)
            guard marker.hasPrefix(ShortcutEntry.managedFeatureMarkerPrefix),
                  let command = commands[marker.dropFirst(ShortcutEntry.managedFeatureMarkerPrefix.count).trimmingCharacters(in: .whitespaces)],
                  let colon = lines[index].firstIndex(of: ":") else {
                continue
            }
            lines[index] = lines[index][...colon] + " " + command
        }
        return lines.joined(separator: "\n")
    }
}
