import SwiftUI

/// What one part of TilePilot does and why, shown from the ⓘ button beside the section it
/// explains. Settings copy stays short and outcome-based; the teaching lives here, one click away
/// from the control it describes.
enum ContextHelpTopic: String, CaseIterable, Identifiable {
    case desktopAutoTiling
    case appRules
    case holdToMove
    case soloWindow
    case backdrop
    case megamap
    case focusAndCursor
    case desktopScrub
    case workArea
    case workAreaMenuBar
    case workAreaContainment
    case rightClickMenu
    case shortcutSettings
    case keyboardLayers
    case layoutOutcomes
    case templates
    case workSets
    case windowPicker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .desktopAutoTiling: return "Desktop Auto-Tiling"
        case .appRules: return "App Rules"
        case .holdToMove: return "Hold to Move & Resize"
        case .soloWindow: return "Solo Window"
        case .backdrop: return "Backdrop"
        case .megamap: return "MegaMap"
        case .focusAndCursor: return "Focus and Cursor"
        case .desktopScrub: return "Desktop Scrub"
        case .workArea: return "Work Area"
        case .workAreaMenuBar: return "Work Area Menu Bar"
        case .workAreaContainment: return "Keeping Windows Inside"
        case .rightClickMenu: return "Right-Click Menu"
        case .shortcutSettings: return "Shortcut Settings"
        case .keyboardLayers: return "Keyboard Layers"
        case .layoutOutcomes: return "Floating or Tiled Results"
        case .templates: return "Templates"
        case .workSets: return "Work Sets"
        case .windowPicker: return "Window Picker"
        }
    }

    var summary: String {
        switch self {
        case .megamap:
            return "Every desktop on every display in one large view, so you can see what is where and go there."
        case .soloWindow:
            return "This focus mode centers the window you were using before you opened the menu. Press Esc, click the backdrop, or run Solo Window again to return. To focus on several windows in place, use Backdrop."
        case .backdrop:
            return "This focus mode keeps your windows in place. To work with three windows, click each one in turn. Right-click TilePilot in the menu bar, choose Backdrop, then click + twice."
        case .desktopAutoTiling:
            return "Each desktop either tiles its windows or leaves them floating. The desktop decides first: with tiling Off, every window there floats. With tiling On, app rules pick the apps that stay out."
        case .appRules:
            return "Apps without a rule follow the default for new windows. A rule changes that for one app, on every desktop where tiling is On."
        case .holdToMove:
            return "Hold the Move keys and move the pointer: the window under it follows, so you don't have to click or aim for the title bar. Hold the Resize keys instead to pull a corner of the window. Let go of the keys to stop."
        case .focusAndCursor:
            return "Hover focus moves focus to the window under the pointer. Cursor follows focus works the other way: when focus changes from the keyboard, the pointer jumps to the new window."
        case .desktopScrub:
            return "Hold the trigger keys and move the mouse left or right to slide through your desktops. Let go, and macOS settles on the desktop you stopped at."
        case .workArea:
            return "A smaller rectangle on one display. TilePilot keeps windows inside it, so a very large screen works like a normal one. The display resolution doesn't change."
        case .workAreaMenuBar:
            return "A copy of the menu bar at the top of the Work Area, so menus and icons sit right above your windows. With it off, the Work Area works the same with the real menu bar."
        case .workAreaContainment:
            return "Some windows have a minimum size or refuse to move. TilePilot tries twice, lists the window under Exceptions, and tries again every 30 seconds."
        case .rightClickMenu:
            return "Your pins, as they appear when you right-click TilePilot in the menu bar or a window badge. Drag one to move it, click it to see its shortcut, or take it out with the ×. Add puts in another, and so does the pin beside any action."
        case .shortcutSettings:
            return "Settings for all your shortcuts at once. Each shortcut has options of its own too: point at its row and click ⋯, or right-click its keys."
        case .keyboardLayers:
            return "Hold a trigger, such as Tab or the right mouse button, and press another key to run its action. Each trigger has its own keys, so Tab + C and Caps Lock + C can do different things. On its own, the trigger still works as usual. Layer keys are separate from the shortcuts in Actions & Shortcuts."
        case .layoutOutcomes:
            return "Each layout action's name says how it ends. Some arrange windows and leave them floating; others end with the desktop tiled."
        case .templates:
            return "A template saves where windows go: floating slots drawn for one display shape. Applying it fills the slots with windows from the current desktop and leaves them floating."
        case .workSets:
            return "A Work Set is a group of windows on one desktop that belong to the same task. Activating it brings those windows forward and lays them out once; TilePilot doesn't keep rearranging them afterward."
        case .windowPicker:
            return "Arrange a few recent windows instead of the whole desktop. The preview is the exact result."
        }
    }

    var points: [ContextHelpPoint] {
        switch self {
        case .megamap:
            return [
                .init("Click a desktop to go there, or a window's icon to go straight to that window", systemImage: "cursorarrow.click"),
                .init("Right-click an icon to float, tile, or focus its window", systemImage: "contextualmenu.and.cursorarrow"),
                .init("Refresh visits each desktop once to take new screenshots", systemImage: "arrow.clockwise"),
                .init("Without Screen Recording, you see each window's outline and icon instead", systemImage: "photo"),
                .init("Screenshots stay in memory and are gone when TilePilot quits", systemImage: "lock"),
            ]
        case .soloWindow:
            return [
                .init("Solo centers the window in its Work Area without resizing. If it can’t reserve a tile, the window stays in place.", systemImage: "rectangle.center.inset.filled"),
                .init("A window you resize stays floating if its original tile no longer fits.", systemImage: "arrow.up.left.and.arrow.down.right"),
                .init("Hold Option alone to see the windows behind it. Release to cover them again.", systemImage: "eye"),
                .init("With Follow Focus on, switching windows puts the previous one back and brings the next one into Solo.", systemImage: "arrow.left.arrow.right"),
            ]
        case .backdrop:
            return [
                .init("In the corner, + shows one more window, − covers one, and × removes the backdrop. If you see a small stack, point at it to show the buttons.", systemImage: "plus.forwardslash.minus"),
                .init("Search for Backdrop in Actions & Shortcuts to set keys for all three controls", systemImage: "keyboard"),
                .init("A window you open or switch to comes in front by itself", systemImage: "macwindow.on.rectangle"),
                .init("Clicking the backdrop does nothing, so you can't hide it by accident", systemImage: "cursorarrow.click"),
                .init("The Focus keys and Keep on Top leave covered windows alone", systemImage: "square.stack.3d.up"),
                .init("It stays on its desktop. Tiling, a grid, a template, or a Work Set there hides it", systemImage: "rectangle.3.group"),
                .init("Moving it back also works on the backdrop of the Window Picker or a Work Set", systemImage: "checklist"),
            ]
        case .desktopAutoTiling:
            return [
                .init("The mini-map on Overview has the same switch on every desktop", systemImage: "rectangle.3.group"),
                .init("Drag a tiled window by its title bar onto another to swap or stack them", systemImage: "arrow.left.arrow.right"),
                .init("A helper called yabai does the tiling. It runs only while a desktop is tiled, and everything else works without it", systemImage: "gearshape.2"),
            ]
        case .appRules:
            return [
                .init("Never Auto-Tile keeps an app floating, even on a tiled desktop", systemImage: "rectangle.on.rectangle"),
                .init("Always Tile tiles an app even when new windows float by default", systemImage: "rectangle.split.3x1"),
                .init("Keep on Top raises the app's floating windows above the others", systemImage: "square.stack.3d.up"),
                .init("Switching a window to floating brings it to the front", systemImage: "arrow.up.forward.square"),
                .init("Older rules in yabairc, outside TilePilot's section, can also float or tile apps", systemImage: "doc.text"),
            ]
        case .holdToMove:
            return [
                .init("The window under the pointer when it starts moving is the one that follows, even when the pointer passes over others", systemImage: "hand.point.up.left"),
                .init("Resize pulls the bottom-right corner. Start in the window's left or top third to pull that side's corner instead", systemImage: "arrow.up.left.and.arrow.down.right"),
                .init("Nothing moves until the pointer travels past the pixel threshold, so a nudge while pressing the keys does nothing", systemImage: "ruler"),
                .init("A tiled window floats as soon as it moves, and a Work Area pulls it back inside once you let go", systemImage: "macwindow"),
                .init("The keys must match exactly, so a shortcut that adds a key to them still works; a click ends the move", systemImage: "keyboard"),
                .init("Use other keys if your keyboard has no fn key, or if 🌐 opens emoji or dictation when you let go", systemImage: "globe"),
            ]
        case .focusAndCursor:
            return [
                .init("Auto Focus focuses without raising; Auto Raise also brings the window to the front", systemImage: "cursorarrow.rays"),
                .init("Hover focus can get in the way when you reach for the menu bar", systemImage: "menubar.rectangle"),
                .init("Both come from yabai, the tiling helper, so it keeps running while either is on", systemImage: "gearshape.2"),
            ]
        case .desktopScrub:
            return [
                .init("Pick at least two modifier keys; an extra letter key makes accidental scrubs rare", systemImage: "keyboard"),
                .init("Sensitivity sets how far each mouse movement travels", systemImage: "speedometer"),
            ]
        case .workArea:
            return [
                .init("Tiled windows always stay inside it", systemImage: "rectangle.split.3x1"),
                .init("Floating windows dragged outside move back in when you let go", systemImage: "arrow.down.right.and.arrow.up.left"),
                .init("Double-clicking a title bar fills the Work Area", systemImage: "macwindow"),
                .init("Floating Grid, Templates, Work Sets, and Fill Work Area place windows inside it", systemImage: "rectangle.3.offgrid"),
                .init("Screen Edge Padding still applies inside it", systemImage: "square.dashed"),
                .init("Hide desktop covers the wallpaper, icons, and widgets on this display while its Work Area is on", systemImage: "rectangle.fill"),
                .init("The real menu bar, Dock, notifications, and the pointer still use the whole display", systemImage: "display"),
            ]
        case .workAreaMenuBar:
            return [
                .init("Menus open right under it, and the app you're using stays in front", systemImage: "menubar.rectangle"),
                .init("Clicking an icon clicks the real one; panels such as Wi-Fi open at the real menu bar", systemImage: "cursorarrow.click"),
                .init("Icons from other displays appear once each, in a row that stays put", systemImage: "rectangle.split.2x1"),
                .init("Matching the real icons copies their pixels with Screen Recording, in memory only; without it, TilePilot draws symbols and app icons", systemImage: "photo"),
            ]
        case .workAreaContainment:
            return [
                .init("Allow Outside frees one window until TilePilot restarts", systemImage: "rectangle.portrait.and.arrow.right"),
                .init("Apps Allowed Outside frees every window from an app", systemImage: "app.badge.checkmark"),
                .init("Undo Last Fit puts the windows TilePilot just moved back where they were", systemImage: "arrow.uturn.backward"),
                .init("Dialogs, sheets, and tool palettes are never moved", systemImage: "macwindow.on.rectangle"),
            ]
        case .rightClickMenu:
            return [
                .init("A checked box means a setting is on. An app name shows which app the setting affects.", systemImage: "checkmark.square"),
                .init("Tiling applies only to the desktop it names. From a badge, that is the one with the badge's window.", systemImage: "square.split.2x2"),
                .init("Undo & Redo appears below your pins when a window arrangement can be undone or redone.", systemImage: "arrow.uturn.backward"),
                .init("You can always edit pins, open TilePilot, check for updates, or quit, even with no pins.", systemImage: "menubar.rectangle"),
            ]
        case .shortcutSettings:
            return [
                .init("Off in These Apps leaves your shortcuts to the app. In AnyDesk or RustDesk they then reach the other computer. Keyboard Layers stay on", systemImage: "display.2"),
                .init("With ⌘Q twice, hold the second press in an app that wants ⌘Q held, such as Chrome", systemImage: "power"),
                .init("A shortcut's options let you press it twice, follow it with a second key, or limit it to some apps", systemImage: "ellipsis.circle"),
                .init("If one press already does something, that waits 0.3 seconds to see whether another follows", systemImage: "timer"),
                .init("While recording, click the wheel or a side button to use it. A mouse app such as Logi Options+ may keep those clicks for itself", systemImage: "computermouse"),
            ]
        case .keyboardLayers:
            return [
                .init("A key you've listed acts as soon as you press it while holding the trigger, however fast", systemImage: "keyboard"),
                .init("Held for a second or more and released alone, the trigger does nothing", systemImage: "timer"),
                .init("With Right Click as the trigger, a key acts on the window under the pointer. A click alone still opens the menu, and dragging with the right button works as usual", systemImage: "computermouse"),
                .init("The first time you press a key with the right button held, a window opens to set up that key. Close it without an action and nothing is saved. Choose Click as Usual, and the right button works as usual with that key from then on, as games need", systemImage: "slider.horizontal.3"),
                .init("To change a key from any app, run Change a Shortcut… (in Actions & Shortcuts), then hold the trigger and press the key. It opens that key's settings without running it", systemImage: "pencil"),
                .init("Type Text pastes the text, then puts your clipboard back a second later", systemImage: "text.cursor"),
                .init("With ⇧, ⌃, ⌥, ⌘, or another app's Hyper Key held, the trigger keeps its usual job: Shift+Tab and ⌘Tab work as always", systemImage: "command"),
                .init("Keys you haven't listed type as usual. Turn on Hyper and they send ⌃⌥⇧⌘ + key instead, so the trigger works as a Hyper Key, even with no keys listed", systemImage: "rectangle.3.group"),
                .init("Caps Lock works only while no other app remaps it, such as Raycast's Hyper Key or Karabiner-Elements. A tap still toggles Caps Lock", systemImage: "capslock"),
                .init("Secure Input, used by password fields and Terminal's Secure Keyboard Entry, hides keys from TilePilot; keys type normally until it ends", systemImage: "lock"),
                .init("Layers need Accessibility access, and pause while you record a shortcut", systemImage: "hand.raised"),
            ]
        case .layoutOutcomes:
            return [
                .init("Float and Floating Grid actions leave windows floating where they land", systemImage: "rectangle.3.group"),
                .init("Tile and Retile actions turn tiling on for the desktop", systemImage: "rectangle.split.3x1"),
                .init("Never Auto-Tile apps stay floating either way", systemImage: "rectangle.on.rectangle"),
            ]
        case .templates:
            return [
                .init("Slots with app rules fill first; Any App slots take the focused window, then the rest in desktop order", systemImage: "list.number"),
                .init("Slots can overlap; the layer order decides which window ends up in front", systemImage: "square.3.stack.3d"),
                .init("On a display of another shape, the layout shrinks and leaves empty bands; Stretch to Fit reshapes it to fill that display", systemImage: "arrow.down.right.and.arrow.up.left"),
                .init("Work Sets save which windows belong together; a Work Set can use a template as its layout", systemImage: "square.stack.3d.up"),
            ]
        case .workSets:
            return [
                .init("Import Visible Windows starts one pile from the desktop, front to back", systemImage: "square.and.arrow.down"),
                .init("Drag windows between lanes to split the pile into sets; Also Add puts a window in more than one", systemImage: "arrow.left.and.right.square"),
                .init("Floating brings the set forward as it is; Tile tiles it; Template places it into a template's slots", systemImage: "slider.horizontal.3"),
                .init("A backdrop can cover everything behind the set", systemImage: "rectangle.inset.filled"),
                .init("Cycle Work Sets switches between the sets on the current desktop", systemImage: "arrow.triangle.2.circlepath"),
            ]
        case .windowPicker:
            return [
                .init("The list is front-to-back order on this desktop; click rows to include or skip them", systemImage: "checkmark.circle"),
                .init("Keyboard: ↑ ↓ pick a row, Space includes or skips it, Return applies, Esc cancels", systemImage: "keyboard"),
                .init("Numbers are placement order; drag rows or preview tiles to change it", systemImage: "list.number"),
                .init("Tiled turns on tiling for the desktop and leaves the windows you skipped floating", systemImage: "rectangle.split.2x1"),
                .init("Floating Grid places windows into exact slots and leaves them floating", systemImage: "rectangle.grid.2x2"),
                .init("Template uses the slots of a saved template that fits this display", systemImage: "rectangle.3.offgrid"),
                .init("Undo Last Arrangement puts everything back", systemImage: "arrow.uturn.backward"),
                .init("The picker starts with as many windows as you picked last time", systemImage: "number"),
            ]
        }
    }

    var hasDiagram: Bool {
        switch self {
        case .desktopAutoTiling, .appRules, .focusAndCursor, .desktopScrub, .rightClickMenu, .layoutOutcomes:
            return true
        case .soloWindow, .backdrop, .megamap, .holdToMove, .workArea, .workAreaMenuBar, .workAreaContainment, .shortcutSettings, .keyboardLayers, .templates, .workSets, .windowPicker:
            return false
        }
    }
}

