import CoreGraphics
import Foundation

/// The key window's sidebar, in order.
enum KeyboardLayerActionCategory: String, CaseIterable, Identifiable, Sendable {
    case windows, desktops, layouts, apps, macOS, open, keysAndText, automation, tilePilot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windows: return "Windows"
        case .desktops: return "Desktops"
        case .layouts: return "Layouts"
        case .apps: return "Apps"
        case .macOS: return "macOS"
        case .open: return "Open"
        case .keysAndText: return "Keys & Text"
        case .automation: return "Automation"
        case .tilePilot: return "TilePilot"
        }
    }

    var systemImage: String {
        switch self {
        case .windows: return "macwindow"
        case .desktops: return "rectangle.3.group"
        case .layouts: return "square.grid.3x3"
        case .apps: return "app.badge"
        case .macOS: return "desktopcomputer"
        case .open: return "link"
        case .keysAndText: return "keyboard"
        case .automation: return "gearshape.2"
        case .tilePilot: return "rectangle.split.3x3"
        }
    }

    /// The sections inside the category, in order.
    var sections: [String] {
        switch self {
        case .windows: return ["Tools", "Focus", "Snap", "Arrange", "Resize", "State", "Move To", "More"]
        case .desktops: return ["Go To"]
        case .layouts: return ["Tiling", "Templates", "Work Sets"]
        case .apps: return ["Front App", "Running", "All Apps"]
        case .macOS: return ["Overview", "Input", "Session", "Screenshots", "Media", "Sound", "Display"]
        case .open: return ["Open"]
        case .keysAndText: return ["Keys & Text"]
        case .automation: return ["Apple Shortcuts", "Commands", "Your Own Shortcuts"]
        case .tilePilot: return ["TilePilot", "Quick Settings"]
        }
    }
}

/// An action that needs input in the key window's settings area.
enum KeyboardLayerActionSetting: Hashable, Sendable {
    case url, file, folder, text, command, shortcut

    var title: String {
        switch self {
        case .url: return "Open URL…"
        case .file: return "Open File…"
        case .folder: return "Open Folder…"
        case .text: return "Type Text…"
        case .command: return "Shell Command…"
        case .shortcut: return "Send Shortcut…"
        }
    }

    var systemImage: String {
        switch self {
        case .url: return "link"
        case .file: return "doc"
        case .folder: return "folder"
        case .text: return "text.cursor"
        case .command: return "terminal"
        case .shortcut: return "command"
        }
    }

    /// The setting that edits this action, if it has one.
    init?(_ action: KeyboardLayerAction?) {
        switch action {
        case .typeText?: self = .text
        case .openURL?: self = .url
        case .openPath(let path)?:
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath, isDirectory: &isDirectory)
            self = exists && isDirectory.boolValue ? .folder : .file
        case .runCommand(_, nil)?: self = .command
        case .sendShortcut?: self = .shortcut
        default: return nil
        }
    }
}

/// What's typed in the key window's settings area. It becomes the key's action on Done, on
/// close, or when another action is chosen.
struct KeyboardLayerEditorDraft: Equatable, Sendable {
    var setting: KeyboardLayerActionSetting
    var text = ""

    /// The action to save. Empty text saves no action.
    var action: KeyboardLayerAction? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch setting {
        case .text: return .typeText(text)
        case .command: return .runCommand(command: text, title: nil)
        case .url: return .openURL(trimmed)
        case .file, .folder: return .openPath(trimmed)
        case .shortcut: return nil
        }
    }
}

extension KeyboardLayerEditorDraft {
    /// Starts from the key's action when the settings area edits it as text.
    init?(_ action: KeyboardLayerAction?) {
        switch action {
        case .typeText(let text)?: self.init(setting: .text, text: text)
        case .openURL(let address)?: self.init(setting: .url, text: address)
        case .openPath(let path)?: self.init(setting: KeyboardLayerActionSetting(action) ?? .file, text: path)
        case .runCommand(let command, nil)?: self.init(setting: .command, text: command)
        default: return nil
        }
    }
}

enum KeyboardLayerRequirement: Equatable, Sendable {
    case none
    /// Accessibility access for TilePilot.
    case windowControl
    /// A tiled desktop, since only tiles can be rearranged.
    case tiling
}

enum KeyboardLayerFrontAppCommand: Equatable, Sendable {
    case hide, hideOthers, quit
}

