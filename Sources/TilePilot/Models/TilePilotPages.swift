/// The tabs across the top of the main window, in order. Their names are words people already know. A
/// feature with a name of its own is a page or a card inside one of them.
enum TilePilotTab: CaseIterable, Sendable {
    case tiling
    case layouts
    case workArea
    case focus
    case mouse
    case shortcuts
    case settings

    var title: String {
        switch self {
        case .tiling: return "Tiling"
        case .layouts: return "Layouts"
        case .workArea: return "Work Area"
        case .focus: return "Focus"
        case .mouse: return "Mouse"
        case .shortcuts: return "Shortcuts"
        case .settings: return "Settings"
        }
    }

    /// What the tab shows. With two pages, a switch at the top goes between them.
    var pages: [TilePilotPage] { TilePilotPage.allCases.filter { $0.tab == self } }

    /// The tab this many places to the right, or the last one that way.
    func moved(by offset: Int) -> TilePilotTab {
        let tabs = Self.allCases
        let index = (tabs.firstIndex(of: self) ?? 0) + offset
        return tabs[min(max(index, 0), tabs.count - 1)]
    }
}

/// One screen of the main window.
enum TilePilotPage: CaseIterable, Sendable {
    case tiling
    case templates
    case workSets
    case workArea
    case focus
    case mouse
    case actions
    case keyboardLayers
    case general
    case configFiles

    var tab: TilePilotTab {
        switch self {
        case .tiling: return .tiling
        case .templates, .workSets: return .layouts
        case .workArea: return .workArea
        case .focus: return .focus
        case .mouse: return .mouse
        case .actions, .keyboardLayers: return .shortcuts
        case .general, .configFiles: return .settings
        }
    }

    /// Its name in the switch. A tab with one page needs no other name.
    var title: String {
        switch self {
        case .templates: return "Templates"
        case .workSets: return "Work Sets"
        case .actions: return "All Actions"
        case .keyboardLayers: return "Keyboard Layers"
        case .general: return "General"
        case .configFiles: return "Config Files"
        case .tiling, .workArea, .focus, .mouse: return tab.title
        }
    }

    /// Where to find it, for text that sends someone there.
    var location: String {
        tab.pages.count == 1 ? tab.title : "\(tab.title) → \(title)"
    }
}
