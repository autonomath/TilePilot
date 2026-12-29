import Foundation

/// A shortcut or menu command that fails leaves no trace on screen, because the reason shows only in
/// TilePilot's window. A note at the top of the screen says it there.
@MainActor
extension AppModel {
    /// Whether a failure of what runs now belongs on screen. Tasks started from it inherit this.
    @TaskLocal static var notesFailures = false

    static let noWindowThatWay = "No window that way."

    /// At the edge of a desktop, everyone sees why nothing happened. The others are yabai's words for it.
    private static let goesWithoutSaying = [
        noWindowThatWay, "ward managed window", "next managed window", "prev managed window", "next stacked window", "prev stacked window",
        "ward display", "bsp node fence",
    ]

    /// Runs after each new error message. Whether it is a failure shows once whoever set it has also
    /// said what did happen.
    func noteFailure(_ reason: String) {
        guard Self.notesFailures else { return }
        Task {
            if lastErrorMessage == reason, lastActionMessage == nil { showWhyNothingHappened(reason) }
        }
    }

    static func isWorthSaying(_ reason: String) -> Bool { !goesWithoutSaying.contains(where: reason.contains) }

    func showWhyNothingHappened(_ reason: String) {
        let gist = Self.gist(of: reason)
        guard Self.isWorthSaying(gist) else { return }
        shortcutReminder.show(gist, systemImage: "exclamationmark.triangle.fill", seconds: 4)
    }

    /// A failing script can have a lot to say. Its last line is the one that counts.
    static func gist(of reason: String) -> String {
        let last = reason.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }
        return KeyboardLayerActionCatalog.preview(last.map(String.init) ?? reason, limit: 200)
    }

    /// For a key press that did nothing, in TilePilot's window and on screen.
    func reportFailure(_ message: String) {
        lastErrorMessage = message
        lastActionMessage = nil
        showWhyNothingHappened(message)
    }

    func reportFailure(_ title: String, _ result: CommandResult) {
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        reportFailure(detail.isEmpty ? "\(title) didn’t work." : "\(title) didn’t work: \(detail)")
    }
}
