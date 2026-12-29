import XCTest
@testable import TilePilot

final class TileJoinOrderTests: XCTestCase {
    private let wide = CGSize(width: 3840, height: 2130)

    func testFourWindowsFillTheCorners() {
        XCTAssertEqual(TileJoinOrder.places(count: 4, in: wide), [0, 1, 2, 3])
    }

    /// Two rows of four. yabai puts the fifth window next to the first, so that is the second one's turn.
    func testEightWindowsReadAlongTheRows() {
        let places = TileJoinOrder.places(count: 8, in: wide)
        XCTAssertEqual(places, [0, 2, 4, 6, 1, 5, 3, 7])
        XCTAssertEqual(TileJoinOrder.joining(Array("ABCDEFGH"), focused: nil, in: wide), Array("ACEGBFDH"))
    }

    func testPortraitDisplaySplitsTopAndBottomFirst() {
        XCTAssertEqual(TileJoinOrder.places(count: 2, in: CGSize(width: 1000, height: 2000)), [0, 1])
        XCTAssertEqual(TileJoinOrder.places(count: 3, in: CGSize(width: 1000, height: 2100)), [0, 2, 1])
    }

    /// Retiling a tidy desktop leaves every window where it is.
    func testReadingOrderOfTheResultIsTheOrderAskedFor() {
        for count in 1...24 {
            let layout = TileJoinOrder.layout(count: count, in: wide)
            let placed = zip(TileJoinOrder.places(count: count, in: wide), layout).sorted { $0.0 < $1.0 }.map(\.1)
            for (one, next) in zip(placed, placed.dropFirst()) {
                XCTAssertTrue(next.minY > one.minY + 8 || (abs(next.minY - one.minY) <= 8 && next.minX > one.minX), "\(count) windows")
            }
        }
    }

    /// Eight and sixteen windows come out the same size, and tiles never overlap or leave room.
    func testTilesAreEven() {
        for count in 1...24 {
            let areas = TileJoinOrder.layout(count: count, in: wide).map { $0.width * $0.height }
            XCTAssertEqual(areas.reduce(0, +), wide.width * wide.height, accuracy: 1)
            if count <= 16 { XCTAssertLessThan(areas.max()! / areas.min()!, 2.7, "\(count) windows") }
            if [2, 4, 8, 16].contains(count) { XCTAssertEqual(areas.max()!, areas.min()!, accuracy: 1) }
        }
    }

    func testEveryWindowGetsOnePlace() {
        for count in 0...40 {
            XCTAssertEqual(TileJoinOrder.places(count: count, in: wide).sorted(), Array(0..<count))
        }
    }

    private func result(of joined: [Character], swaps: [(Character, Character)]) -> [Character] {
        var tiles = joined
        for (turn, place) in TileJoinOrder.places(count: joined.count, in: wide).enumerated() { tiles[place] = joined[turn] }
        for (one, other) in swaps { tiles.swapAt(tiles.firstIndex(of: one)!, tiles.firstIndex(of: other)!) }
        return tiles
    }

    /// The focused window joins last, and one swap puts it where it belongs.
    func testFocusedWindowJoinsLast() {
        let windows = Array("ABCDEFGHIJK")
        XCTAssertTrue(TileJoinOrder.swaps(joined: TileJoinOrder.joining(windows, focused: nil, in: wide), wanted: windows, in: wide).isEmpty)
        for focused in windows {
            let joining = TileJoinOrder.joining(windows, focused: focused, in: wide)
            XCTAssertEqual(joining.last, focused)
            let swaps = TileJoinOrder.swaps(joined: joining, wanted: windows, in: wide)
            XCTAssertLessThanOrEqual(swaps.count, 1)
            XCTAssertEqual(result(of: joining, swaps: swaps), windows)
        }
    }

    /// yabai has no hold of some windows. Without them, every window after them lands one turn early.
    func testWindowThatDidNotJoinLeavesTheOthersInOrder() {
        let windows = Array("ABCDEFGHIJKL")
        for missing in windows {
            let joined = TileJoinOrder.joining(windows, focused: "C", in: wide).filter { $0 != missing }
            let wanted = windows.filter { $0 != missing }
            XCTAssertEqual(result(of: joined, swaps: TileJoinOrder.swaps(joined: joined, wanted: wanted, in: wide)), wanted)
        }
        XCTAssertTrue(TileJoinOrder.swaps(joined: [Character](), wanted: [], in: wide).isEmpty)
    }
}
