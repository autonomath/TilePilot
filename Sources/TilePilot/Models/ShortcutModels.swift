import Foundation

struct ShortcutEntry: Identifiable, Codable, Sendable {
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

enum DirectionalShortcutGroup: String, CaseIterable, Codable, Sendable {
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

enum DirectionalShortcutDirection: String, CaseIterable, Codable, Sendable {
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
enum UnifiedControlGroup: String, CaseIterable, Codable, Sendable {
    case soloWindow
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
        case .soloWindow: return "Solo Window"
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
        case .soloWindow: return "Center one window, cover the rest"
        case .tilingLayout: return "Grids, tiles, and floating"
        case .focusedWindow: return "Float, fill, or keep on top"
        case .templates: return "Your saved floating layouts"
        case .workSets: return "Windows grouped by task"
        case .desktops: return "Switch desktops, MegaMap, Work Area"
        case .keyboardTiling: return "i3-style keys to focus, move, and resize"
        case .tilePilot: return "Open, set up, change a shortcut"
        case .custom: return "Other lines in your skhdrc"
        }
    }

    var systemImage: String {
        switch self {
        case .soloWindow: return "rectangle.center.inset.filled"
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

struct ShortcutsCatalogSection: Identifiable, Sendable {
    let group: UnifiedControlGroup
    let items: [ShortcutsDisplayItem]

    var id: String { group.rawValue }
}

/// Which sections of Actions & Shortcuts are open, saved as a comma-separated list. All start closed.
struct ExpandedShortcutSections: RawRepresentable, Equatable, Sendable {
    static let defaultsKey = "TilePilot.expandedShortcutSections"
    static let rightClickMenuID = "rightClickMenu"
    static let shortcutSettingsID = "shortcutSettings"
    /// Solo Window is always in view, so it has nothing to open.
    static let all = Self(rawValue: ([rightClickMenuID, shortcutSettingsID] + UnifiedControlGroup.allCases.filter { $0 != .soloWindow }.map(\.rawValue)).joined(separator: ","))

    var ids: Set<String>

    init(rawValue: String = "") {
        ids = Set(rawValue.split(separator: ",").map(String.init))
    }

    var rawValue: String { ids.sorted().joined(separator: ",") }

    subscript(id: String) -> Bool {
        get { ids.contains(id) }
        set {
            if newValue { ids.insert(id) } else { ids.remove(id) }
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

struct FeatureControlID: RawRepresentable, Hashable, Codable, Sendable, Identifiable, ExpressibleByStringLiteral {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(stringLiteral value: StringLiteralType) {
        self.rawValue = value
    }

    var id: String { rawValue }
}

enum FeatureCapabilityGate: String, Codable, Sendable {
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
