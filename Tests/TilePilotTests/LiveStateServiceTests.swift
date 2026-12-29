#if canImport(XCTest)
import CoreGraphics
import Foundation
import XCTest
@testable import TilePilot

final class LiveStateServiceTests: XCTestCase {
    private typealias Attributes = WindowAttributeReader.Attributes

    private let laptop = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    private let monitor = CGRect(x: -1000, y: -1800, width: 3200, height: 1800)

    private func displaySpaces() -> [[String: Any]] {
        [
            [
                "Display Identifier": "LAPTOP",
                "Current Space": ["id64": 10],
                "Spaces": [["id64": 10, "type": 0], ["id64": 11, "type": 4]],
            ],
            [
                "Display Identifier": "MONITOR",
                "Current Space": ["id64": 21],
                "Spaces": [["id64": 20, "type": 0], ["id64": 21, "type": 0]],
            ],
        ]
    }

    private func desktops() -> WindowServer.Desktops {
        WindowServer.desktops(displaySpaces: displaySpaces(), displayOrder: ["LAPTOP", "MONITOR"], activeDisplay: "monitor") {
            $0 == "LAPTOP" ? laptop : monitor
        }
    }

    private let normal = WindowServer.Marks(tags: 0x3_0000_0100_482_001, attributes: 3, parentID: 0, level: 0)

    private func window(
        _ id: Int,
        pid: Int = 500,
        owner: String = "Notes",
        title: String = "",
        bounds: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        layer: Int = 0,
        order: Int? = 0,
        spaces: [UInt64] = [10],
        marks: WindowServer.Marks? = nil
    ) -> WindowServer.Window {
        .init(
            id: id, pid: pid, ownerName: owner, title: title, bounds: bounds, layer: layer, alpha: 1,
            orderIndex: order, spaceIDs: spaces, marks: marks ?? normal
        )
    }

    private func standard(_ title: String = "Document", frame: CGRect? = nil) -> Attributes {
        .init(title: title, role: "AXWindow", subrole: "AXStandardWindow", canMove: true, canResize: true, frame: frame)
    }

    private func state(
        _ windows: [WindowServer.Window],
        _ attributes: [Int: Attributes] = [:],
        focused: Int? = nil,
        tiling: LiveStateService.Tiling? = nil,
        names: [Int: String] = [:]
    ) -> LiveStateService.State {
        LiveStateService.state(
            desktops: desktops(),
            windows: windows,
            answers: .init(attributes: attributes, focusedWindowID: focused),
            tiling: tiling,
            appNames: names,
            displayNames: ["LAPTOP": "Built-in"],
            ownPID: 999
        )
    }

    // MARK: Desktops

    func testDesktopsAreNumberedAcrossDisplaysIncludingFullScreenOnes() {
        let spaces = desktops().spaces
        XCTAssertEqual(spaces.map(\.index), [1, 2, 3, 4])
        XCTAssertEqual(spaces.map(\.displayIndex), [1, 1, 2, 2])
        XCTAssertEqual(spaces.map(\.isFullScreen), [false, true, false, false])
        XCTAssertEqual(spaces.map(\.isVisible), [true, false, false, true])
        XCTAssertEqual(desktops().activeSpace?.index, 4)
    }

    func testDisplayNumbersFollowTheWindowServersOrder() {
        let swapped = WindowServer.desktops(
            displaySpaces: displaySpaces(), displayOrder: ["MONITOR", "LAPTOP"], activeDisplay: "LAPTOP"
        ) { _ in laptop }
        XCTAssertEqual(swapped.displays.map(\.uuid), ["MONITOR", "LAPTOP"])
        XCTAssertEqual(swapped.spaces.map(\.index), [1, 2, 3, 4])
        XCTAssertEqual(swapped.spaces.map(\.displayIndex), [2, 2, 1, 1])
    }

    func testSharedDesktopsBelongToTheFirstDisplay() {
        let shared = WindowServer.desktops(
            displaySpaces: [["Display Identifier": "Main", "Current Space": ["id64": 1], "Spaces": [["id64": 1, "type": 0]]]],
            displayOrder: ["LAPTOP", "MONITOR"],
            activeDisplay: "LAPTOP"
        ) { _ in laptop }
        XCTAssertEqual(shared.activeSpace?.index, 1)
        XCTAssertEqual(shared.spaces.map(\.displayIndex), [1])
    }

    // MARK: What counts as a window

