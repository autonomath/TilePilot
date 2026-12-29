#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

/// The categories, rows, names, and search in Actions & Shortcuts.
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

        XCTAssertEqual(sections.map(\.group), [.tools, .tilingLayout, .focusedWindow, .workSets, .desktops, .keyboardTiling, .tilePilot])
        XCTAssertEqual(titles(sections[0]), ["Solo Window", "Window Picker", "MegaMap", "Work Area", "Hold to Move & Resize"])
        // Focus stays when keys are missing, so they can be recorded. Swap and Resize have none here.
        XCTAssertEqual(rowIDs(try section(.keyboardTiling, in: model)), ["directional.focusWindow", "directional.moveWindow"])
    }

    func testEveryToolIsAnActionInTools() {
        let grouped = model().featureDefinitions.filter { $0.group == .tools }.map(\.id.rawValue)

        XCTAssertEqual(Set(grouped), Set(TilePilotTool.allCases.map(\.rawValue)))
    }

    func testAToolPinnedEarlierIsNotListedTwiceInTheMenus() {
        let model = model()
        model.pinnedFeatureControlIDs = ["screen.pick-windows-to-tile", "screen.grid-floating", "action.solo-window"]
        model.rebuildShortcutPresentationCaches()

        XCTAssertEqual(model.pinnedShortcutContextItems.map(\.id), ["feature.screen.grid-floating"])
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

    func testOpenSectionsAreSavedAsAListAndToolsStartOpen() throws {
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

        let suite = "TilePilotTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(sections.rawValue, forKey: ExpandedShortcutSections.defaultsKey)
        ExpandedShortcutSections.open(ExpandedShortcutSections.rightClickMenuID, in: defaults)
        XCTAssertEqual(defaults.string(forKey: ExpandedShortcutSections.defaultsKey), "desktops,rightClickMenu,workSets")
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
