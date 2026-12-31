#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

@MainActor
final class BackdropTests: XCTestCase {
    override func setUp() async throws {
        // Rebuilding the pins asks which windows are open.
        _ = NSApplication.shared
    }

    private func window(_ id: Int, pid: Int? = nil, space: Int = 2, display: Int = 2, subrole: String = "AXStandardWindow",
                        focused: Bool = false, visible: Bool = true, minimized: Bool = false, hidden: Bool = false) -> WindowState {
        WindowState(id: id, pid: pid ?? id, app: "App \(id)", space: space, display: display, frameX: 0, frameY: 0, frameW: 800, frameH: 600,
                    floating: true, hasAXReference: true, canMove: true, canResize: true, title: "Window \(id)", role: "AXWindow",
                    subrole: subrole, focused: focused, isVisible: visible, isMinimized: minimized, isHidden: hidden,
                    hasWindowServerMatch: visible, source: .live)
    }

    private func ids(_ windows: [WindowState], order: [Int]) -> [Int] {
        BackdropPlanner.windows(on: 2, display: 2, among: windows, order: order).map(\.id)
    }

    /// Click three windows, turn it on, move it back twice: those three show.
    func testStartsBehindTheWindowInUseAndGoesBackOneWindowAtATime() {
        let order = [30, 20, 10, 40, 50]
        let windows = ids([10, 20, 30, 40, 50].map { window($0, focused: $0 == 30) }, order: order)
        XCTAssertEqual(windows, order)

        var place = BackdropPlace(total: windows.count, inFront: BackdropPlanner.firstCount(of: windows, focused: 30, order: order))
        XCTAssertEqual(place.inFront, 1)
        for _ in 1...2 { place.inFront = place.after(.back)! }
        XCTAssertEqual(Array(windows.prefix(place.inFront)), [30, 20, 10])
        place.inFront = place.after(.forward)!
        XCTAssertEqual(Array(windows.prefix(place.inFront)), [30, 20])
    }

    func testStopsWithOneWindowInFrontAndWithNoneBehind() {
        XCTAssertNil(BackdropPlace(total: 5, inFront: 1).after(.forward))
        XCTAssertNil(BackdropPlace(total: 5, inFront: 5).after(.back))
        XCTAssertEqual(BackdropPlace(total: 5, inFront: 4).after(.back), 5)
        // A lone window can still have the wallpaper covered.
        let alone = BackdropPlace(total: 1, inFront: 1)
        XCTAssertFalse(alone.canGoForward || alone.canGoBack)
    }

    /// Keep on Top holds windows above the one in use.
    func testNeverStartsInFrontOfTheWindowInUse() {
        let order = [1, 2, 3, 4]
        XCTAssertEqual(BackdropPlanner.firstCount(of: order, focused: 3, order: order), 3)
        XCTAssertEqual(BackdropPlanner.firstCount(of: order, focused: 4, order: order), 4)
        // Nothing has focus on an empty part of the desktop, or it is on another one.
        XCTAssertEqual(BackdropPlanner.firstCount(of: order, focused: nil, order: order), 1)
        XCTAssertEqual(BackdropPlanner.firstCount(of: order, focused: 99, order: order), 1)
    }

    func testCountsOnlyWindowsSomeoneCanSeeOnThisDesktop() {
        let windows = [window(1), window(2, space: 1), window(3, visible: false), window(4, minimized: true),
                       window(5, hidden: true), window(6), window(7), window(8, display: 1)]
        // 7 closed since the list was made, and 90 is something TilePilot doesn't list, such as an outline.
        XCTAssertEqual(ids(windows, order: [90, 6, 5, 4, 3, 2, 8, 1]), [6, 1])
    }