    /// Values recorded on macOS 27.2.
    func testMarksTellOpenWindowsFromClosedOnes() {
        func marks(_ tags: UInt64, _ attributes: UInt64, level: Int32 = 0, parent: UInt32 = 0) -> WindowServer.Marks {
            .init(tags: tags, attributes: attributes, parentID: parent, level: level)
        }
        let open = marks(0x300000100482001, 3)
        XCTAssertTrue(open.isOpen && open.isStandardOrDialog && !open.isMinimized && !open.isHiddenWithApp)

        let minimized = marks(0x1300000100480001, 1)
        XCTAssertTrue(minimized.isOpen && minimized.isMinimized && minimized.isStandardOrDialog)

        let hidden = marks(0x300008100480001, 1)
        XCTAssertTrue(hidden.isOpen && hidden.isHiddenWithApp && !hidden.isMinimized)

        let keptAfterClosing = marks(0x200000100480001, 1)
        XCTAssertFalse(keptAfterClosing.isOpen)

        let popup = marks(0x1400c0202, 3)
        XCTAssertFalse(popup.isStandardOrDialog)
        XCTAssertFalse(marks(0x300000100482001, 3, level: 25).isStandardOrDialog)
        XCTAssertFalse(marks(0x300000100482001, 3, parent: 42).isStandardOrDialog)
    }

    // MARK: Windows

    func testEverythingFloatsWithoutYabai() {
        let result = state([window(1)], [1: standard()])
        XCTAssertEqual(result.windows.map(\.floating), [true])
        XCTAssertEqual(Set(result.spaces.map(\.layout)), ["float"])
        XCTAssertFalse(result.tilingIsLive)
    }

    func testYabaiAddsTilingAndLayouts() {
        let tiling = LiveStateService.Tiling(floatingByWindowID: [1: false, 2: true], layoutByDesktop: [1: "bsp"], labelByDesktop: [1: "web"])
        let result = state([window(1), window(2), window(3)], [1: standard(), 2: standard(), 3: standard()], tiling: tiling)
        // yabai knows nothing of window 3, so it can't be tiled.
        XCTAssertEqual(result.windows.map(\.floating), [false, true, true])
        XCTAssertEqual(result.spaces.map(\.layout), ["bsp", "float", "float", "float"])
        XCTAssertEqual(result.spaces.first?.label, "web")
        XCTAssertTrue(result.tilingIsLive)
    }

    func testAppThatDoesNotAnswerKeepsItsWindows() {
        let result = state([window(1, owner: "Wire", title: "Wire")])
        let wire = result.windows.first
        XCTAssertEqual(wire?.title, "Wire")
        XCTAssertEqual(wire?.isVisible, true)
        XCTAssertEqual(wire?.isRuntimeManageable, false)
        XCTAssertEqual(result.spaces.first?.windowCount, 1)
    }

    func testAppNamesFollowTheRunningApp() {
        XCTAssertEqual(state([window(1, owner: "Telegram 2")], names: [500: "Telegram"]).windows.first?.app, "Telegram")
        XCTAssertEqual(state([window(1, owner: "Telegram 2")]).windows.first?.app, "Telegram 2")
    }

    func testHelperWindowsAreLeftOutUnlessTheAppListsThem() {
        let panel = WindowServer.Marks(tags: 0x2001004d2002, attributes: 3, parentID: 0, level: 3)
        let palette = Attributes(title: "Colors", role: "AXWindow", subrole: "AXFloatingWindow", canMove: true)
        let tooltip = Attributes(role: "AXHelpTag", canMove: true)
        let overlay = Attributes(title: "ChatGPT", role: "AXWindow", subrole: "AXDialog", canMove: true)
        let result = state(
            [window(1, marks: panel), window(2, layer: 3, marks: panel), window(3, marks: panel), window(4, bounds: laptop, layer: 3, marks: panel)],
            [2: palette, 3: tooltip, 4: overlay]
        )
        XCTAssertEqual(result.windows.map(\.id), [2])
        XCTAssertEqual(result.windows.first?.hasWindowServerMatch, false)
        XCTAssertEqual(result.windows.first?.isVisible, true)
    }