/// What a built-in action does.
enum KeyboardLayerBuiltInWork: Equatable, Sendable {
    /// A window or desktop command in yabai's words, whichever of the two carries it out.
    case windowCommand([String])
    /// Floats the window if it's tiled, then places it in this part of the Work Area (normalized,
    /// top-left origin). Nil keeps its size and centers it.
    case snap(CGRect?)
    case goToDesktop(Int)
    /// yabai's space selector (a number, next, or prev); the desktop follows the window.
    case moveToDesktop(String)
    /// Keystrokes, 200 ms apart.
    case keys([KeyboardLayerChord])
    /// A media, sound, or brightness key (NX_KEYTYPE_*).
    case systemKey(Int32)
    /// A Mission Control view, through the Mission Control app with this argument.
    case overview(missionControlArgument: String?)
    case openSystemApp(path: String)
    case process(path: String, arguments: [String])
    case frontApp(KeyboardLayerFrontAppCommand)
}

struct KeyboardLayerBuiltIn: Identifiable, Sendable {
    /// Saved with the binding; never reuse one for a different action.
    let id: String
    let category: KeyboardLayerActionCategory
    let section: String
    let title: String
    let systemImage: String
    var keywords: [String] = []
    var requirement: KeyboardLayerRequirement = .none
    let work: KeyboardLayerBuiltInWork

    var pickerIcon: KeyboardLayerPickerItem.Icon {
        if case .snap(let slot?) = work { return .placement(slot) }
        return .symbol(systemImage)
    }
}

/// One row of the key window's list.
struct KeyboardLayerPickerItem: Identifiable, Equatable {
    enum Icon: Equatable {
        case symbol(String)
        case placement(CGRect)
        case app(path: String)
    }

    enum Choice: Equatable {
        case action(KeyboardLayerAction)
        case setting(KeyboardLayerActionSetting)
        case chooseApp
    }

    let id: String
    let category: KeyboardLayerActionCategory
    let section: String
    let title: String
    let icon: Icon
    var note: String?
    var keywords: [String] = []
    let choice: Choice

    /// The section heading already names Focus or Snap. Corner diagrams show the quarter. Tools go
    /// by a name that fits on one line.
    var gridTitle: String {
        if title.hasPrefix("Focus ") { return String(title.dropFirst("Focus ".count)) }
        if title.hasPrefix("Snap ") {
            return String(title.dropFirst("Snap ".count)).replacingOccurrences(of: " Quarter", with: "")
        }
        return ["Open ", " & Resize", " On/Off"].reduce(title) { $0.replacingOccurrences(of: $1, with: "") }
    }

    /// Whether this row is the key's current action.
    func matches(_ action: KeyboardLayerAction?) -> Bool {
        guard let action else { return false }
        switch (choice, action) {
        case (.action(.feature(let id, _)), .feature(let current, _)),
             (.action(.builtIn(let id, _)), .builtIn(let current, _)):
            return id == current
        case (.action(.openApp(let app)), .openApp(let current)):
            return app.bundleID.map { $0 == current.bundleID } ?? (app.path == current.path)
        case (.action(.runAppleShortcut(let name)), .runAppleShortcut(let current)):
            return name == current
        case (.action(.runCommand(let command, _)), .runCommand(let current, let title)):
            return title != nil && command == current
        case (.setting(let setting), _):
            return KeyboardLayerActionSetting(action) == setting
        default:
            return false
        }
    }
}

/// Everything a layer key can do, grouped for the key window.
enum KeyboardLayerActionCatalog {
    struct Feature: Sendable {
        let id: String
        let title: String
        let group: UnifiedControlGroup
    }

    /// A line from skhdrc.
    struct OwnShortcut: Sendable {
        let title: String
        let combo: String
        let command: String
    }

    static let builtIns: [KeyboardLayerBuiltIn] = windowBuiltIns + desktopBuiltIns + layoutBuiltIns + appBuiltIns + macOSBuiltIns

