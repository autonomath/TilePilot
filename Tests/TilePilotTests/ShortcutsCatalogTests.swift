#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

/// The categories, rows, names, and search of All Actions.
@MainActor
final class ShortcutsCatalogTests: XCTestCase {
    override func setUp() async throws {
        // Reloading shortcuts asks which windows are open.
        _ = NSApplication.shared
    }

    func testToolsComeFirstAndDirectionKeysShareRows() throws {
        let model = model(
            "alt - j : yabai -m window --focus west || /usr/bin/open -g \"tilepilot://feature/action.focus-left\"",
            "shift + alt - j : yabai -m window --warp west",
            "shift + alt - l : yabai -m window --warp east"
        )
        let sections = model.shortcutsCatalogSections()

        XCTAssertEqual(sections.map(\.group), [.tools, .tilingLayout, .focusedWindow, .workSets, .desktops, .keyboardTiling, .quickSettings, .tilePilot])
        XCTAssertEqual(titles(sections[0]), ["Solo Window", "Backdrop", "Window Picker", "MegaMap", "Work Area", "Hold to Move & Resize"])
        // Focus stays when keys are missing, so they can be recorded. Swap and Resize have none here.
        XCTAssertEqual(rowIDs(try section(.keyboardTiling, in: model)), ["directional.focusWindow", "directional.moveWindow"])
    }

    func testEveryToolIsAnActionInTools() {
        let grouped = model().featureDefinitions.filter { $0.group == .tools }.map(\.id.rawValue)

        XCTAssertEqual(Set(grouped), Set(TilePilotTool.allCases.map(\.rawValue)))
    }

    func testQuickMenuUsesOnlySavedPinsAndTheirOrder() throws {
        let model = model("ctrl + alt - f : /usr/bin/open -g \"tilepilot://feature/action.solo-window\"")
        model.workAreas = []
        model.pinnedShortcutKeys = []
        model.pinnedDirectionalGroupIDs = []
        let controller = StatusBarController(model: model, onOpenTilePilot: {}, onQuit: {})
        let ids = ["app.open-megamap", "screen.grid-floating", "action.solo-window", "screen.pick-windows-to-tile"]
        model.pinnedFeatureControlIDs = ids.reversed()
        model.shortcutsCustomOrderIDs = ids.map { "feature.\($0)" }
        let menu = controller.buildQuickMenu()
        XCTAssertEqual(menu.items.compactMap { $0.representedObject as? String }, ids)
        XCTAssertEqual(model.pinnedShortcutContextItems.map(\.id), model.shortcutsCustomOrderIDs)
        let solo = try XCTUnwrap(menu.item(withTitle: "Solo Window"))
        XCTAssertEqual(solo.keyEquivalent, "f")
        XCTAssertEqual(solo.keyEquivalentModifierMask, [.control, .option])
        model.soloWindowID = 123
        XCTAssertNotNil(controller.buildQuickMenu().item(withTitle: "Exit Solo Window"))

        model.pinnedFeatureControlIDs = []
        let empty = controller.buildQuickMenu()
        XCTAssertTrue(model.pinnedShortcutContextItems.isEmpty)
        for title in ["Open MegaMap", "Solo Window", "Exit Solo Window", "Window Picker", "Set Up Work Area…", "Hold to Move & Resize"] {
            XCTAssertNil(empty.item(withTitle: title), title)
        }
        XCTAssertNotNil(empty.item(withTitle: "Edit Pins…"))
        XCTAssertFalse(zip(empty.items, empty.items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem })
    }

