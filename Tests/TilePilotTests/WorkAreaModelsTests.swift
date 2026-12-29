#if canImport(XCTest)
import AppKit
import QuartzCore
import XCTest
@testable import TilePilot

final class WorkAreaModelsTests: XCTestCase {
    private func configuration(uuid: String?, name: String = "SAMSUNG", width: Double = 3840, height: Double = 2160) -> WorkAreaConfiguration {
        WorkAreaConfiguration(
            displayUUID: uuid,
            displayName: name,
            displayWidth: width,
            displayHeight: height,
            normalizedRect: CGRect(x: 1.0 / 6.0, y: 0.25, width: 2.0 / 3.0, height: 2.0 / 3.0)
        )
    }

    func testCodableRoundTrip() throws {
        var original = configuration(uuid: "abcdef01-2345-4678-9abc-def012345678")
        original.containmentEnabled = false
        original.excludedApps = ["Finder"]
        original.backgroundEnabled = true
        original.backgroundColor = OverlayAccentColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        let decoded = try JSONDecoder().decode(WorkAreaConfiguration.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.displayUUID, "ABCDEF01-2345-4678-9ABC-DEF012345678")
    }

    func testOlderPayloadDecodesWithDefaults() throws {
        let json = """
        {"displayUUID":"ABC","displayName":"SAMSUNG","normalizedX":0.1,"normalizedY":0.2,"normalizedWidth":0.5,"normalizedHeight":0.5}
        """
        let decoded = try JSONDecoder().decode(WorkAreaConfiguration.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.enabled)
        XCTAssertTrue(decoded.containmentEnabled)
        XCTAssertFalse(decoded.backgroundEnabled)
        XCTAssertEqual(decoded.backgroundColor, .workAreaBackgroundDefault)
        XCTAssertEqual(decoded.excludedApps, [])
        XCTAssertEqual(decoded.normalizedRect, CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5))
    }

    func testBackgroundIsOptInAndRemembersItsColorWhileOff() {
        var saved = configuration(uuid: "AAA")
        XCTAssertNil(saved.activeBackgroundColor)
        saved.backgroundEnabled = true
        XCTAssertEqual(saved.activeBackgroundColor, OverlayAccentColor(red: 0, green: 0, blue: 0, alpha: 1))
        saved.backgroundColor = .floatingDefault
        saved.enabled = false
        XCTAssertNil(saved.activeBackgroundColor)
        saved.enabled = true
        XCTAssertEqual(saved.activeBackgroundColor, .floatingDefault)
        saved.backgroundEnabled = false
        XCTAssertNil(saved.activeBackgroundColor)
    }

    @MainActor
    func testBackgroundPanelFollowsOneDisplayAndClosesOnReset() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.last, let uuid = AppModel.workAreaScreenUUID(screen) else {
            throw XCTSkip("Needs a connected display")
        }
        let model = AppModel()
        var area = configuration(uuid: uuid, name: screen.localizedName, width: screen.frame.width, height: screen.frame.height)
        area.containmentEnabled = false
        model.workAreas = [area]
        let controller = WorkAreaBackgroundController(model: model)
        defer {
            model.workAreas = []
            withExtendedLifetime(controller) {}
        }
        func backgrounds() -> [NSWindow] {
            NSApp.windows.filter { $0.isVisible && $0.level.rawValue < 0 }
        }
        XCTAssertTrue(backgrounds().isEmpty)
        model.workAreas[0].backgroundEnabled = true
        let panel = try XCTUnwrap(backgrounds().first)
        XCTAssertEqual(backgrounds().count, 1)
        XCTAssertEqual(panel.frame, screen.frame)
        XCTAssertGreaterThan(panel.level.rawValue, Int(CGWindowLevelForKey(.desktopIconWindow)))
        CATransaction.flush() // AppKit defers the order and level changes until the transaction commits.
        let listed = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        let window = listed?.first { $0[kCGWindowNumber as String] as? Int == panel.windowNumber }
        let layer = try XCTUnwrap(window?[kCGWindowLayer as String] as? Int)
        XCTAssertEqual(layer, panel.level.rawValue)
        XCTAssertLessThan(layer, NSWindow.Level.normal.rawValue)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.isOpaque)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(panel.backgroundColor, OverlayAccentColor.workAreaBackgroundDefault.nsColor)
        model.workAreas[0].backgroundColor = .floatingDefault
        XCTAssertEqual(panel.backgroundColor, OverlayAccentColor.floatingDefault.nsColor)
        model.workAreas[0].enabled = false
        XCTAssertTrue(backgrounds().isEmpty)
        model.workAreas[0].enabled = true
        XCTAssertEqual(backgrounds().count, 1)
        model.workAreas[0].backgroundEnabled = false
        XCTAssertTrue(backgrounds().isEmpty)
        model.workAreas[0].backgroundEnabled = true
        model.workAreas = ReleaseDefaultsService().currentProfile().userState.workAreas
        XCTAssertTrue(backgrounds().isEmpty)
    }

    func testMatchingPrefersUUID() {
        let configurations = [configuration(uuid: "AAA"), configuration(uuid: "BBB")]
        let index = WorkAreaConfiguration.matchIndex(
            displayUUID: "bbb",
            displayName: "SAMSUNG",
            width: 3840,
            height: 2160,
            connectedUUIDs: ["AAA", "BBB"],
            in: configurations
        )
        XCTAssertEqual(index, 1)
    }

    func testMatchingFallsBackToSameSizeOrphanedConfiguration() {
        // The monitor came back with a new UUID; its old configuration is no longer connected.
        let configurations = [configuration(uuid: "BUILTIN", name: "Color LCD", width: 3840, height: 2160), configuration(uuid: "OLD")]
        let index = WorkAreaConfiguration.matchIndex(
            displayUUID: "NEW",
            displayName: "SAMSUNG",
            width: 3840,
            height: 2160,
            connectedUUIDs: ["NEW", "BUILTIN"],
            in: configurations
        )
        XCTAssertEqual(index, 1)

        let noMatch = WorkAreaConfiguration.matchIndex(
            displayUUID: "NEW",
            displayName: "SAMSUNG",
            width: 2560,
            height: 1440,
            connectedUUIDs: ["NEW", "BUILTIN"],
            in: configurations
        )
        XCTAssertNil(noMatch)
    }

    func testNormalizedRectScalesWithDisplayResolution() {
        let saved = configuration(uuid: "AAA")
        let area = WorkAreaGeometry.resolve(
            normalizedRect: saved.normalizedRect,
            displayFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: nil
        )
        XCTAssertEqual(area.minX, 427, accuracy: 1)
        XCTAssertEqual(area.minY, 360, accuracy: 1)
        XCTAssertEqual(area.width, 1707, accuracy: 1)
        XCTAssertEqual(area.height, 960, accuracy: 1)
    }

    func testExcludedAppsMatchLikeAppRules() {
        var saved = configuration(uuid: "AAA")
        saved.excludedApps = ["Google Chrome"]
        XCTAssertTrue(saved.excludesApp("google chrome"))
        XCTAssertFalse(saved.excludesApp("Safari"))
    }

    @MainActor
    func testContainmentSkipsTiledWindowsButIncludesWindowsOnFloatingDesktops() {
        let saved = configuration(uuid: "AAA")
        func window(floating: Bool, subrole: String = "AXStandardWindow", fullscreen: Bool = false) -> WindowState {
            WindowState(
                id: 1, pid: 42, app: "Notes", space: 3, display: 2,
                frameX: 0, frameY: 0, frameW: 800, frameH: 600,
                floating: floating, hasAXReference: true, canMove: true, canResize: true,
                title: "Note", role: "AXWindow", subrole: subrole,
                focused: false, isVisible: true, isMinimized: false, isHidden: false,
                source: .live, lastUpdatedAt: Date(), isNativeFullscreen: fullscreen
            )
        }
        func candidate(_ window: WindowState, layout: String) -> Bool {
            WorkAreaContainmentCoordinator.isCandidate(
                window, configuration: saved, visibleSpaces: [3], spaceLayout: layout, allowedWindowIDs: []
            )
        }

        XCTAssertFalse(candidate(window(floating: false), layout: "bsp"), "padding keeps tiled windows inside")
        XCTAssertTrue(candidate(window(floating: true), layout: "bsp"))
        XCTAssertTrue(candidate(window(floating: false), layout: "float"), "yabai reports managed windows on float desktops as not floating")
        XCTAssertFalse(candidate(window(floating: true, fullscreen: true), layout: "float"))
        XCTAssertFalse(candidate(window(floating: true, subrole: "AXDialog"), layout: "float"))
    }

    @MainActor
    func testContainmentStillMovesWindowsYabaiLostTrackOf() {
        let saved = configuration(uuid: "AAA")
        // After yabai restarts while the Mac is locked it reports existing windows with no
        // Accessibility reference, no role, and "can't move", although they are on screen.
        func window(hasAXReference: Bool, canMove: Bool, onScreen: Bool) -> WindowState {
            WindowState(
                id: 1, pid: 42, app: "Wire", space: 3, display: 2,
                frameX: -400, frameY: -1923, frameW: 1285, frameH: 1135,
                floating: false, hasAXReference: hasAXReference, canMove: canMove, canResize: canMove,
                title: "Wire", role: hasAXReference ? "AXWindow" : "", subrole: hasAXReference ? "AXStandardWindow" : "",
                focused: false, isVisible: true, isMinimized: false, isHidden: false,
                hasWindowServerMatch: onScreen,
                source: .live, lastUpdatedAt: Date()
            )
        }
        func candidate(_ window: WindowState) -> Bool {
            WorkAreaContainmentCoordinator.isCandidate(
                window, configuration: saved, visibleSpaces: [3], spaceLayout: "float", allowedWindowIDs: []
            )
        }

        XCTAssertTrue(candidate(window(hasAXReference: false, canMove: false, onScreen: true)), "lost by yabai, moved through Accessibility")
        XCTAssertFalse(candidate(window(hasAXReference: true, canMove: false, onScreen: true)), "yabai knows this window cannot move")
        XCTAssertFalse(candidate(window(hasAXReference: false, canMove: false, onScreen: false)), "not on screen")
    }
}
#endif