    private static let builtInsByID = Dictionary(builtIns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    static func builtIn(id: String) -> KeyboardLayerBuiltIn? {
        builtInsByID[id]
    }

    /// Every row, in sidebar and section order. `unmetNote` explains a requirement that isn't
    /// met right now.
    static func items(
        features: [Feature],
        runningApps: [KeyboardLayerApp],
        installedApps: [KeyboardLayerApp],
        appleShortcuts: [String],
        ownShortcuts: [OwnShortcut],
        appExists: (String) -> Bool,
        unmetNote: (KeyboardLayerRequirement) -> String?
    ) -> [KeyboardLayerPickerItem] {
        let toolIDs = TilePilotTool.allCases.map(\.rawValue)
        let tools = toolIDs.compactMap { id in features.first { $0.id == id } }
        var items: [KeyboardLayerPickerItem] = (tools + features.filter { !toolIDs.contains($0.id) }).map { feature in
            let place = placement(featureID: feature.id, group: feature.group)
            return KeyboardLayerPickerItem(
                id: "feature.\(feature.id)", category: place.category, section: place.section, title: feature.title,
                icon: featureIcon(id: feature.id, fallback: feature.group.systemImage), keywords: [feature.group.title],
                choice: .action(.feature(id: feature.id, title: feature.title))
            )
        }
        for builtIn in builtIns {
            if case .openSystemApp(let path) = builtIn.work, !appExists(path) { continue }
            items.append(KeyboardLayerPickerItem(
                id: builtIn.id, category: builtIn.category, section: builtIn.section, title: builtIn.title,
                icon: builtIn.pickerIcon, note: unmetNote(builtIn.requirement), keywords: builtIn.keywords,
                choice: .action(.builtIn(id: builtIn.id, title: builtIn.title))
            ))
        }
        // A running app is listed once, under Running.
        let running = Set(runningApps.map { $0.bundleID ?? $0.path })
        let notRunning = installedApps.filter { !running.contains($0.bundleID ?? $0.path) }
        for (section, apps) in [("Running", runningApps), ("All Apps", notRunning)] {
            for app in apps {
                items.append(KeyboardLayerPickerItem(
                    id: "\(section).\(app.bundleID ?? app.path)", category: .apps, section: section, title: app.name,
                    icon: .app(path: app.path), keywords: ["open", "launch", "activate"], choice: .action(.openApp(app))
                ))
            }
        }
        items.append(KeyboardLayerPickerItem(
            id: "choose-app", category: .apps, section: "All Apps", title: "Choose Other App…",
            icon: .symbol("ellipsis.circle"), keywords: ["open"], choice: .chooseApp
        ))
        let settings: [(KeyboardLayerActionCategory, String, KeyboardLayerActionSetting, [String])] = [
            (.open, "Open", .url, ["website", "address", "link"]),
            (.open, "Open", .file, ["document"]),
            (.open, "Open", .folder, ["directory", "finder"]),
            (.keysAndText, "Keys & Text", .shortcut, ["keystroke", "key", "hotkey"]),
            (.keysAndText, "Keys & Text", .text, ["paste", "snippet", "type"]),
            (.automation, "Commands", .command, ["script", "zsh", "bash", "run"]),
        ]
        for (category, section, setting, keywords) in settings {
            items.append(KeyboardLayerPickerItem(
                id: "setting.\(setting.title)", category: category, section: section, title: setting.title,
                icon: .symbol(setting.systemImage), keywords: keywords, choice: .setting(setting)
            ))
        }
        for name in appleShortcuts {
            items.append(KeyboardLayerPickerItem(
                id: "apple-shortcut.\(name)", category: .automation, section: "Apple Shortcuts", title: "Run “\(name)”",
                icon: .symbol("bolt.circle"), keywords: ["shortcuts", name], choice: .action(.runAppleShortcut(name: name))
            ))
        }
        for shortcut in ownShortcuts {
            items.append(KeyboardLayerPickerItem(
                id: "own-shortcut.\(shortcut.combo)\n\(shortcut.command)", category: .automation, section: "Your Own Shortcuts",
                title: shortcut.title, icon: .symbol("keyboard"), note: shortcut.combo,
                keywords: ["skhdrc", shortcut.combo, shortcut.command],
                choice: .action(.runCommand(command: shortcut.command, title: shortcut.title))
            ))
        }

        // skhdrc can list the same line twice.
        var seen: Set<String> = []
        items = items.filter { seen.insert($0.id).inserted }
        let categoryRank = Dictionary(uniqueKeysWithValues: KeyboardLayerActionCategory.allCases.enumerated().map { ($1, $0) })
        return items.enumerated().sorted { lhs, rhs in
            let left = (categoryRank[lhs.element.category] ?? 0, lhs.element.category.sections.firstIndex(of: lhs.element.section) ?? .max, lhs.offset)
            let right = (categoryRank[rhs.element.category] ?? 0, rhs.element.category.sections.firstIndex(of: rhs.element.section) ?? .max, rhs.offset)
            return left < right
        }.map(\.element)
    }

    /// Prefer the action's name to matches in category names, aliases, or shortcut commands.
    /// Each bucket keeps catalog order, including ties between similarly named actions.
    static func search(_ items: [KeyboardLayerPickerItem], query: String) -> [KeyboardLayerPickerItem] {
        func normalized(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        let words = normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return items }
        let phrase = words.joined(separator: " ")
        var exact = [KeyboardLayerPickerItem]()
        var prefixes = [KeyboardLayerPickerItem]()
        var names = [KeyboardLayerPickerItem]()
        var related = [KeyboardLayerPickerItem]()
        for item in items {
            let title = normalized(item.title)
            if title == phrase {
                exact.append(item)
            } else if title.hasPrefix(phrase) {
                prefixes.append(item)
            } else if words.allSatisfy({ title.contains($0) }) {
                names.append(item)
            } else {
                let initials = title.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)
                let metadata = normalized(([item.section, item.category.title, item.note ?? ""] + item.keywords).joined(separator: " "))
                if (phrase.count >= 2 && String(initials) == phrase)
                    || words.allSatisfy({ title.contains($0) || metadata.contains($0) }) {
                    related.append(item)
                }
            }
        }
        return exact + prefixes + names + related
    }