struct ContextHelpPoint: Hashable {
    let text: String
    let systemImage: String

    init(_ text: String, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }
}

/// The ⓘ beside a section title. Clicking it opens the topic's explanation, with its diagram when
/// it has one.
struct ContextHelpButton: View {
    let topic: ContextHelpTopic
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: isPresented ? "info.circle.fill" : "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isPresented ? Color.accentColor : Color.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("How \(topic.title) works")
        .accessibilityLabel("About \(topic.title)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ContextHelpCard(topic: topic)
        }
    }
}

/// A section title followed by its ⓘ, for GroupBox labels and list section headers.
struct HelpSectionLabel: View {
    let title: String
    let systemImage: String
    let topic: ContextHelpTopic

    var body: some View {
        HStack(spacing: 5) {
            Label(title, systemImage: systemImage)
            ContextHelpButton(topic: topic)
        }
    }
}

struct ContextHelpCard: View {
    let topic: ContextHelpTopic

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(topic.title)
                .font(.headline)

            Text(topic.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if topic.hasDiagram {
                diagram
            }

            if !topic.points.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(topic.points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: point.systemImage)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(point.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: topic.hasDiagram ? 680 : 420, alignment: .leading)
    }

    @ViewBuilder
    private var diagram: some View {
        switch topic {
        case .desktopAutoTiling:
            DesktopAutoTilingExplainerDiagram()
        case .appRules:
            AppRulesExplainerDiagram()
        case .focusAndCursor:
            HoverFocusExplainerDiagram()
        case .desktopScrub:
            DesktopScrubExplainerDiagram()
        case .rightClickMenu:
            RightClickMenuExplainerDiagram()
        case .layoutOutcomes:
            LayoutOutcomeExplainerDiagram()
        case .soloWindow, .backdrop, .megamap, .holdToMove, .workArea, .workAreaMenuBar, .workAreaContainment, .shortcutSettings, .keyboardLayers, .templates, .workSets, .windowPicker:
            EmptyView()
        }
    }
}
