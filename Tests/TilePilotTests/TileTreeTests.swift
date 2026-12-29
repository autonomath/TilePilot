import XCTest
@testable import TilePilot

final class TileTreeTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 30, width: 1600, height: 970)

    /// What yabai makes of the steps, as area_make_pair in view.c does it.
    private func result(of steps: [TileTree.Step], gap: CGFloat, on room: CGRect) -> [Int: CGRect] {
        var tiles: [Int: CGRect] = [:]
        func divide(_ length: CGFloat, _ share: CGFloat) -> (first: CGFloat, start: CGFloat, second: CGFloat) {
            let share = min(max(share, 0.1), 0.9)
            let first = (length - gap) * share
            return (first.rounded(.down), (first + 0.5).rounded(.down) + gap, ((length - gap) * (1 - share)).rounded(.down))
        }
        for step in steps {
            switch step.place {
            case .anywhere: tiles[step.window] = room
            case .onTop(let neighbor): tiles[step.window] = tiles[neighbor]
            case .right(let neighbor, let share):
                let tile = tiles[neighbor]!, parts = divide(tile.width, share)
                tiles[neighbor]!.size.width = parts.first
                tiles[step.window] = CGRect(x: tile.minX + parts.start, y: tile.minY, width: parts.second, height: tile.height)
            case .below(let neighbor, let share):
                let tile = tiles[neighbor]!, parts = divide(tile.height, share)
                tiles[neighbor]!.size.height = parts.first
                tiles[step.window] = CGRect(x: tile.minX, y: tile.minY + parts.start, width: tile.width, height: parts.second)
            }
        }
        return tiles
    }

    /// Checks that these windows get the tiles `tiles`, which are their frames unless they don't fit.
    private func assertRestores(
        _ windows: [(id: Int, frame: CGRect)], tiles: [Int: CGRect] = [:], gap: CGFloat = 0, on room: CGRect? = nil, line: UInt = #line
    ) throws {
        let steps = try XCTUnwrap(TileTree(windows, room: TileRoom(area: room ?? screen, gap: gap)), line: line).steps
        XCTAssertEqual(Set(steps.map(\.window)), Set(windows.map(\.id)), line: line)
        let restored = result(of: steps, gap: gap, on: room ?? screen)
        for (id, frame) in windows {
            let tile = try XCTUnwrap(restored[id], line: line)
            XCTAssertTrue(WindowControl.isClose(tile, tiles[id] ?? frame, tolerance: 3), "\(id): \(tile) for \(tiles[id] ?? frame)", line: line)
        }
    }

    func testOneWindowHasTheDesktopToItself() {
        XCTAssertEqual(TileTree([(7, screen)], room: nil)?.steps, [.init(window: 7, place: .anywhere)])
        XCTAssertNil(TileTree([], room: nil))
    }

    func testUnevenColumnsAndRowsComeBack() throws {
        let windows = [
            (1, CGRect(x: 0, y: 30, width: 1000, height: 970)),
            (2, CGRect(x: 1000, y: 30, width: 600, height: 300)),
            (3, CGRect(x: 1000, y: 330, width: 600, height: 670)),
        ]
        try assertRestores(windows)
        try assertRestores(windows.reversed())
    }

    func testGapsAndPadding() throws {
        for gap in [CGFloat(10), 80] {
            let room = CGRect(x: 12, y: 42, width: 1576, height: 946)
            let left = ((room.width - gap) * 0.4).rounded(), top = ((room.height - gap) * 0.7).rounded()
            try assertRestores([
                (1, CGRect(x: 12, y: 42, width: left, height: 946)),
                (2, CGRect(x: 12 + left + gap, y: 42, width: 1576 - left - gap, height: top)),
                (3, CGRect(x: 12 + left + gap, y: 42 + top + gap, width: 1576 - left - gap, height: 946 - top - gap)),
            ], gap: gap, on: room)
        }
    }

    /// Every layout that Tile All makes can be made again.
    func testBalancedLayoutsComeBack() throws {
        let room = CGRect(x: 0, y: 0, width: 3200, height: 1770)
        for count in 1...16 {
            try assertRestores(TileJoinOrder.tiles(count: count, in: room.size).enumerated().map { ($0.offset + 1, $0.element) }, on: room)
        }
    }

    /// Windows on one tile share its corner, and each app decides how much of it to fill. The one in
    /// front ends up on top.
    func testStackedWindows() {
        let left = CGRect(x: 0, y: 30, width: 800, height: 970), right = CGRect(x: 800, y: 30, width: 800, height: 970)
        let terminal = CGRect(x: 800, y: 30, width: 791, height: 951)
        XCTAssertEqual(TileTree([(1, right), (2, left), (3, terminal)], room: TileRoom(area: screen))?.steps, [
            .init(window: 2, place: .anywhere),
            .init(window: 3, place: .right(of: 2, share: 0.5)),
            .init(window: 1, place: .onTop(of: 3)),
        ])
    }

    /// System Settings keeps its width, whatever its tile. Undoing again and again must not let its
    /// neighbor grow.
    func testWindowsSmallerThanTheirTiles() throws {
        let left = CGRect(x: 0, y: 30, width: 800, height: 970), right = CGRect(x: 800, y: 30, width: 800, height: 970)
        try assertRestores([(1, left), (2, CGRect(x: 800, y: 30, width: 500, height: 600))], tiles: [2: right])
        try assertRestores([(1, CGRect(x: 0, y: 30, width: 500, height: 600)), (2, right)], tiles: [1: left])
    }

    /// Some apps don't let a window get as small as its tile, so it reaches over its neighbor or the
    /// edge of the display.
    func testWindowsLargerThanTheirTiles() throws {
        let left = CGRect(x: 0, y: 30, width: 800, height: 970), right = CGRect(x: 800, y: 30, width: 800, height: 970)
        try assertRestores([(1, CGRect(x: 0, y: 30, width: 1100, height: 970)), (2, right)], tiles: [1: left])
        try assertRestores([(1, left), (2, CGRect(x: 800, y: 30, width: 1100, height: 970))], tiles: [2: right])
    }

    /// Two rows, or two columns. Only the sizes tell.
    func testSizesDecideWhereCornersDoNot() throws {
        try assertRestores([
            (1, CGRect(x: 0, y: 30, width: 800, height: 400)),
            (2, CGRect(x: 800, y: 30, width: 800, height: 400)),
            (3, CGRect(x: 0, y: 430, width: 1600, height: 570)),
        ])
        try assertRestores([
            (1, CGRect(x: 0, y: 30, width: 800, height: 400)),
            (2, CGRect(x: 800, y: 30, width: 800, height: 970)),
            (3, CGRect(x: 0, y: 430, width: 800, height: 570)),
        ])
    }

    func testScatteredWindowsHaveNoTiles() {
        XCTAssertNil(TileTree([
            (1, CGRect(x: 100, y: 200, width: 600, height: 400)),
            (2, CGRect(x: 400, y: 100, width: 600, height: 400)),
        ], room: nil))
    }

    /// The neighbors take the room of a window that is gone, and everything else keeps its size.
    func testTilesWithoutAWindowThatIsGone() throws {
        let tree = try XCTUnwrap(TileTree([
            (1, CGRect(x: 0, y: 30, width: 1000, height: 970)),
            (2, CGRect(x: 1000, y: 30, width: 600, height: 300)),
            (3, CGRect(x: 1000, y: 330, width: 600, height: 670)),
        ], room: TileRoom(area: screen)))
        func tiles(_ ids: Set<Int>) throws -> [Int: CGRect] { result(of: try XCTUnwrap(tree.keeping(ids)).steps, gap: 0, on: screen) }
        XCTAssertEqual(try tiles([1, 3]), [1: CGRect(x: 0, y: 30, width: 1000, height: 970), 3: CGRect(x: 1000, y: 30, width: 600, height: 970)])
        XCTAssertEqual(try tiles([2, 3]), [2: CGRect(x: 0, y: 30, width: 1600, height: 300), 3: CGRect(x: 0, y: 330, width: 1600, height: 670)])
        XCTAssertEqual(try tiles([2]), [2: screen])
        XCTAssertNil(tree.keeping([]))
        XCTAssertEqual(tree.keeping([1, 2, 3]), tree)
    }

    /// With yabai's padding switched off for a desktop, its tiles begin elsewhere than the settings say.
    func testRoomThatDoesNotFitTheTiles() throws {
        let windows = [(1, CGRect(x: 0, y: 30, width: 1000, height: 970)), (2, CGRect(x: 1000, y: 30, width: 600, height: 970))]
        XCTAssertEqual(TileTree(windows, room: TileRoom(area: screen.insetBy(dx: 40, dy: 40)))?.steps, TileTree(windows, room: nil)?.steps)
    }
}