    static func featureIcon(id: String, fallback: String) -> KeyboardLayerPickerItem.Icon {
        if let tool = TilePilotTool(rawValue: id) { return .symbol(tool.systemImage) }
        if let setting = QuickSetting(rawValue: id) { return .symbol(setting.systemImage) }
        switch id {
        case "action.focus-left": return .symbol("arrow.left")
        case "action.focus-right": return .symbol("arrow.right")
        case "action.focus-up": return .symbol("arrow.up")
        case "action.focus-down": return .symbol("arrow.down")
        case "screen.undo-arrangement": return .symbol("arrow.uturn.backward")
        case "screen.redo-arrangement": return .symbol("arrow.uturn.forward")
        case "action.backdrop-back": return .symbol("square.3.layers.3d.bottom.filled")
        case "action.backdrop-forward": return .symbol("square.3.layers.3d.top.filled")
        case "screen.fill-work-area": return .placement(CGRect(x: 0, y: 0, width: 1, height: 1))
        default: return .symbol(fallback)
        }
    }

    /// Where a TilePilot feature sits in the key window.
    static func placement(featureID: String, group: UnifiedControlGroup) -> (category: KeyboardLayerActionCategory, section: String) {
        switch featureID {
        case "action.focus-left", "action.focus-right", "action.focus-up", "action.focus-down":
            return (.windows, "Focus")
        case "screen.fill-work-area":
            return (.windows, "Snap")
        case "action.toggle-float":
            return (.windows, "State")
        case "app.keep-on-top-when-floating", "app.never-auto-tile":
            return (.apps, "Front App")
        case "action.backdrop-back", "action.backdrop-forward":
            return (.windows, "Tools")
        default:
            break
        }
        switch group {
        case .tools: return (.windows, "Tools")
        case .tilingLayout: return (.layouts, "Tiling")
        case .templates: return (.layouts, "Templates")
        case .workSets: return (.layouts, "Work Sets")
        case .focusedWindow, .keyboardTiling: return (.windows, "More")
        case .quickSettings: return (.tilePilot, "Quick Settings")
        case .desktops, .tilePilot, .custom: return (.tilePilot, "TilePilot")
        }
    }

    /// Adds https:// to an address typed without a scheme, such as example.com.
    static func normalizedURL(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") { return trimmed }
        return "https://" + trimmed
    }

