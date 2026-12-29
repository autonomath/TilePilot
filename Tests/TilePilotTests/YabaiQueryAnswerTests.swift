#if canImport(XCTest)
import Foundation
import XCTest
@testable import TilePilot

final class YabaiQueryAnswerTests: XCTestCase {
    private var state: LiveStateService.State {
        func window(_ id: Int, desktop: Int, focused: Bool = false) -> WindowState {
            WindowState(
                id: id, pid: 9, app: "Notes", space: desktop, display: desktop, frameX: 10, frameY: 20, frameW: 300, frameH: 200,
                floating: true, hasAXReference: true, canMove: true, canResize: false, title: "Say \"hi\"", role: "AXWindow",
                subrole: "AXStandardWindow", focused: focused, isVisible: true, isMinimized: false, isHidden: false,
                source: .live, lastUpdatedAt: .distantPast
            )
        }
        return .init(
            displays: [1, 2].map {
                DisplayState(id: $0, name: "D\($0)", frameX: 0, frameY: 0, frameW: 1440, frameH: 900, focused: $0 == 2,
                             windowCount: 1, source: .live, lastUpdatedAt: .distantPast, uuid: "U\($0)")
            },
            spaces: [1, 2].map {
                SpaceState(index: $0, label: nil, displayId: $0, focused: $0 == 2, visible: true, layout: "float",
                           windowCount: 1, source: .live, lastUpdatedAt: .distantPast)
            },
            windows: [window(101, desktop: 1), window(202, desktop: 2, focused: true)]
        )
    }

    private func answer(_ query: String) throws -> Any {
        let json = try XCTUnwrap(YabaiQueryAnswer.json(for: query.split(separator: " ").map(String.init), state: state), query)
        return try JSONSerialization.jsonObject(with: Data(json.utf8))
    }

    private func ids(_ query: String, _ key: String = "id") throws -> [Int] {
        try XCTUnwrap(answer(query) as? [[String: Any]], query).compactMap { $0[key] as? Int }
    }

    func testListsAnswerWithArrays() throws {
        XCTAssertEqual(try ids("--windows"), [101, 202])
        XCTAssertEqual(try ids("--windows --space"), [202])
        XCTAssertEqual(try ids("--windows --space 1"), [101])
        XCTAssertEqual(try ids("--windows id,app --display 1"), [101])
        XCTAssertEqual(try ids("--spaces", "index"), [1, 2])
        XCTAssertEqual(try ids("--spaces --display 1", "index"), [1])
        XCTAssertEqual(try ids("--displays", "index"), [1, 2])
    }

    func testSingleItemsAnswerWithObjects() throws {
        let window = try XCTUnwrap(answer("--windows --window 101") as? [String: Any])
        XCTAssertEqual(window["title"] as? String, "Say \"hi\"")
        XCTAssertEqual(window["is-floating"] as? Bool, true)
        XCTAssertEqual(window["can-resize"] as? Bool, false)
        XCTAssertEqual((window["frame"] as? [String: Double])?["w"], 300)
        XCTAssertEqual(try XCTUnwrap(answer("--windows --window") as? [String: Any])["id"] as? Int, 202)

        let space = try XCTUnwrap(answer("--spaces --space") as? [String: Any])
        XCTAssertEqual(space["index"] as? Int, 2)
        XCTAssertEqual(space["windows"] as? [Int], [202])
        XCTAssertEqual(space["type"] as? String, "float")
        // Scripts compare these with false, and a missing one is neither.
        XCTAssertEqual(space["is-native-fullscreen"] as? Bool, false)
        XCTAssertEqual(window["is-sticky"] as? Bool, false)
        XCTAssertEqual(try XCTUnwrap(answer("--displays --display 1") as? [String: Any])["uuid"] as? String, "U1")
    }

    func testAWindowPickedForTilingNoLongerFloats() throws {
        let json = try XCTUnwrap(YabaiQueryAnswer.json(for: ["--windows"], state: state, marked: [202]))
        let windows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        XCTAssertEqual(windows.map { $0["is-floating"] as? Bool }, [true, false])
    }

    func testRefusesWhatDoesNotExist() {
        for query in ["--windows --window 7", "--spaces --space 7", "--displays --display 7", "--spaces --space web", "--rules", ""] {
            XCTAssertNil(YabaiQueryAnswer.json(for: query.split(separator: " ").map(String.init), state: state), query)
        }
    }
}
#endif
