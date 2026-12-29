import XCTest
@testable import TilePilot

final class WindowArrangementTests: XCTestCase {
    private func space(_ index: Int, layout: String = "float", display: Int = 1) -> SpaceState {
        SpaceState(
            index: index, label: nil, displayId: display, focused: index == 1, visible: index != 2, layout: layout,
            windowCount: 0, source: .live, macOSID: UInt64(index * 100)
        )
    }

    private func window(
        _ id: Int, on space: Int = 1, at frame: CGRect = CGRect(x: 10, y: 40, width: 500, height: 400),
        floating: Bool = true, minimized: Bool = false, hidden: Bool = false, order: Int? = nil
    ) -> WindowState {
        WindowState(
            id: id, pid: 1, app: "Notes", space: space, display: 1, frameX: frame.minX, frameY: frame.minY, frameW: frame.width,
            frameH: frame.height, floating: floating, hasAXReference: true, canMove: true, canResize: true, title: "", focused: false,
            isVisible: !minimized, isMinimized: minimized, isHidden: hidden, hasWindowServerMatch: true, windowServerOrderIndex: order, source: .live
        )
    }

    private let displays = [1, 2].map {
        DisplayState(id: $0, name: "", frameX: Double($0) * 1000, frameY: 0, frameW: 1000, frameH: 800, focused: false, windowCount: 0, source: .live)
    }

    private func state(_ windows: [WindowState], layout: String = "float") -> LiveStateService.State {
        .init(displays: displays, spaces: [space(1, layout: layout), space(2), space(3, display: 2)], windows: windows)
    }

    private func arrangement(_ before: LiveStateService.State, surroundings: WindowArrangement.Surroundings = .init()) throws -> WindowArrangement {
        try XCTUnwrap(WindowArrangement("Floating Grid", desktop: 1, in: before, surroundings: surroundings))
    }

    func testNothingToUndoWhenNothingChanged() throws {
        let before = state([window(1, order: 0), window(2, order: 1)])
        XCTAssertEqual(try arrangement(before).display, CGRect(x: 1000, y: 0, width: 1000, height: 800))
        XCTAssertTrue(try arrangement(before).matches(before, surroundings: .init()))
        // Opening and closing windows is none of an arrangement's business.
        XCTAssertTrue(try arrangement(before).matches(state([window(1, order: 1), window(3, order: 0)]), surroundings: .init()))
    }

    func testMovedTiledAndActivatedDesktopsDiffer() throws {
        let before = try arrangement(state([window(1)]))
        XCTAssertFalse(before.matches(state([window(1, at: CGRect(x: 14, y: 40, width: 500, height: 400))]), surroundings: .init()))
        XCTAssertFalse(before.matches(state([window(1, floating: false)], layout: "bsp"), surroundings: .init()))
        XCTAssertFalse(before.matches(state([window(1)]), surroundings: .init(workSetID: UUID())))
    }

    /// On a floating desktop, yabai's note that a window doesn't float means nothing.
    func testWindowsAreTiledOnlyOnTiledDesktops() throws {
        XCTAssertEqual(try arrangement(state([window(1, floating: false)])).windows.map(\.isTiled), [false])
        XCTAssertEqual(try arrangement(state([window(1, floating: false), window(2)], layout: "bsp")).windows.map(\.isTiled), [true, false])
    }

    func testWindowsComeFrontToBackWithoutHiddenOnes() throws {
        let before = state([window(1, order: 5), window(2, order: 0), window(3, hidden: true), window(4, minimized: true)])
        XCTAssertEqual(try arrangement(before).windows.map(\.id), [2, 1, 4])
    }

    /// The picker takes windows from the other display and out of the Dock. Those go back.
    func testFetchedWindowsGoBack() throws {
        var before = try arrangement(state([window(1), window(2, on: 3), window(3, minimized: true), window(4, on: 2)]))
        let after = state([window(1), window(2), window(3), window(4, on: 2)])
        before.noteFetched(after)
        XCTAssertEqual(before.fetched, [2, 3])
        XCTAssertEqual(before.windows(in: after).map(\.was.id), [1, 2, 3])
        XCTAssertFalse(before.matches(after, surroundings: .init()))
    }

    /// A window that was fetched and that someone has sent on since then stays there.
    func testFetchedWindowsThatMovedOnStay() throws {
        var before = try arrangement(state([window(1, on: 2), window(2, minimized: true), window(3)]))
        before.noteFetched(state([window(1), window(2), window(3)]))
        XCTAssertEqual(before.fetched, [1, 2])
        XCTAssertEqual(before.windows(in: state([window(1, on: 3), window(2, on: 3), window(3)])).map(\.was.id), [3])
    }

    /// Which window covers which is part of an arrangement. Which of two side by side is in front isn't.
    func testOrderCountsOnlyWhereWindowsOverlap() throws {
        let left = CGRect(x: 0, y: 40, width: 400, height: 400), right = CGRect(x: 400, y: 40, width: 400, height: 400)
        let overlapping = state([window(1, order: 0), window(2, order: 1)])
        XCTAssertFalse(try arrangement(overlapping).matches(state([window(1, order: 1), window(2, order: 0)]), surroundings: .init()))
        let sideBySide = state([window(1, at: left, order: 0), window(2, at: right, order: 1)])
        XCTAssertTrue(try arrangement(sideBySide).matches(state([window(1, at: left, order: 1), window(2, at: right, order: 0)]), surroundings: .init()))
    }

    /// What someone did to a window since then isn't Undo's to take back.
    func testWindowsMovedOrMinimizedSinceStay() throws {
        var before = try arrangement(state([window(1), window(2), window(3, on: 2), window(4), window(5)]))
        before.noteFetched(state([window(1), window(2), window(3, on: 2), window(4), window(5)]))
        // 1 went to desktop 2, 2 is in the Dock, 3 came over from desktop 2, and 4 is hidden.
        let now = state([window(1, on: 2), window(2, minimized: true), window(3), window(4, hidden: true), window(5)])
        XCTAssertEqual(before.windows(in: now).map(\.was.id), [5])
        XCTAssertTrue(before.matches(now, surroundings: .init()))
    }

    /// Redo works from how it was before Undo, with the windows Undo sent away.
    func testRedoFetchesTheSameWindowsAgain() throws {
        var redo = try arrangement(state([window(1), window(2)]))
        redo.fetched = [2]
        XCTAssertEqual(redo.windows(in: state([window(1), window(2, on: 3)])).map(\.was.id), [1, 2])
    }

    /// Mission Control shows windows where they are not.
    func testNoArrangementFromDistortedFrames() {
        var before = state([window(1)])
        before.windowServerLooksTransformed = true
        XCTAssertNil(WindowArrangement("Floating Grid", desktop: 1, in: before, surroundings: .init()))
        XCTAssertNil(WindowArrangement("Floating Grid", desktop: 9, in: state([window(1)]), surroundings: .init()))
    }
}