    /// The first line of a text or command, shortened for a title. An ellipsis means more follows.
    static func preview(_ text: String, limit: Int = 30) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return "" }
        if first.count > limit { return String(first.prefix(limit - 1)) + "…" }
        return lines.count > 1 ? first + "…" : first
    }

    /// The sidebar category that holds a key's action, so the key window opens on it.
    static func category(for action: KeyboardLayerAction?, in items: [KeyboardLayerPickerItem]) -> KeyboardLayerActionCategory {
        switch action {
        case .none: return .windows
        case .feature?: return items.first { $0.matches(action) }?.category ?? .tilePilot
        case .builtIn(let id, _)?: return builtIn(id: id)?.category ?? .windows
        case .openApp?: return .apps
        case .sendShortcut?, .typeText?: return .keysAndText
        case .openURL?, .openPath?: return .open
        case .runAppleShortcut?, .runCommand?: return .automation
        }
    }

    // MARK: - Built-ins

    private static let directions: [(name: String, yabai: String)] = [
        ("Left", "west"), ("Right", "east"), ("Up", "north"), ("Down", "south"),
    ]

    private static func keys(_ keyCode: UInt16, _ modifiers: KeyboardLayerModifiers) -> KeyboardLayerChord {
        KeyboardLayerChord(keyCode: keyCode, modifiers: modifiers)
    }

    private static func window(
        _ id: String, _ section: String, _ title: String, _ symbol: String,
        _ keywords: [String], _ work: KeyboardLayerBuiltInWork, requirement: KeyboardLayerRequirement = .windowControl
    ) -> KeyboardLayerBuiltIn {
        KeyboardLayerBuiltIn(
            id: "window.\(id)", category: .windows, section: section, title: title, systemImage: symbol,
            keywords: keywords, requirement: requirement, work: work
        )
    }

    private static let windowBuiltIns: [KeyboardLayerBuiltIn] = {
        let third = 1.0 / 3
        let slots: [(id: String, title: String, symbol: String, slot: CGRect?)] = [
            ("left-half", "Snap Left Half", "rectangle.lefthalf.filled", CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            ("right-half", "Snap Right Half", "rectangle.righthalf.filled", CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
            ("top-half", "Snap Top Half", "rectangle.tophalf.filled", CGRect(x: 0, y: 0, width: 1, height: 0.5)),
            ("bottom-half", "Snap Bottom Half", "rectangle.bottomhalf.filled", CGRect(x: 0, y: 0.5, width: 1, height: 0.5)),
            ("left-third", "Snap Left Third", "rectangle.split.3x1", CGRect(x: 0, y: 0, width: third, height: 1)),
            ("center-third", "Snap Center Third", "rectangle.split.3x1", CGRect(x: third, y: 0, width: third, height: 1)),
            ("right-third", "Snap Right Third", "rectangle.split.3x1", CGRect(x: 2 * third, y: 0, width: third, height: 1)),
            ("left-two-thirds", "Snap Left Two Thirds", "rectangle.split.3x1", CGRect(x: 0, y: 0, width: 2 * third, height: 1)),
            ("right-two-thirds", "Snap Right Two Thirds", "rectangle.split.3x1", CGRect(x: third, y: 0, width: 2 * third, height: 1)),
            ("top-left", "Snap Top Left Quarter", "rectangle.split.2x2", CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
            ("top-right", "Snap Top Right Quarter", "rectangle.split.2x2", CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
            ("bottom-left", "Snap Bottom Left Quarter", "rectangle.split.2x2", CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
            ("bottom-right", "Snap Bottom Right Quarter", "rectangle.split.2x2", CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
            ("center", "Center Window", "rectangle.inset.filled", nil),
        ]
        var items = slots.map { window("snap.\($0.id)", "Snap", $0.title, $0.symbol, ["snap", "move", "place"], .snap($0.slot)) }
        for direction in directions {
            items.append(window("swap.\(direction.name.lowercased())", "Arrange", "Swap \(direction.name)", "arrow.left.arrow.right",
                                ["swap", "tiled"], .windowCommand(["window", "--swap", direction.yabai]), requirement: .tiling))
        }
        for direction in directions {
            items.append(window("warp.\(direction.name.lowercased())", "Arrange", "Warp \(direction.name)", "arrow.turn.up.right",
                                ["warp", "move", "tiled"], .windowCommand(["window", "--warp", direction.yabai]), requirement: .tiling))
        }
        // 80 pt per press, matching the resize step in the default skhdrc.
        let edges: [(name: String, grow: String, shrink: String)] = [
            ("Left", "left:-80:0", "left:80:0"), ("Right", "right:80:0", "right:-80:0"),
            ("Up", "top:0:-80", "top:0:80"), ("Down", "bottom:0:80", "bottom:0:-80"),
        ]
        for edge in edges {
            items.append(window("grow.\(edge.name.lowercased())", "Resize", "Grow \(edge.name)", "arrow.up.left.and.arrow.down.right",
                                ["resize", "bigger", "larger"], .windowCommand(["window", "--resize", edge.grow])))
        }
        for edge in edges {
            items.append(window("shrink.\(edge.name.lowercased())", "Resize", "Shrink \(edge.name)", "arrow.down.right.and.arrow.up.left",
                                ["resize", "smaller"], .windowCommand(["window", "--resize", edge.shrink])))
        }
        items += [
            window("zoom", "State", "Toggle Zoom", "plus.magnifyingglass", ["zoom", "fullscreen", "maximize"],
                   .windowCommand(["window", "--toggle", "zoom-fullscreen"])),
            window("minimize", "State", "Minimize", "minus.square", ["minimize", "dock"], .windowCommand(["window", "--minimize"])),
            window("close", "State", "Close Window", "xmark.square", ["close"], .windowCommand(["window", "--close"])),
            window("display.next", "Move To", "Move to Next Display", "display.2", ["monitor", "screen"],
                   .windowCommand(["window", "--display", "next"])),
            window("display.previous", "Move To", "Move to Previous Display", "display.2", ["monitor", "screen"],
                   .windowCommand(["window", "--display", "prev"])),
        ]
        for index in 1...9 {
            items.append(window("desktop.\(index)", "Move To", "Move to Desktop \(index)", "\(index).square",
                                ["space", "send"], .moveToDesktop(String(index))))
        }
        items += [
            window("desktop.next", "Move To", "Move to Next Desktop", "arrow.right.square", ["space", "send"],
                   .moveToDesktop("next")),
            window("desktop.previous", "Move To", "Move to Previous Desktop", "arrow.left.square", ["space", "send"],
                   .moveToDesktop("prev")),
        ]
        return items
    }()

    private static let desktopBuiltIns: [KeyboardLayerBuiltIn] = (1...9).map { index in
        KeyboardLayerBuiltIn(
            id: "desktop.go.\(index)", category: .desktops, section: "Go To", title: "Go to Desktop \(index)",
            systemImage: "\(index).square", keywords: ["space", "switch"], requirement: .windowControl, work: .goToDesktop(index)
        )
    } + [
        KeyboardLayerBuiltIn(id: "desktop.next", category: .desktops, section: "Go To", title: "Next Desktop",
                             systemImage: "arrow.right.square", keywords: ["space", "switch"], work: .keys([keys(124, .control)])),
        KeyboardLayerBuiltIn(id: "desktop.previous", category: .desktops, section: "Go To", title: "Previous Desktop",
                             systemImage: "arrow.left.square", keywords: ["space", "switch"], work: .keys([keys(123, .control)])),
    ]

    private static let layoutBuiltIns: [KeyboardLayerBuiltIn] = [
        KeyboardLayerBuiltIn(id: "layout.mirror.horizontal", category: .layouts, section: "Tiling", title: "Mirror Horizontally",
                             systemImage: "arrow.left.and.right", keywords: ["flip", "tiled"], requirement: .tiling,
                             work: .windowCommand(["space", "--mirror", "y-axis"])),
        KeyboardLayerBuiltIn(id: "layout.mirror.vertical", category: .layouts, section: "Tiling", title: "Mirror Vertically",
                             systemImage: "arrow.up.and.down", keywords: ["flip", "tiled"], requirement: .tiling,
                             work: .windowCommand(["space", "--mirror", "x-axis"])),
    ]

    private static let appBuiltIns: [KeyboardLayerBuiltIn] = [
        KeyboardLayerBuiltIn(id: "app.front.hide", category: .apps, section: "Front App", title: "Hide Front App",
                             systemImage: "eye.slash", keywords: ["hide"], work: .frontApp(.hide)),
        KeyboardLayerBuiltIn(id: "app.front.hide-others", category: .apps, section: "Front App", title: "Hide Other Apps",
                             systemImage: "eye.slash.circle", keywords: ["hide", "others"], work: .frontApp(.hideOthers)),
        KeyboardLayerBuiltIn(id: "app.front.quit", category: .apps, section: "Front App", title: "Quit Front App",
                             systemImage: "xmark.circle", keywords: ["quit", "close", "exit"], work: .frontApp(.quit)),
    ]

    private static func macOS(
        _ id: String, _ section: String, _ title: String, _ symbol: String, _ keywords: [String], _ work: KeyboardLayerBuiltInWork
    ) -> KeyboardLayerBuiltIn {
        KeyboardLayerBuiltIn(id: "macos.\(id)", category: .macOS, section: section, title: title, systemImage: symbol,
                             keywords: keywords, work: work)
    }

    private static let macOSBuiltIns: [KeyboardLayerBuiltIn] = [
        macOS("mission-control", "Overview", "Mission Control", "square.grid.3x2", ["expose", "spaces", "overview"],
              .overview(missionControlArgument: nil)),
        macOS("app-expose", "Overview", "App Exposé", "rectangle.stack", ["expose", "windows", "app windows"],
              .overview(missionControlArgument: "2")),
        macOS("show-desktop", "Overview", "Show Desktop", "menubar.dock.rectangle", ["desktop", "hide windows"],
              .overview(missionControlArgument: "1")),
        macOS("apps", "Overview", "Apps", "square.grid.3x3.fill", ["launchpad", "launcher"],
              .openSystemApp(path: "/System/Applications/Apps.app")),
        macOS("launchpad", "Overview", "Launchpad", "square.grid.3x3.fill", ["apps", "launcher"],
              .openSystemApp(path: "/System/Applications/Launchpad.app")),
        macOS("spotlight", "Input", "Spotlight", "magnifyingglass", ["search", "find"], .keys([keys(49, .command)])),
        macOS("emoji", "Input", "Emoji & Symbols", "face.smiling", ["emoji", "characters", "symbols"],
              .keys([keys(49, [.control, .command])])),
        macOS("lock", "Session", "Lock Screen", "lock", ["lock", "away"], .keys([keys(12, [.control, .command])])),
        macOS("sleep-display", "Session", "Sleep Display", "moon", ["sleep", "screen off"],
              .process(path: "/usr/bin/pmset", arguments: ["displaysleepnow"])),
        macOS("force-quit", "Session", "Force Quit Apps", "exclamationmark.octagon", ["force quit", "kill"],
              .keys([keys(53, [.option, .command])])),
        macOS("screenshot.screen", "Screenshots", "Screenshot of Whole Screen", "camera", ["screenshot", "capture"],
              .keys([keys(20, [.shift, .command])])),
        macOS("screenshot.selection", "Screenshots", "Screenshot of Selection", "crop", ["screenshot", "capture", "area"],
              .keys([keys(21, [.shift, .command])])),
        macOS("screenshot.window", "Screenshots", "Screenshot of Window", "macwindow", ["screenshot", "capture"],
              .keys([keys(21, [.shift, .command]), keys(49, [])])),
        macOS("screenshot.toolbar", "Screenshots", "Screenshot Toolbar", "camera.on.rectangle", ["screenshot", "record", "capture"],
              .keys([keys(23, [.shift, .command])])),
        macOS("media.play-pause", "Media", "Play or Pause", "playpause", ["music", "media"], .systemKey(16)),
        macOS("media.next", "Media", "Next Track", "forward", ["music", "media", "skip"], .systemKey(17)),
        macOS("media.previous", "Media", "Previous Track", "backward", ["music", "media"], .systemKey(18)),
        macOS("volume.up", "Sound", "Volume Up", "speaker.wave.3", ["sound", "louder"], .systemKey(0)),
        macOS("volume.down", "Sound", "Volume Down", "speaker.wave.1", ["sound", "quieter"], .systemKey(1)),
        macOS("volume.mute", "Sound", "Mute", "speaker.slash", ["sound", "silence"], .systemKey(7)),
        macOS("brightness.up", "Display", "Brightness Up", "sun.max", ["screen", "brighter"], .systemKey(2)),
        macOS("brightness.down", "Display", "Brightness Down", "sun.min", ["screen", "dimmer"], .systemKey(3)),
    ]
}

/// Finds installed apps for the key window.
enum KeyboardLayerAppScanner {
    static var standardRoots: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    /// Apps in each root or up to two folders inside it, never inside other apps, one per bundle
    /// ID, sorted by name.
    static func installedApps(in roots: [URL]) -> [KeyboardLayerApp] {
        var seen: Set<String> = []
        var apps: [KeyboardLayerApp] = []
        func visit(_ folder: URL, depth: Int) {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                if child.pathExtension == "app" {
                    let app = KeyboardLayerApp(url: child)
                    if seen.insert(app.bundleID ?? child.path).inserted { apps.append(app) }
                } else if depth < 3, (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    visit(child, depth: depth + 1)
                }
            }
        }
        for root in roots { visit(root, depth: 1) }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
