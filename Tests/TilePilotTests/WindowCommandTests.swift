#if canImport(XCTest)
import CoreGraphics
import XCTest
@testable import TilePilot

final class WindowCommandTests: XCTestCase {
    private func parse(_ text: String) -> WindowCommand? {
        let steps = steps(text)
        return steps?.count == 1 ? steps?.first?.command : nil
    }

    private func steps(_ text: String) -> [WindowCommand.Step]? {
        WindowCommand.parse(text.split(separator: " ").map(String.init))
    }

    func testReadsTheCommandsShortcutsUse() {
        XCTAssertEqual(parse("window --focus west"), .focusToward(.west))
        XCTAssertEqual(parse("window --resize left:-80:0"), .resize(.left, dx: -80, dy: 0))
        XCTAssertEqual(parse("window --space 3"), .sendToDesktop(.number(3), follow: false))
        XCTAssertEqual(parse("window --space next --focus"), .sendToDesktop(.next, follow: true))
        XCTAssertEqual(parse("window --display prev"), .sendToDisplay(.previous, follow: false))
        XCTAssertEqual(parse("window --toggle float"), .toggleFloating)
        XCTAssertEqual(parse("window --toggle zoom-fullscreen"), .fill)
        XCTAssertEqual(parse("window --warp east"), .rearrangeTiles)
        XCTAssertEqual(parse("space --focus 2"), .focusDesktop(.number(2)))
        XCTAssertEqual(parse("space --layout bsp"), .setLayout("bsp", desktop: nil))
        XCTAssertEqual(parse("space 2 --layout stack"), .setLayout("stack", desktop: 2))
        XCTAssertEqual(parse("space --balance"), .rearrangeTiles)
        XCTAssertEqual(parse("display --focus next"), .focusDisplay(.next))
    }

    func testReadsTheWindowACommandNames() {
        for text in ["window 812 --close", "window --minimize 812", "window --focus 812"] {
            XCTAssertEqual(steps(text)?.map(\.windowID), [812], text)
        }
        XCTAssertEqual(steps("window --close")?.map(\.windowID), [nil])
        XCTAssertNil(steps("window --close recent"))
        XCTAssertNil(steps("window --minimize mouse"))
    }

    func testReadsSeveralCommandsInOneMessage() throws {
        let both = try XCTUnwrap(steps("window 812 --toggle float --grid 4:4:1:1:2:2"))
        XCTAssertEqual(both.map(\.command), [.toggleFloating, .grid(rows: 4, columns: 4, x: 1, y: 1, width: 2, height: 2)])
        XCTAssertEqual(both.map(\.windowID), [812, 812])
        XCTAssertEqual(both.map(\.words), [["window", "812", "--toggle", "float"], ["window", "812", "--grid", "4:4:1:1:2:2"]])
        XCTAssertEqual(steps("space --layout bsp --balance")?.map(\.command), [.setLayout("bsp", desktop: nil), .rearrangeTiles])
        // Half a message would do something nobody asked for.
        XCTAssertNil(steps("window --toggle float --opacity 0.5"))
    }

    func testLeavesOutWhatOnlyYabaiKnows() {
        for text in ["query --windows", "window --opacity 0.5", "window --toggle sticky", "space --layout spiral", "window --resize wide",
                     "space 2 --balance", "window --focus east west", "window", "", "space --focus recent", "signal --add event=x action=y"] {
            XCTAssertNil(parse(text), text)
        }
    }

    func testNumbersNoScreenHasAreRefused() {
        for text in ["window --move abs:nan:0", "window --move rel:inf:0", "window --resize abs:1e300:5", "window --resize left:-1e9:0",
                     "window --grid 1:1:-9223372036854775808:0:1:1", "window --grid 1:1:0:0:1:9999999999"] {
            XCTAssertNil(parse(text), text)
        }
    }

    func testCommandsAboutTilesMeanNothingWithoutThem() {
        for text in ["window --toggle split", "window --toggle zoom-parent", "window --focus next", "window --focus stack.prev",
                     "space --toggle padding", "space --gap abs:10"] {
            XCTAssertEqual(parse(text), .rearrangeTiles, text)
        }
        XCTAssertNil(parse("space --toggle mission-control"))
    }

    func testTellsWhichShortcutsTakeYabai() {
        for command in ["yabai -m space --focus recent", "yabai -m window --toggle sticky", "/opt/homebrew/bin/yabai -m space --create && open -a Mail",
                        "yabai -m config focus_follows_mouse autofocus", "yabai -m display --focus west 2>/dev/null"] {
            XCTAssertTrue(WindowCommand.needsYabai(command), command)
        }
        for command in ["yabai -m window --focus west || open -g tilepilot://feature/x", "yabai -m query --windows | jq .", "~/bin/my-yabai-script.sh",
                        #"yabai -m window --focus "$(yabai -m query --windows --space | jq '.[0].id')""#, "yabai -m space --layout bsp >/dev/null 2>&1"] {
            XCTAssertFalse(WindowCommand.needsYabai(command), command)
        }
        XCTAssertFalse(WindowCommand.needsYabai("alt - j : yabai -m window --focus west # like yabai -m window --focus recent"))
        // None of TilePilot's own shortcuts keeps yabai running.
        XCTAssertFalse(WindowCommand.needsYabai(DefaultShortcutProfile.managedSectionBody()))
    }

    func testResizesFromTheNamedEdgeAsYabaiDoes() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        func result(_ text: String) -> CGRect? { parse(text)?.frame(from: frame, area: .zero) }
        XCTAssertEqual(result("window --resize left:-80:0"), CGRect(x: 20, y: 100, width: 480, height: 300))
        XCTAssertEqual(result("window --resize right:80:0"), CGRect(x: 100, y: 100, width: 480, height: 300))
        XCTAssertEqual(result("window --resize top:0:-80"), CGRect(x: 100, y: 20, width: 400, height: 380))
        XCTAssertEqual(result("window --resize bottom:0:-80"), CGRect(x: 100, y: 100, width: 400, height: 220))
        XCTAssertEqual(result("window --resize abs:640:480"), CGRect(x: 100, y: 100, width: 640, height: 480))
        XCTAssertEqual(result("window --move rel:10:-10"), CGRect(x: 110, y: 90, width: 400, height: 300))
        XCTAssertEqual(result("window --move abs:0:25"), CGRect(x: 0, y: 25, width: 400, height: 300))
    }

    func testGridCellsStayInsideTheArea() {
        let area = CGRect(x: 0, y: 30, width: 1200, height: 900)
        XCTAssertEqual(parse("window --grid 1:2:1:0:1:1")?.frame(from: .zero, area: area), CGRect(x: 600, y: 30, width: 600, height: 900))
        XCTAssertEqual(parse("window --grid 2:2:1:1:5:5")?.frame(from: .zero, area: area), CGRect(x: 600, y: 480, width: 600, height: 450))
        XCTAssertNil(parse("window --grid 0:0:0:0:1:1"))
    }

    func testPlacesCountFromTheCurrentOne() {
        XCTAssertEqual(WindowCommand.Place.next.resolved(from: 2, in: [1, 2, 3]), 3)
        XCTAssertNil(WindowCommand.Place.next.resolved(from: 3, in: [1, 2, 3]))
        XCTAssertEqual(WindowCommand.Place.previous.resolved(from: 3, in: [1, 2, 3]), 2)
        XCTAssertEqual(WindowCommand.Place.first.resolved(from: 3, in: [1, 2, 3]), 1)
        XCTAssertNil(WindowCommand.Place.number(7).resolved(from: 3, in: [1, 2, 3]))
    }
}
#endif