    func testClickOnTheBackdropCannotRaiseItOrTypeIntoIt() throws {
        let panel = BackdropPanel()
        defer { panel.close() }
        let view = try XCTUnwrap(panel.contentView)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                                    timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                    eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertTrue(view.acceptsFirstMouse(for: click))
        XCTAssertTrue(view.shouldDelayWindowOrdering(for: click))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.level, .normal)
    }

    func testADialogGoesAlongWithItsAppUnlessItIsAllTheAppShows() {
        let save = window(1, pid: 7, subrole: "AXDialog", focused: true), document = window(2, pid: 7)
        let lone = window(3, pid: 8, subrole: "AXDialog"), unanswered = window(4, subrole: "")
        let order = [1, 2, 3, 4]
        let windows = ids([save, document, lone, unanswered], order: order)
        XCTAssertEqual(windows, [2, 3, 4])
        XCTAssertEqual(BackdropPlanner.firstCount(of: windows, focused: 1, order: order), 1, "Behind the document, not between it and its dialog")
    }

    func testCountsFromWhereAnyBackdropIs() {
        let order = [1, 90, 2, 500, 3]
        XCTAssertEqual(BackdropPlanner.count(of: [1, 2, 3], inFrontOf: 500, order: order), 2)
        XCTAssertNil(BackdropPlanner.count(of: [1, 2, 3], inFrontOf: 501, order: order))
    }

    func testButtonsGoToAFreeCornerAndStayThere() {
        // A TV above and to the left of the main display.
        let tv = CGRect(x: -960, y: -2160, width: 3840, height: 2160)
        let size = CGSize(width: 192, height: 34)
        func corner(_ windows: [CGRect], current: BackdropCorner? = nil) -> BackdropCorner? {
            BackdropCorner.free(for: size, in: tv, margin: 12, windows: windows, current: current)
        }
        XCTAssertEqual(BackdropCorner.bottomRight.frame(for: size, in: tv, margin: 12), CGRect(x: 2676, y: -46, width: 192, height: 34))
        XCTAssertEqual(BackdropCorner.topLeft.frame(for: size, in: tv, margin: 12), CGRect(x: -948, y: -2148, width: 192, height: 34))
        for corner in BackdropCorner.allCases { XCTAssertTrue(tv.contains(corner.frame(for: size, in: tv, margin: 12))) }

        let right = CGRect(x: 1880, y: -2160, width: 1000, height: 2160)
        XCTAssertEqual(corner([]), .bottomRight)
        XCTAssertEqual(corner([right]), .bottomLeft)
        XCTAssertEqual(corner([], current: .bottomLeft), .bottomLeft, "Doesn't go back just because it could")
        XCTAssertEqual(corner([right], current: .bottomRight), .bottomLeft)
        XCTAssertNil(corner([tv]))
    }

    func testSearchingFocusModesFindsBothToolsAndBothSteps() {
        let model = AppModel()
        model.rebuildShortcutPresentationCaches()
        let results = model.shortcutsCatalogSections(query: "focus modes").flatMap(\.items).map(\.id)
        XCTAssertEqual(results, ["feature.action.solo-window", "feature.action.toggle-backdrop",
                                 "feature.action.backdrop-back", "feature.action.backdrop-forward"])
    }

    func testDefaultPressesReachTheRightActionIncludingArrowsWithFn() throws {
        let plan = ShortcutPlan(shortcutFile(DefaultShortcutProfile.managedSectionBody()))
        var filter = ShortcutFilter()
        filter.wanted = Set(plan.own.compactMap { $0.chords.first })
        for (code, id) in [(8, AppModel.backdropFeatureID), (125, AppModel.backdropBackFeatureID), (126, AppModel.backdropForwardFeatureID)] {
            let down = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true))
            down.flags = [.maskControl, .maskShift, .maskAlternate]
            if code != 8 { down.flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
            let press = filter.decide(.keyDown, down)
            XCTAssertTrue(press.takes)
            let chord = try XCTUnwrap(press.report?.chord)
            let binding = try XCTUnwrap(plan.own.first { $0.chords == [chord] })
            XCTAssertEqual(binding.elsewhere, .run("/usr/bin/open -g \"tilepilot://feature/\(id.rawValue)\""))
            let up = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false))
            up.flags = []
            XCTAssertTrue(filter.decide(.keyUp, up).takes)
        }
    }

    func testAllThreeActionsHaveDefaultKeysAndAppearInKeyboardLayers() throws {
        let model = AppModel()
        let body = ReleaseDefaultsService().currentProfile().configState.managedShortcuts
        for (id, keys) in [(AppModel.backdropFeatureID, "ctrl + shift + alt - c"), (AppModel.backdropBackFeatureID, "ctrl + shift + alt - down"),
                           (AppModel.backdropForwardFeatureID, "ctrl + shift + alt - up")] {
            let feature = try XCTUnwrap(model.featureDefinitions.first { $0.id == id })
            let command = try XCTUnwrap(feature.preferredCommand)
            XCTAssertTrue(body.contains("# TILEPILOT_FEATURE \(id.rawValue)\n\(keys) : \(command)"), id.rawValue)
            // Also for a line someone wrote without the marker.
            let entry = ShortcutEntry(id: UUID(), combo: keys, command: command, category: "Other", sourceLine: 1, sourceFile: "skhdrc", warning: nil)
            XCTAssertEqual(model.featureDefinition(for: entry)?.id, id)
            let place = KeyboardLayerActionCatalog.placement(featureID: id.rawValue, group: feature.group)
            XCTAssertEqual(place.section, "Tools")
            guard case .symbol(let name) = KeyboardLayerActionCatalog.featureIcon(id: id.rawValue, fallback: "questionmark") else { return XCTFail("No symbol") }
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    func testTheMenuOffersToHideAnyBackdropOnTheDesktopInUse() throws {
        let model = AppModel()
        let row = try XCTUnwrap(model.buildFeatureControlRows(from: []).first { $0.featureID == AppModel.backdropFeatureID })
        let display = DisplayState(id: 2, name: "TV", frameX: 0, frameY: 0, frameW: 3840, frameH: 2160, focused: true, windowCount: 1, source: .live)
        let desktop = SpaceState(index: 2, label: nil, displayId: 2, focused: true, visible: true, layout: "float", windowCount: 1, source: .live, macOSID: 200)
        model.latestLiveStateSnapshot = LiveStateSnapshot(displays: [display], spaces: [desktop], windows: [window(1, focused: true)], fallbackDisplays: [],
                                                          source: .live, lastUpdatedAt: Date(), lastErrorMessage: nil)
        XCTAssertEqual(model.pinnedMenuTitle(row), "Backdrop")

        let scope = WorkSetScopeKey(displayID: 2, spaceIndex: 2)
        model.recentWindowTilerBackdropPresentations[scope] = .init(workSetID: UUID(), display: display, color: .workSetBackdropDefault, anchorWindow: nil)
        model.backdropWindowNumbers[scope] = 500
        XCTAssertEqual(model.pinnedMenuTitle(row), "Hide Backdrop")
    }

    func testAnUpdatePinsItOnceBesideSoloWindow() {
        let keys = ["TilePilot.pinnedFeatureControlIDs", "TilePilot.shortcutsCustomOrderIDs", "TilePilot.pinnedBackdropOnce"]
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        let backdrop = "action.toggle-backdrop", grid = "screen.grid-floating"
        func updated(_ pins: [String], order: [String]) -> AppModel {
            defaults.removeObject(forKey: keys[2])
            let model = AppModel()
            model.pinnedShortcutKeys = []
            model.pinnedDirectionalGroupIDs = []
            model.pinnedFeatureControlIDs = pins
            model.shortcutsCustomOrderIDs = order.map { "feature.\($0)" } + ["shortcut.alt - d\nopen ~/Downloads"]
            model.pinBackdropOnce()
            return model
        }

        let model = updated([grid, "action.solo-window"], order: [grid, "action.solo-window", "screen.rotate-layout"])
        XCTAssertEqual(model.pinnedShortcutContextItems.map(\.id), [grid, "action.solo-window", backdrop].map { "feature.\($0)" })
        XCTAssertEqual(model.shortcutsCustomOrderIDs.last, "shortcut.alt - d\nopen ~/Downloads", "A place for a line that isn't loaded yet")
        model.toggleFeaturePinned(AppModel.backdropFeatureID)
        model.pinBackdropOnce()
        XCTAssertFalse(model.isFeaturePinned(AppModel.backdropFeatureID))

        let withoutSolo = updated([grid, "app.open-megamap"], order: ["app.open-megamap", grid, "action.solo-window"])
        XCTAssertEqual(withoutSolo.pinnedShortcutContextItems.map(\.id), ["app.open-megamap", grid, backdrop].map { "feature.\($0)" })
        XCTAssertFalse(updated([grid], order: [grid]).isFeaturePinned(AppModel.backdropFeatureID), "A menu without tools stays without")
    }

    func testItIsOpaqueUntilSomeoneChangesThat() throws {
        let suite = "BackdropTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Solo Window has an opacity of its own.
        SoloWindowSettings(opacity: 0.6).save(to: defaults)
        XCTAssertEqual(BackdropSettings.load(from: defaults).opacity, 1)
        let custom = BackdropSettings(color: .workAreaBackgroundDefault, opacity: 0.8)
        custom.save(to: defaults)
        XCTAssertEqual(BackdropSettings.load(from: defaults), custom)
        XCTAssertEqual(SoloWindowSettings.load(from: defaults).opacity, 0.6)
        XCTAssertEqual(ReleaseDefaultsService().currentProfile().userState.backdrop, BackdropSettings())
    }

    func testHelpUsesSymbolsThatExist() {
        for point in ContextHelpTopic.backdrop.points {
            XCTAssertNotNil(NSImage(systemSymbolName: point.systemImage, accessibilityDescription: nil), point.systemImage)
        }
    }
}
#endif
