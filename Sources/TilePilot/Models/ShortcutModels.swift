import Foundation

struct ShortcutEntry: Identifiable, Sendable {
    static let managedFeatureMarkerPrefix = "# TILEPILOT_FEATURE "

    let id: UUID
    let combo: String
    let command: String
    let category: String
    let sourceLine: Int
    let sourceFile: String
    let warning: String?
    /// Feature named by the marker on the line above; recording that feature rewrites this line.
    var managedFeatureID: String? = nil
    /// The whole shortcut: several presses in a row, and the apps it works in.
    var statement: ShortcutStatement? = nil

    var stableKey: String {
        "\(combo)\n\(command)"
    }
}

enum DirectionalShortcutGroup: String, CaseIterable, Sendable {
    case focusWindow
    case moveWindow
    case swapWindow
    case resizeWindow

    var title: String {
        switch self {
        case .focusWindow: return "Focus"
        case .moveWindow: return "Move"
        case .swapWindow: return "Swap"
        case .resizeWindow: return "Resize"
        }
    }

    var explanation: String {
        switch self {
        case .focusWindow: return "Goes to the window in that direction."
        case .moveWindow: return "Moves the window to another place in the tiled layout."
        case .swapWindow: return "Trades places with the tiled window in that direction."
        case .resizeWindow: return "Moves that edge of the window."
        }
    }

    var menuTitle: String {
        switch self {
        case .focusWindow: return "Focus (IJKL)"
        case .moveWindow: return "Move Window (IJKL)"
        case .resizeWindow: return "Resize Window (IJKL)"
        case .swapWindow: return "Swap Window (IJKL)"
        }
    }
}

enum DirectionalShortcutDirection: String, CaseIterable, Sendable {
    case up
    case left
    case down
    case right

    var sortRank: Int {
        switch self {
        case .up: return 0
        case .left: return 1
        case .down: return 2
        case .right: return 3
        }
    }

    var label: String {
        switch self {
        case .up: return "Up"
        case .left: return "Left"
        case .down: return "Down"
        case .right: return "Right"
        }
    }

    var arrow: String {
        switch self {
        case .up: return "↑"
        case .left: return "←"
        case .down: return "↓"
        case .right: return "→"
        }
    }
}

struct DirectionalShortcutBinding: Identifiable, Sendable {
    let group: DirectionalShortcutGroup
    let direction: DirectionalShortcutDirection
    let entry: ShortcutEntry

    var id: String {
        "\(group.rawValue)-\(direction.rawValue)-\(entry.stableKey)"
    }
}

/// The categories in Actions & Shortcuts, in the order they appear.
enum UnifiedControlGroup: String, CaseIterable, Sendable {
    case tools
    case tilingLayout
    case focusedWindow
    case templates
    case workSets
    case desktops
    case keyboardTiling
    case tilePilot
    case custom

    var title: String {
        switch self {
        case .tools: return "Tools"
        case .tilingLayout: return "Arrange Windows"
        case .focusedWindow: return "Focused Window"
        case .templates: return "Templates"
        case .workSets: return "Work Sets"
        case .desktops: return "Desktops & Displays"
        case .keyboardTiling: return "Keyboard-Only Tiling"
        case .tilePilot: return "TilePilot"
        case .custom: return "Your Own Shortcuts"
        }
    }

    /// What's inside, in a few words, so a closed category says whether to open it.
    var summary: String {
        switch self {
        case .tools: return "Features with their own window or mode"
        case .tilingLayout: return "Grids, tiles, and floating"
        case .focusedWindow: return "Float, fill, or keep on top"
        case .templates: return "Your saved floating layouts"
        case .workSets: return "Windows grouped by task"
        case .desktops: return "Switch desktops or move windows there"
        case .keyboardTiling: return "i3-style keys to focus, move, and resize"
        case .tilePilot: return "Open, set up, change a shortcut"
        case .custom: return "Other lines in your skhdrc"
        }
    }

    var systemImage: String {
        switch self {
        case .tools: return "wrench.and.screwdriver"
        case .tilingLayout: return "square.grid.3x3"
        case .focusedWindow: return "macwindow"
        case .templates: return "rectangle.3.offgrid"
        case .workSets: return "square.stack.3d.up"
        case .desktops: return "display.2"
        case .keyboardTiling: return "keyboard"
        case .tilePilot: return "gearshape"
        case .custom: return "terminal"
        }
    }

    var sortRank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// A feature with its own window or mode, in the order Tools lists them. Raw values are feature IDs.
/// The right-click menu always has all of them, so they can't be pinned.
enum TilePilotTool: String, CaseIterable, Sendable {
    case soloWindow = "action.solo-window"
    case windowPicker = "screen.pick-windows-to-tile"
    case megamap = "app.open-megamap"
    case workArea = "app.toggle-work-area"
    case holdToMove = "app.toggle-hold-to-move"

    init?(_ featureID: FeatureControlID?) {
        guard let featureID else { return nil }
        self.init(rawValue: featureID.rawValue)
    }

    var featureID: FeatureControlID { FeatureControlID(rawValue: rawValue) }

    /// What it does, short enough to stay in view.
    var summary: String {
        switch self {
        case .soloWindow: return "Centers one window and covers the rest"
        case .windowPicker: return "Arranges only the windows you choose"
        case .megamap: return "Shows every desktop at once"
        case .workArea: return "Keeps windows in part of a display"
        case .holdToMove: return "Moves or resizes the window under the pointer without a click"
        }
    }

