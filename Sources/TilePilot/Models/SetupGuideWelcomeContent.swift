import Foundation

/// One page of the first-launch feature tour shown before the setup checklist.
/// The tour teaches what TilePilot does and which macOS permission each
/// feature needs, before any permission can be requested.
struct SetupGuideWelcomePage: Identifiable, Equatable, Sendable {
    enum PermissionRequirement: Equatable, Sendable {
        case none
        case required(name: String)
        case optional(name: String)
    }

    struct FeatureHighlight: Identifiable, Equatable, Sendable {
        let id: String
        let symbolName: String
        let title: String
        let detail: String
    }

    let id: String
    let symbolName: String
    let title: String
    let subtitle: String
    let highlights: [FeatureHighlight]
    let permission: PermissionRequirement
    let permissionExplanation: String?
}

enum SetupGuideWelcomeContent {
    /// The tabs first, by name, so they are familiar when the window opens. Then what each does, with the
    /// features most people haven't met before.
    static let pages: [SetupGuideWelcomePage] = [
        SetupGuideWelcomePage(
            id: "welcome",
            symbolName: "sparkles",
            title: "Welcome to TilePilot",
            subtitle: "Arrange your windows, focus on a few of them, and do more with your keys and mouse. Here is what each tab is for.",
            highlights: TilePilotTab.allCases.map(highlight),
            permission: .none,
            permissionExplanation: nil
        ),
        SetupGuideWelcomePage(
            id: "windows",
            symbolName: "macwindow.on.rectangle",
            title: "Arrange Your Windows",
            subtitle: "Let TilePilot do it, or decide where everything goes yourself.",
            highlights: [
                .init(id: "tiling", symbolName: "square.split.2x2", title: "Tiling", detail: "Windows on a desktop share the screen and make room when one opens or closes."),
                .init(id: "templates", symbolName: "rectangle.3.offgrid", title: "Templates", detail: "Save where windows go, then send windows back to those spots."),
                .init(id: "work-sets", symbolName: "square.stack.3d.up", title: "Work Sets", detail: "Save which windows belong together, then bring them all forward at once."),
                .init(id: "work-area", symbolName: "rectangle.inset.filled", title: "Work Area", detail: "Draw a rectangle on a big screen, and windows stay inside it."),
            ],
            permission: .required(name: "Accessibility access for TilePilot"),
            permissionExplanation: "A later step asks for Accessibility access, so TilePilot can move your windows. If you turn on tiling, its helper yabai asks for it too. TilePilot asks for nothing until you click a button for it."
        ),
        SetupGuideWelcomePage(
            id: "keys-and-mouse",
            symbolName: "keyboard",
            title: "Keys and Mouse",
            subtitle: "Reach a window or a desktop without hunting for it.",
            highlights: [
                .init(id: "shortcuts", symbolName: "command", title: "Shortcuts", detail: "Option and a number goes to that desktop. You can change every key."),
                .init(id: "keyboard-layers", symbolName: "keyboard", title: "Keyboard Layers", detail: "Hold a key such as Tab and press another to run an action, like Tab + C to open Chrome."),
                .init(id: "hold-to-move", symbolName: "hand.point.up.left", title: "Hold to Move & Resize", detail: "Hold fn, and the window under the pointer follows it. Hold Shift to resize that window."),
                .init(id: "desktop-scrub", symbolName: "arrow.left.and.right", title: "Desktop Scrub", detail: "Hold a few keys and move the mouse left or right to slide between desktops."),
            ],
            permission: .none,
            permissionExplanation: "All of these use the Accessibility access from the last screen."
        ),
        SetupGuideWelcomePage(
            id: "focus",
            symbolName: "rectangle.center.inset.filled",
            title: "Focus and Find",
            subtitle: "Cover what you don’t need, and get to what is buried.",
            highlights: [
                .init(id: "solo-window", symbolName: "rectangle.center.inset.filled", title: "Solo Window", detail: "Centers the window you’re using and covers the rest."),
                .init(id: "backdrop", symbolName: "square.3.layers.3d.middle.filled", title: "Backdrop", detail: "Leaves your front windows where they are and covers everything behind them."),
                .init(id: "outlines", symbolName: "rectangle", title: "Outlines & Badges", detail: "Show where a window ends, and whether it is tiled or floating."),
                .init(id: "megamap", symbolName: "map", title: "MegaMap", detail: "Shows every desktop at once. Click a window to go to it."),
            ],
            permission: .optional(name: "Screen Recording for MegaMap screenshots"),
            permissionExplanation: "Only needed if you want real screenshots in MegaMap. Without it, MegaMap shows wireframes. The setup checklist offers it as an optional step, and macOS asks only when you click Enable Screen Recording. Screenshots stay in memory and are never saved."
        ),
        SetupGuideWelcomePage(
            id: "finish",
            symbolName: "checkmark.seal",
            title: "A Few Quick Checks",
            subtitle: "Next is a short checklist that confirms this Mac is ready. The required part takes under a minute.",
            highlights: [
                .init(id: "login", symbolName: "power", title: "Start at login", detail: "Recommended, so your shortcuts work right after you sign in."),
                .init(id: "screen-recording", symbolName: "photo", title: "MegaMap screenshots", detail: "Optional Screen Recording, so MegaMap shows what your desktops look like."),
                .init(id: "mission-control", symbolName: "rectangle.on.rectangle", title: "Mission Control review", detail: "An optional look at two settings that make desktop switching more predictable."),
                .init(id: "return", symbolName: "questionmark.circle", title: "Come back anytime", detail: "Reopen Guided Setup from the menu bar or the Settings tab."),
            ],
            permission: .none,
            permissionExplanation: nil
        ),
    ]

    private static func highlight(_ tab: TilePilotTab) -> SetupGuideWelcomePage.FeatureHighlight {
        let (symbol, detail): (String, String) = switch tab {
        case .tiling: ("square.split.2x2", "Choose the desktops where windows line up side by side.")
        case .layouts: ("rectangle.3.offgrid", "Save where windows go or which ones belong together, and bring that back later.")
        case .workArea: ("rectangle.inset.filled", "Use only part of a big screen.")
        case .focus: ("rectangle.center.inset.filled", "Keep one window or a few in view and cover the rest.")
        case .mouse: ("cursorarrow.motionlines", "Move windows and switch desktops by holding a key and pointing.")
        case .shortcuts: ("keyboard", "Set keys for every action, and choose what the right-click menu shows.")
        case .settings: ("gearshape", "Permissions, updates, and config files.")
        }
        return .init(id: tab.title, symbolName: symbol, title: tab.title, detail: detail)
    }

    static func page(at index: Int) -> SetupGuideWelcomePage? {
        guard pages.indices.contains(index) else { return nil }
        return pages[index]
    }

    static func isLastPage(_ index: Int) -> Bool {
        index >= pages.count - 1
    }
}
