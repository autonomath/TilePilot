import Foundation

/// yabai checks a few conditions at launch and quits at once when one fails, writing a known
/// "abort.." line to its error log. TilePilot's LaunchAgent starts it only once, so it stays
/// stopped until the cause is fixed and the user starts tiling again.
enum HelperStartFailureReason: Equatable, Sendable {
    case accessibilityNotAllowed
    case separateSpacesOff
}

struct HelperStartFailure: Equatable, Sendable {
    let helper: ManagedHelperKind
    let reason: HelperStartFailureReason
}

struct HelperStartFailureAdvice: Equatable, Sendable {
    let problem: String
    let fix: String
}

enum HelperStartFailureDiagnosis {
    /// The cause named by the newest recognized abort line in `errorLog`.
    static func failure(for helper: ManagedHelperKind, errorLog: String) -> HelperStartFailure? {
        for line in errorLog.split(whereSeparator: \.isNewline).reversed() {
            if let reason = reason(for: helper, line: String(line)) {
                return HelperStartFailure(helper: helper, reason: reason)
            }
        }
        return nil
    }

    /// `retry` says what to do once the cause is fixed.
    static func advice(
        for failures: [HelperStartFailure],
        retry: String = "click Start Tiling again"
    ) -> HelperStartFailureAdvice? {
        guard !failures.isEmpty else { return nil }
        var problems: [String] = []
        var fixes: [String] = []

        let accessibilityNames = failures
            .filter { $0.reason == .accessibilityNotAllowed }
            .map(\.helper.displayName)
        if !accessibilityNames.isEmpty {
            let names = accessibilityNames.joined(separator: " and ")
            problems.append("macOS has not allowed \(names) in Accessibility yet.")
            fixes.append("Turn on \(names) in System Settings > Privacy & Security > Accessibility.")
        }

        if failures.contains(where: { $0.reason == .separateSpacesOff }) {
            problems.append("yabai needs Displays have separate Spaces turned on.")
            fixes.append("Turn it on in System Settings > Desktop & Dock > Mission Control, then log out and back in.")
        }

        fixes.append("Then \(retry).")
        return HelperStartFailureAdvice(
            problem: problems.joined(separator: " "),
            fix: fixes.joined(separator: " ")
        )
    }

    private static func reason(for helper: ManagedHelperKind, line: String) -> HelperStartFailureReason? {
        switch helper {
        case .yabai:
            if line.contains("could not access accessibility features") {
                return .accessibilityNotAllowed
            }
            if line.contains("'display has separate spaces' is disabled") {
                return .separateSpacesOff
            }
        case .shortcutListener:
            break
        }
        return nil
    }
}