    func testQuickSettingsArePinsLikeAnyOtherAndShowBothOnAndOffStates() throws {
        let model = model()
        model.workAreas = []
        model.pinnedShortcutKeys = []
        model.pinnedDirectionalGroupIDs = []
        model.pinnedFeatureControlIDs = ["app.toggle-window-outlines", "screen.grid-floating", "screen.toggle-desktop-tiling", "app.toggle-desktop-scrub", "app.toggle-work-area-menu-bar"]
        model.shortcutsCustomOrderIDs = model.pinnedFeatureControlIDs.map { "feature.\($0)" }
        model.desktopScrubEnabled = false
        model.showWindowOutlineOverlay = true
        let controller = StatusBarController(model: model, onOpenTilePilot: {}, onQuit: {})
        let menu = controller.buildQuickMenu()
        let names = menu.items.map(\.title)
        XCTAssertEqual(names.first, "Pinned")
        XCTAssertEqual(names[1...2], ["Show Window Outlines", "Floating Grid"])
        XCTAssertTrue(names[3].hasPrefix("Tiling on "), names[3])
        XCTAssertEqual(names[4...6], ["Desktop Scrub", "Show Work Area Menu Bar", "Edit Pins…"])
        XCTAssertFalse(names.contains("Quick Settings"))
        XCTAssertFalse(names.contains("Focus Windows on Hover"), "Not pinned")
        XCTAssertFalse(names.contains("Undo & Redo"))
        XCTAssertEqual(names.last, "Quit TilePilot")
        for row in [1, 3, 4, 5].map({ menu.items[$0] }) {
            XCTAssertNotNil(row.offStateImage, row.title)
            XCTAssertNotNil(row.toolTip, row.title)
        }
        XCTAssertEqual(menu.items[1].state, .on)
        XCTAssertEqual(menu.items[4].state, .off)
        XCTAssertFalse(menu.items[5].isEnabled, "There is no Work Area yet")

        model.desktopScrubEnabled = true
        model.workAreaLastFitBatch = WorkAreaFitBatch(createdAt: Date(), previousFramesByWindowID: [:])
        model.workAreas = [.init(displayUUID: "ABC", displayName: "Test", displayWidth: 1000, displayHeight: 700,
                                 normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1), systemBarEnabled: true)]
        let updated = controller.buildQuickMenu()
        XCTAssertEqual(updated.item(withTitle: "Desktop Scrub")?.state, .on)
        XCTAssertEqual(updated.item(withTitle: "Show Work Area Menu Bar")?.state, .on)
        XCTAssertEqual(updated.item(withTitle: "Show Work Area Menu Bar")?.isEnabled, true)
        XCTAssertGreaterThan(updated.indexOfItem(withTitle: "Undo & Redo"), 0)
        XCTAssertEqual(updated.indexOfItem(withTitle: "Undo Last Work Area Fit"), updated.indexOfItem(withTitle: "Undo & Redo") + 1)
    }

    func testEveryQuickSettingIsAnActionWithALinkAndARow() throws {
        let model = model()
        let definitions = model.featureDefinitions.filter { $0.group == .quickSettings }
        XCTAssertEqual(definitions.map(\.id.rawValue), QuickSetting.allCases.map(\.rawValue))
        XCTAssertEqual(rowIDs(try section(.quickSettings, in: model)), QuickSetting.allCases.map { "feature.\($0.rawValue)" })
        for definition in definitions {
            XCTAssertEqual(definition.preferredCommand?.contains("tilepilot://feature/\(definition.id.rawValue)"), true)
        }
        // On a desktop whose layout isn't known, the switch has no state to show.
        for setting in QuickSetting.allCases where setting != .tiling {
            XCTAssertNotNil(model.switchState(setting.featureID), setting.rawValue)
        }
        XCTAssertNil(model.switchState("screen.grid-floating"))

        let outlines = model.showWindowOutlineOverlay
        model.runFeatureControl(QuickSetting.windowOutlines.featureID)
        XCTAssertEqual(model.showWindowOutlineOverlay, !outlines)
        model.runFeatureControl(QuickSetting.windowOutlines.featureID)
        XCTAssertEqual(model.showWindowOutlineOverlay, outlines)
    }

    func testTilingSwitchMatchesTheVisibleDesktopEvenWhenSeveralAreOnScreen() {
        let model = model()
        let desktop = WindowServer.Space(id: 200, index: 2, displayIndex: 2, isFullScreen: false,
                                         isVisible: true, isActive: true, uuid: "second")
        func space(_ id: UInt64, _ index: Int, _ layout: String, visible: Bool = true) -> SpaceState {
            SpaceState(index: index, label: nil, displayId: index, focused: index == 2, visible: visible,
                       layout: layout, windowCount: 3, source: .live, macOSID: id)
        }
        let first = space(100, 1, "bsp")
        XCTAssertEqual(model.menuTilingState(for: desktop, in: [first, space(200, 2, "float")]), false)
        for tiled in ["bsp", "stack"] {
            XCTAssertEqual(model.menuTilingState(for: desktop, in: [space(200, 2, tiled)]), true)
        }
        XCTAssertNil(model.menuTilingState(for: nil, in: [first]))
        XCTAssertNil(model.menuTilingState(for: desktop, in: [space(201, 2, "float")]))
        XCTAssertNil(model.menuTilingState(for: desktop, in: [space(200, 3, "bsp")]))
        XCTAssertNil(model.menuTilingState(for: desktop, in: [space(200, 2, "bsp", visible: false)]))
    }

    func testPinnedAppRulesNameTheTargetAndOpeningTilePilotNeverAppearsTwice() throws {
        let model = model()
        model.pinnedFeatureControlIDs = ["app.open-tilepilot", "app.keep-on-top-when-floating", "app.never-auto-tile"]
        let controller = StatusBarController(model: model, onOpenTilePilot: {}, onQuit: {})
        let menu = controller.buildQuickMenu()
        XCTAssertEqual(menu.items.filter { $0.title == "Open TilePilot" }.count, 1)
        let keep = try XCTUnwrap(model.featureControlRow(forID: "app.keep-on-top-when-floating"))
        let exclude = try XCTUnwrap(model.featureControlRow(forID: "app.never-auto-tile"))
        XCTAssertEqual(model.pinnedMenuTitle(keep, appName: "Wire"), "Keep Wire on Top")
        XCTAssertEqual(model.pinnedMenuTitle(exclude, appName: "Wire"), "Never Auto-Tile Wire")
    }

    func testUpgradeKeepsExistingOrderAndNeverReinstatesAnUnpinnedTool() {
        let keys = ["TilePilot.pinnedFeatureControlIDs", "TilePilot.shortcutsCustomOrderIDs", "TilePilot.convertedFixedToolsToPins"]
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: keys[2])
        let existing = ["screen.grid-floating", "app.open-megamap", "screen.rotate-layout"]
        let old = model()
        old.pinnedFeatureControlIDs = existing
        old.shortcutsCustomOrderIDs = existing.map { "feature.\($0)" }
        old.convertFixedToolsToPins()
        XCTAssertEqual(Array(old.pinnedFeatureControlIDs.suffix(existing.count)), existing)
        XCTAssertEqual(Array(old.shortcutsCustomOrderIDs.suffix(existing.count)), existing.map { "feature.\($0)" })
        XCTAssertEqual(old.pinnedFeatureControlIDs.filter { $0 == "app.open-megamap" }.count, 1)
        XCTAssertTrue(old.isFeaturePinned(.init(rawValue: "action.solo-window")))
        old.toggleFeaturePinned(TilePilotTool.soloWindow.featureID)
        old.toggleFeaturePinned(TilePilotTool.megamap.featureID)

        let relaunched = model()
        relaunched.convertFixedToolsToPins()
        XCTAssertEqual(relaunched.pinnedFeatureControlIDs, old.pinnedFeatureControlIDs)
        XCTAssertFalse(relaunched.isFeaturePinned(TilePilotTool.soloWindow.featureID))
        XCTAssertFalse(relaunched.isFeaturePinned(TilePilotTool.megamap.featureID))
    }

    func testUpgradeAddsQuickSettingsAfterThePinsOnceAndNeverReinstatesOne() {
        let keys = ["TilePilot.pinnedFeatureControlIDs", "TilePilot.pinnedDirectionalGroupIDs", "TilePilot.pinnedShortcutKeys", "TilePilot.shortcutsCustomOrderIDs", "TilePilot.convertedQuickSettingsToPins"]
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        let settings = QuickSetting.allCases.map { "feature.\($0.rawValue)" }
        // As saved by 0.6.0, where the order also lists what isn't pinned, and as saved by a version without one.
        for order in [["feature.screen.grid-floating", "feature.app.open-tilepilot", "directional.focusWindow", "feature.app.open-megamap", "feature.screen.rotate-layout"], []] {
            defaults.removeObject(forKey: keys[4])
            let old = model()
            old.pinnedShortcutKeys = []
            old.pinnedDirectionalGroupIDs = ["focusWindow"]
            old.pinnedFeatureControlIDs = ["screen.grid-floating", "app.open-megamap"]
            old.shortcutsCustomOrderIDs = order
            old.persistPinnedDirectionalGroupIDs()
            old.convertQuickSettingsToPins()
            let pins = old.pinnedShortcutContextItems.map(\.id)
            XCTAssertEqual(Array(pins.suffix(settings.count)), settings)
            XCTAssertEqual(Set(pins.prefix(3)), ["feature.screen.grid-floating", "directional.focusWindow", "feature.app.open-megamap"])
            if !order.isEmpty { XCTAssertEqual(Array(pins.prefix(3)), ["feature.screen.grid-floating", "directional.focusWindow", "feature.app.open-megamap"]) }

            old.toggleFeaturePinned(QuickSetting.windowBadges.featureID)
            let relaunched = model()
            relaunched.convertQuickSettingsToPins()
            XCTAssertEqual(relaunched.pinnedShortcutContextItems.map(\.id), pins.filter { $0 != "feature.app.toggle-window-badges" })
        }
    }

    func testANewInstallHasItsQuickSettingsLast() {
        let model = model()
        let fresh = ReleaseDefaultsService().currentProfile().userState
        model.pinnedShortcutKeys = []
        model.pinnedDirectionalGroupIDs = fresh.pinnedDirectionalGroupIDs
        model.pinnedFeatureControlIDs = fresh.pinnedFeatureControlIDs
        model.shortcutsCustomOrderIDs = fresh.shortcutsCustomOrderIDs
        model.rebuildShortcutPresentationCaches()

        let pins = model.pinnedShortcutContextItems.map(\.id)
        XCTAssertEqual(Array(pins.prefix(TilePilotTool.allCases.count)), TilePilotTool.allCases.map { "feature.\($0.rawValue)" })
        XCTAssertEqual(Array(pins.suffix(7)), QuickSetting.allCases.map { "feature.\($0.rawValue)" })
    }

    func testANewPinGoesLastAndMovingPinsLeavesThePageAlone() {
        let keys = ["TilePilot.pinnedFeatureControlIDs", "TilePilot.pinnedDirectionalGroupIDs", "TilePilot.shortcutsCustomOrderIDs"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) } }
        let model = model()
        model.shortcutsCustomOrderIDs = []
        model.pinnedDirectionalGroupIDs = []
        model.pinnedFeatureControlIDs = ["screen.rotate-layout", "app.open-megamap"]
        model.rebuildShortcutPresentationCaches()
        let page = model.shortcutsCatalogSections().map(rowIDs)
        func pins() -> [String] { model.pinnedShortcutContextItems.map(\.id) }

        model.toggleFeaturePinned("action.solo-window")
        model.toggleDirectionalGroupPinned(.focusWindow)
        model.toggleFeaturePinned("screen.grid-floating")
        let megamap = "feature.app.open-megamap", rotate = "feature.screen.rotate-layout", solo = "feature.action.solo-window"
        let focus = "directional.focusWindow", grid = "feature.screen.grid-floating"
        XCTAssertEqual(pins(), [megamap, rotate, solo, focus, grid])

        model.setPinOrder(pins().moving(grid, to: 0))
        XCTAssertEqual(pins(), [grid, megamap, rotate, solo, focus])
        model.setPinOrder(["feature.gone"] + pins().moving(megamap, to: 4))
        XCTAssertEqual(pins(), [grid, rotate, solo, megamap, focus])
        XCTAssertEqual(model.shortcutsCatalogSections().map(rowIDs), page)

        // One that comes back goes last again, too.
        model.toggleFeaturePinned("screen.rotate-layout")
        XCTAssertEqual(model.lastActionMessage, "Removed Rotate Layout from the right-click menu.")
        model.toggleFeaturePinned("screen.rotate-layout")
        XCTAssertEqual(pins(), [grid, solo, megamap, focus, rotate])
    }

    func testEveryRowCanBePinnedExceptTheNumberedDesktops() {
        let keys = ["TilePilot.pinnedFeatureControlIDs", "TilePilot.pinnedDirectionalGroupIDs", "TilePilot.pinnedShortcutKeys", "TilePilot.shortcutsCustomOrderIDs"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) } }
        let model = model("alt - 1 : yabai -m space --focus 1", "alt - j : yabai -m window --focus west", "alt - d : open ~/Downloads")
        model.pinnedFeatureControlIDs = []
        model.pinnedDirectionalGroupIDs = []
        model.pinnedShortcutKeys = []
        model.shortcutsCustomOrderIDs = []
        model.rebuildShortcutPresentationCaches()

        let rows = model.shortcutsCatalogSections().flatMap(\.items)
        XCTAssertEqual(rows.filter { model.isPinned($0) == nil }.map(\.id), ["family.desktop-jump"])
        let pinnable = rows.filter { model.isPinned($0) == false }
        for row in pinnable.reversed() { model.togglePin(row) }
        // In the order they were pinned, each under the ID its row has, which is how a pin finds its row.
        XCTAssertEqual(model.pinnedShortcutContextItems.map(\.id), pinnable.reversed().map(\.id))
        for pin in model.pinnedShortcutContextItems { model.unpin(pin) }
        XCTAssertTrue(model.pinnedShortcutContextItems.isEmpty)
    }

    func testADraggedPinLandsInTheNearestGap() {
        // Three pins on the first line and one on the second.
        let frames = [CGRect(x: 0, y: 0, width: 100, height: 26), CGRect(x: 106, y: 0, width: 60, height: 26),
                      CGRect(x: 172, y: 0, width: 80, height: 26), CGRect(x: 0, y: 32, width: 90, height: 26)]
        func drop(_ x: CGFloat, _ y: CGFloat) -> PinDrop? { PinDrop(at: CGPoint(x: x, y: y), frames: frames, spacing: 6) }

        XCTAssertEqual(drop(20, 10)?.index, 0)
        XCTAssertEqual(drop(60, 10)?.index, 1)
        XCTAssertEqual(drop(60, 10)?.mark, CGPoint(x: 103, y: 13))
        // The end of one line and the start of the next are the same place in the order.
        XCTAssertEqual(drop(260, 10)?.index, 3)
        XCTAssertEqual(drop(260, 10)?.mark, CGPoint(x: 255, y: 13))
        XCTAssertEqual(drop(10, 50)?.index, 3)
        XCTAssertEqual(drop(10, 50)?.mark, CGPoint(x: -3, y: 45))
        XCTAssertEqual(drop(80, 50)?.index, 4)
        XCTAssertNil(drop(150, 200))
        XCTAssertNil(PinDrop(at: .zero, frames: [], spacing: 6))
    }

    func testTwoLinesForOneDirectionStayInTheSameRow() throws {
        let model = model("alt - j : yabai -m window --focus west", "cmd - h : yabai -m window --focus west")
        let keyboard = try section(.keyboardTiling, in: model)

        guard case .directionalFamily(.focusWindow, let bindings)? = keyboard.items.first else { return XCTFail("No Focus row") }
        XCTAssertEqual(bindings.map(\.entry.combo), ["alt - j", "cmd - h"])
        XCTAssertEqual(keyboard.items.count, 1)
    }

    func testNumberedDesktopsShareRowsAndOtherLinesKeepTheirOwn() throws {
        let model = model(
            "alt - 2 : /usr/bin/open -g \"tilepilot://desktop/2\"",
            "alt - 1 : yabai -m space --focus 1",
            "shift + alt - 1 : yabai -m window --space 1 --focus",
            "alt - n : yabai -m space --focus next",
            "alt - o : yabai -m display --focus next || yabai -m display --focus first"
        )
        let desktops = try section(.desktops, in: model)

        guard case .desktopJumpFamily(let jump) = desktops.items[0] else { return XCTFail("No Go to Desktop row") }
        XCTAssertEqual(jump.map(\.combo), ["alt - 1", "alt - 2"])
        guard case .desktopMoveFamily(let move) = desktops.items[1] else { return XCTFail("No Move Window to Desktop row") }
        XCTAssertEqual(move.map(\.combo), ["shift + alt - 1"])
        XCTAssertEqual(titles(desktops), ["Refresh MegaMap", "Focus Another Display", "Next Desktop"])
    }

    func testALineForADeletedTemplateStaysInTemplates() throws {
        let model = model("cmd - f : /usr/bin/open -g \"tilepilot://feature/template.apply.9ed15a05-73f2-478a-8a9f-5131b811f12f\"")

        XCTAssertEqual(titles(try section(.templates, in: model)), ["Apply a Deleted Template"])
    }

    func testLinesTilePilotDoesNotKnowAreNamedByWhatTheyRun() throws {
        let model = model(
            "cmd - return : open -a \"Google Chrome\"",
            "alt - d : open ~/Downloads",
            "alt - z : yabai -m window --toggle zoom-fullscreen",
            "alt - s : ~/.config/yabai/scripts/space-relief.sh 2 6"
        )

        XCTAssertEqual(
            titles(try section(.custom, in: model)),
            ["Open Downloads", "Open Google Chrome", "Space Relief", "yabai -m window --toggle zoom-fullscreen"]
        )
    }

    func testSearchMatchesEveryWordAcrossNamesCategoriesAndKeys() {
        let model = model(
            "shift + alt - r : yabai -m space --rotate 90",
            "alt - j : yabai -m window --focus west",
            "ctrl + shift + alt - g : /usr/bin/open -g \"tilepilot://feature/screen.grid-floating\"",
            "alt - z : yabai -m window --toggle zoom-fullscreen"
        )
        func found(_ query: String) -> [String] { model.shortcutsCatalogSections(query: query).flatMap(rowIDs) }

        XCTAssertEqual(found("i3"), ["directional.focusWindow"])
        XCTAssertEqual(found("Omarchy"), found("i3"))
        XCTAssertEqual(found("SOLO"), ["feature.action.solo-window"])
        XCTAssertEqual(found("window picker"), ["feature.screen.pick-windows-to-tile"])
        XCTAssertEqual(found("pick windows to tile"), ["feature.screen.pick-windows-to-tile"], "The name it had before")
        for query in ["rotate", "⇧⌥R", "shift + option + r", "option r", "arrange rotate"] {
            XCTAssertEqual(found(query), ["feature.screen.rotate-layout"], query)
        }
        // Names come first: not the actions that only mention floating windows in their description.
        XCTAssertEqual(found("float"), ["screen.set-floating-all-visible", "screen.bring-floating-front", "screen.grid-floating", "action.toggle-float"].map { "feature.\($0)" })
        XCTAssertEqual(found("balanced"), ["feature.screen.grid-auto-tiled"])
        // TilePilot's own lines all start with "open", so only a line it doesn't know matches by command.
        XCTAssertEqual(found("open"), ["feature.app.open-megamap", "feature.app.open-tilepilot"])
        XCTAssertEqual(found("zoom-fullscreen").count, 1)
        XCTAssertEqual(found("no such action"), [])
    }

    func testWorkSetsGoOneSetAtATimeUnderShortNames() throws {
        let model = model()
        model.workSets = ["Writing", "Code"].map {
            WorkSet(name: $0, sourceDisplayName: "Built-in", scopeKey: WorkSetScopeKey(displayID: 1, spaceIndex: 1), members: [])
        }
        model.rebuildShortcutPresentationCaches()

        XCTAssertEqual(
            titles(try section(.workSets, in: model)),
            ["Cycle Work Sets", "Activate Writing", "Add Window to Writing", "Activate Code", "Add Window to Code"]
        )
    }

    func testRightClickMenuOrderSurvivesAReloadAndLeavesThePageAlone() async throws {
        defer { UserDefaults.standard.removeObject(forKey: "TilePilot.shortcutsCustomOrderIDs") }
        let model = AppModel()
        let saved = ["feature.screen.rotate-layout", "feature.screen.grid-floating"]
        model.shortcutsCustomOrderIDs = saved
        await model.refreshShortcuts()

        XCTAssertEqual(Array(model.shortcutsCustomOrderIDs.prefix(2)), saved)
        XCTAssertEqual(Array(model.flatShortcutsItems().map(\.id).prefix(2)), saved)
        let arrange = rowIDs(try section(.tilingLayout, in: model))
        XCTAssertEqual(arrange.first, "feature.screen.set-floating-all-visible")
        XCTAssertEqual(arrange.last, "feature.screen.rotate-layout")
        let retile = try XCTUnwrap(arrange.firstIndex(of: "feature.screen.grid-auto-tiled"))
        XCTAssertEqual(arrange[(retile + 1)...(retile + 2)], ["feature.screen.undo-arrangement", "feature.screen.redo-arrangement"])
    }

    func testActionNamesAreShort() {
        for definition in model().featureDefinitions {
            XCTAssertLessThanOrEqual(definition.title.count, 30, definition.title)
            XCTAssertFalse(definition.title.hasSuffix("."), definition.title)
        }
    }

    func testOpenSectionsAreSavedAsAListAndToolsStartOpen() {
        XCTAssertEqual(ExpandedShortcutSections().ids, [])
        XCTAssertTrue(ExpandedShortcutSections(rawValue: "tilingLayout")["tools"], "Also for a list saved before Tools existed")
        XCTAssertTrue(ExpandedShortcutSections.all["tools"])
        XCTAssertFalse(ExpandedShortcutSections.none["tools"])
        var tools = ExpandedShortcutSections()
        tools["tools"] = false
        XCTAssertEqual(tools, .none)
        tools["tools"] = true
        XCTAssertEqual(tools.rawValue, "")

        var sections = ExpandedShortcutSections(rawValue: "templates,desktops")
        sections["templates"] = false
        sections["workSets"] = true
        XCTAssertEqual(sections.rawValue, "desktops,workSets")
        XCTAssertEqual(ExpandedShortcutSections(rawValue: ExpandedShortcutSections.all.rawValue), .all)
    }

    // MARK: Helpers

    /// A model with these skhdrc lines, no templates, and no Work Sets.
    private func model(_ lines: String...) -> AppModel {
        let model = AppModel()
        model.windowLayoutTemplates = []
        model.workSets = []
        model.shortcutEntries = lines.enumerated().map { index, line in
            let parts = line.components(separatedBy: " : ")
            return ShortcutEntry(id: UUID(), combo: parts[0], command: parts[1], category: "Other", sourceLine: index + 1,
                                 sourceFile: "skhdrc", warning: nil)
        }
        model.rebuildShortcutPresentationCaches()
        return model
    }

    private func section(_ group: UnifiedControlGroup, in model: AppModel) throws -> ShortcutsCatalogSection {
        try XCTUnwrap(model.shortcutsCatalogSections().first { $0.group == group })
    }

    private func rowIDs(_ section: ShortcutsCatalogSection) -> [String] {
        section.items.map(\.id)
    }

    private func titles(_ section: ShortcutsCatalogSection) -> [String] {
        section.items.compactMap { item in
            guard case .featureRow(let row) = item else { return nil }
            return row.shortTitle ?? row.title
        }
    }
}
#endif