    var systemImage: String {
        switch self {
        case .soloWindow: return "rectangle.center.inset.filled"
        case .windowPicker: return "checklist"
        case .megamap: return "map"
        case .workArea: return "rectangle.inset.filled"
        case .holdToMove: return "hand.point.up.left"
        }
    }

    var helpTopic: ContextHelpTopic {
        switch self {
        case .soloWindow: return .soloWindow
        case .windowPicker: return .windowPicker
        case .megamap: return .megamap
        case .workArea: return .workArea
        case .holdToMove: return .holdToMove
        }
    }

    /// The tab with its settings. Nil for a tool that opens a window of its own.
    var settingsTab: TilePilotTab? {
        switch self {
        case .soloWindow: return .appearance
        case .windowPicker, .megamap: return nil
        case .workArea: return .workArea
        case .holdToMove: return .windowBehavior
        }
    }
}

struct ShortcutsCatalogSection: Identifiable, Sendable {
    let group: UnifiedControlGroup
    let items: [ShortcutsDisplayItem]

    var id: String { group.rawValue }
}

/// Which sections of Actions & Shortcuts are open, saved as a comma-separated list. Tools start
/// open, so for them the list says when they were closed. The others start closed.
struct ExpandedShortcutSections: RawRepresentable, Equatable, Sendable {
    static let defaultsKey = "TilePilot.expandedShortcutSections"
    static let rightClickMenuID = "rightClickMenu"
    static let shortcutSettingsID = "shortcutSettings"
    static let toolsID = UnifiedControlGroup.tools.rawValue
    private static let closedToolsID = "closedTools"
    static let all = Self(rawValue: ([rightClickMenuID, shortcutSettingsID] + UnifiedControlGroup.allCases.filter { $0 != .tools }.map(\.rawValue)).joined(separator: ","))
    static let none = Self(rawValue: closedToolsID)

    var ids: Set<String>

    init(rawValue: String = "") {
        ids = Set(rawValue.split(separator: ",").map(String.init))
    }

    var rawValue: String { ids.sorted().joined(separator: ",") }

    subscript(id: String) -> Bool {
        get { id == Self.toolsID ? !ids.contains(Self.closedToolsID) : ids.contains(id) }
        set {
            switch (id == Self.toolsID, newValue) {
            case (true, true): ids.remove(Self.closedToolsID)
            case (true, false): ids.insert(Self.closedToolsID)
            case (false, true): ids.insert(id)
            case (false, false): ids.remove(id)
            }
        }
    }

    /// Opens a section from outside the page, as the right-click menu does.
    static func open(_ id: String, in defaults: UserDefaults = .standard) {
        var sections = Self(rawValue: defaults.string(forKey: defaultsKey) ?? "")
        sections[id] = true
        defaults.set(sections.rawValue, forKey: defaultsKey)
    }
}

struct UnifiedControlRow: Identifiable, Sendable {
    let id: String
    let group: UnifiedControlGroup
    let title: String
    let description: String
    let shortcutEntry: ShortcutEntry?
    let actionID: TilePilotActionID?
    let secondaryActionIDs: [TilePilotActionID]
    let disabledReason: String?
    let intentKey: String
    let featureID: FeatureControlID?
}

struct FeatureControlID: RawRepresentable, Hashable, Sendable, Identifiable, ExpressibleByStringLiteral {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(stringLiteral value: StringLiteralType) {
        self.rawValue = value
    }

    var id: String { rawValue }
}

enum FeatureCapabilityGate: String, Sendable {
    case none
    case windowControl
}

struct FeatureControlRow: Identifiable, Sendable {
    let id: String
    let featureID: FeatureControlID?
    let group: UnifiedControlGroup
    let title: String
    let description: String
    let shortcutEntry: ShortcutEntry?
    let actionID: TilePilotActionID?
    let preferredCommand: String?
    let assignedCombo: String?
    let disabledReason: String?
    /// The title inside its own category, where the heading already says Templates or Work Sets.
    var shortTitle: String? = nil
}

enum ShortcutsDisplayItem: Identifiable, Sendable {
    case featureRow(FeatureControlRow)
    case directionalFamily(group: DirectionalShortcutGroup, bindings: [DirectionalShortcutBinding])
    case desktopJumpFamily(entries: [ShortcutEntry])
    case desktopMoveFamily(entries: [ShortcutEntry])

    var id: String {
        switch self {
        case .featureRow(let row):
            if let featureID = row.featureID {
                return "feature.\(featureID.rawValue)"
            }
            if let stableKey = row.shortcutEntry?.stableKey {
                return "shortcut.\(stableKey)"
            }
            if let actionID = row.actionID {
                return "action.\(actionID.rawValue)"
            }
            return "row.\(row.id)"
        case .directionalFamily(let group, _):
            return "directional.\(group.rawValue)"
        case .desktopJumpFamily:
            return "family.desktop-jump"
        case .desktopMoveFamily:
            return "family.desktop-move"
        }
    }
}

enum PinnedShortcutContextItem: Identifiable, Sendable {
    case feature(FeatureControlRow)
    case directional(group: DirectionalShortcutGroup, bindings: [DirectionalShortcutBinding])
    case shortcut(ShortcutEntry)

    var id: String {
        switch self {
        case .feature(let row):
            if let featureID = row.featureID {
                return "feature.\(featureID.rawValue)"
            }
            if let stableKey = row.shortcutEntry?.stableKey {
                return "shortcut.\(stableKey)"
            }
            return "feature-row.\(row.id)"
        case .directional(let group, _):
            return "directional.\(group.rawValue)"
        case .shortcut(let entry):
            return "shortcut.\(entry.stableKey)"
        }
    }
}
