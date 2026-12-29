import Foundation

struct TilePilotActionMeta: Sendable {
    let title: String
    let subtitle: String
    let category: String
    let requiresLiveState: Bool
    let disableInDegradedMode: Bool
}

enum TilePilotActionCatalog {
    static func meta(for actionID: TilePilotActionID) -> TilePilotActionMeta {
        switch actionID {
        case .balanceSpace:
            return .init(
                title: "Rebalance Tile Sizes",
                subtitle: "Redistribute space so tiled windows on this desktop are closer in size",
                category: "Layouts",
                requiresLiveState: true,
                disableInDegradedMode: true
            )
        case .layoutBSPAndBalance:
            return .init(
                title: "Desktop Tiling On & Rebalance",
                subtitle: "Turn on tiled layout for this desktop and rebalance existing tiles",
                category: "Layouts",
                requiresLiveState: true,
                disableInDegradedMode: true
            )
        case .layoutStack:
            return .init(
                title: "Stack Layout",
                subtitle: "Show windows in a stack layout on the current desktop",
                category: "Layouts",
                requiresLiveState: true,
                disableInDegradedMode: true
            )
        case .toggleFloat:
            return .init(
                title: "Toggle Floating/Tiled",
                subtitle: "Switch the focused window between floating and tiled",
                category: "Window",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .focusWest:
            return .init(
                title: "Focus Left",
                subtitle: "Move focus to the window on the left",
                category: "Focus",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .focusEast:
            return .init(
                title: "Focus Right",
                subtitle: "Move focus to the window on the right",
                category: "Focus",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .focusNorth:
            return .init(
                title: "Focus Up",
                subtitle: "Move focus to the window above",
                category: "Focus",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .focusSouth:
            return .init(
                title: "Focus Down",
                subtitle: "Move focus to the window below",
                category: "Focus",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .fillWorkArea:
            return .init(
                title: "Fill Work Area",
                subtitle: "Resize the focused floating window to fill the Work Area on its display",
                category: "Window",
                requiresLiveState: true,
                disableInDegradedMode: false
            )
        case .browserReliefPlaceholder:
            return .init(
                title: "Browser Relief",
                subtitle: "Planned helper workflow",
                category: "Layouts",
                requiresLiveState: false,
                disableInDegradedMode: true
            )
        }
    }

    /// What the action does, in yabai's words. TilePilot carries out all but the tiling itself.
    static func commands(for actionID: TilePilotActionID) -> [[String]] {
        switch actionID {
        case .balanceSpace: return [["space", "--balance"]]
        case .layoutBSPAndBalance: return [["space", "--layout", "bsp"], ["space", "--balance"]]
        case .layoutStack: return [["space", "--layout", "stack"]]
        case .toggleFloat: return [["window", "--toggle", "float"]]
        case .focusWest: return [["window", "--focus", "west"]]
        case .focusEast: return [["window", "--focus", "east"]]
        case .focusNorth: return [["window", "--focus", "north"]]
        case .focusSouth: return [["window", "--focus", "south"]]
        // Fill runs in AppModel because it needs live geometry and verification.
        case .fillWorkArea, .browserReliefPlaceholder: return []
        }
    }

    static func failureMessage(for actionID: TilePilotActionID, commandResult result: CommandResult) -> String {
        let stderr = trimForUI(result.stderr).lowercased()
        let title = meta(for: actionID).title

        if stderr.contains("could not connect") {
            return "\(title) didn’t run because yabai is not responding. Start or restart yabai, then try again."
        }
        if stderr.contains("no such file") || stderr.contains("not found") {
            return "\(title) didn’t run because yabai is not installed."
        }
        if stderr.contains("scripting-addition") {
            return "\(title) is not supported by TilePilot on this setup."
        }
        let trimmed = trimForUI(result.stderr)
        if trimmed.isEmpty {
            return "\(title) didn’t work."
        }
        return "\(title) didn’t work: \(trimmed)"
    }
}