    func testInvisibleSystemWindowsAreLeftOut() {
        let empty = Attributes(role: "AXWindow", subrole: "AXUnknown", canMove: true, canResize: false)
        let borderless = Attributes(title: "zsh", role: "AXWindow", subrole: "AXUnknown", canMove: true, canResize: true)
        let result = state([window(1, owner: "Notification Centre"), window(2, owner: "kitty")], [1: empty, 2: borderless])
        XCTAssertEqual(result.windows.map(\.id), [2])
        XCTAssertEqual(result.windows.first?.isRuntimeManageable, true)
    }

    func testTilePilotsOwnPanelsAreLeftOut() {
        let result = state(
            [window(1, pid: 999, owner: "TilePilot"), window(2, pid: 999, owner: "TilePilot"), window(3, owner: "TilePilotSlot")],
            [1: standard("TilePilot"), 3: standard()]
        )
        XCTAssertEqual(result.windows.map(\.id), [1])
    }

    func testWindowOnAllDesktopsCountsForTheOneInView() {
        let onMonitor = window(1, bounds: CGRect(x: 0, y: -900, width: 400, height: 300), spaces: [10, 20, 21])
        let result = state([onMonitor], [1: standard()])
        XCTAssertEqual(result.windows.first?.space, 4)
        XCTAssertEqual(result.windows.first?.display, 2)
    }

    func testMinimizedHiddenAndFullScreenWindows() {
        let minimized = WindowServer.Marks(tags: 0x1300000100480001, attributes: 1, parentID: 0, level: 0)
        let hidden = WindowServer.Marks(tags: 0x300008100480001, attributes: 1, parentID: 0, level: 0)
        let result = state([
            window(1, order: nil, marks: minimized),
            window(2, order: nil, marks: hidden),
            window(3, order: nil, spaces: [11]),
        ]).windows
        XCTAssertEqual(result.map(\.isMinimized), [true, false, false])
        XCTAssertEqual(result.map(\.isHidden), [false, true, false])
        XCTAssertEqual(result.map(\.isNativeFullscreen), [false, false, true])
        XCTAssertEqual(result.map(\.isVisible), [false, false, false])
    }

    /// A busy app's last answer may be from before its window left the Dock.
    func testLastAnswerDoesNotKeepAWindowInTheDock() {
        var inDock = standard()
        inDock.isMinimized = true
        XCTAssertEqual(state([window(1)], [1: inDock]).windows.first?.isMinimized, false)
        inDock.frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        XCTAssertEqual(state([window(1)], [1: inDock]).windows.first?.isMinimized, true)
        inDock.frame = nil
        XCTAssertEqual(state([window(1, pid: 999, owner: "TilePilot")], [1: inDock]).windows.first?.isMinimized, true)
    }

    func testFocusFollowsTheAnswerOnly() {
        let result = state([window(1), window(2)], [1: standard(), 2: standard()], focused: 2)
        XCTAssertEqual(result.windows.filter(\.focused).map(\.id), [2])
    }

    func testMissionControlIsNoticedFromAppsOwnFrames() {
        let real = CGRect(x: 100, y: 100, width: 800, height: 600)
        let shrunk = CGRect(x: 300, y: 400, width: 200, height: 150)
        let moving = [window(1, bounds: shrunk), window(2, bounds: shrunk)]
        XCTAssertTrue(state(moving, [1: standard(frame: real), 2: standard(frame: real)]).windowServerLooksTransformed)
        // An app that didn't answer this time proves nothing.
        XCTAssertFalse(state(moving, [1: standard(), 2: standard()]).windowServerLooksTransformed)
        XCTAssertFalse(state([window(1), window(2)], [1: standard(frame: real), 2: standard(frame: real)]).windowServerLooksTransformed)
    }

    // MARK: yabai's answer

    func testReadsTilingFromYabai() {
        let tiling = LiveStateService.tiling(
            windowsJSON: """
            [{"id":1,"is-floating":false,"has-ax-reference":true},
             {"id":2,"is-floating":true,"has-ax-reference":true},
             {"id":3,"is-floating":false,"has-ax-reference":false}]
            """,
            spacesJSON: #"[{"index":1,"type":"bsp","label":""},{"index":2,"type":"float","label":"mail"}]"#
        )
        XCTAssertEqual(tiling?.floatingByWindowID, [1: false, 2: true])
        XCTAssertEqual(tiling?.layoutByDesktop, [1: "bsp", 2: "float"])
        XCTAssertEqual(tiling?.labelByDesktop, [2: "mail"])
        XCTAssertNil(LiveStateService.tiling(windowsJSON: "", spacesJSON: "[]"))
    }
}
#endif
