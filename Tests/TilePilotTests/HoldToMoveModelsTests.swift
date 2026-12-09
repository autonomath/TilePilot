#if canImport(XCTest)
import CoreGraphics
import XCTest
@testable import TilePilot

final class HoldToMoveModelsTests: XCTestCase {
    func testKeysMustMatchExactly() {
        let settings = HoldToMoveSettings.default
        XCTAssertEqual(settings.mode(for: .maskSecondaryFn), .move)
        XCTAssertEqual(settings.mode(for: [.maskSecondaryFn, .maskShift]), .resize)
        XCTAssertNil(settings.mode(for: [.maskSecondaryFn, .maskCommand]))
        XCTAssertNil(settings.mode(for: []))
    }

    func testCapsLockAndKeypadFlagsDoNotCount() {
        XCTAssertEqual(HoldToMoveSettings.default.mode(for: [.maskSecondaryFn, .maskAlphaShift, .maskNumericPad]), .move)
    }

    func testNoKeysOrOffNeverMatches() {
        var settings = HoldToMoveSettings(enabled: true, moveKeys: [], resizeKeys: [.option, .control], bringsWindowToFront: true)
        XCTAssertNil(settings.mode(for: []))
        XCTAssertEqual(settings.mode(for: [.maskControl, .maskAlternate]), .resize)
        settings.enabled = false
        XCTAssertNil(settings.mode(for: [.maskControl, .maskAlternate]))
    }

    func testResizeGrabsTheNearestEdgeOrCorner() {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        XCTAssertEqual(HoldToMoveResizeEdges(pointer: CGPoint(x: 10, y: 10), in: frame), HoldToMoveResizeEdges(left: true, top: true))
        XCTAssertEqual(HoldToMoveResizeEdges(pointer: CGPoint(x: 150, y: 290), in: frame), HoldToMoveResizeEdges(bottom: true))
        XCTAssertEqual(HoldToMoveResizeEdges(pointer: CGPoint(x: 290, y: 150), in: frame), HoldToMoveResizeEdges(right: true))
        XCTAssertEqual(HoldToMoveResizeEdges(pointer: CGPoint(x: 150, y: 150), in: frame), HoldToMoveResizeEdges(right: true, bottom: true))
    }

    func testResizingFromTheLeftKeepsTheRightEdgeAndTheMinimumWidth() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 300)
        let edges = HoldToMoveResizeEdges(left: true)
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, edges: edges, by: CGVector(dx: -50, dy: 30)),
            CGRect(x: 50, y: 100, width: 450, height: 300)
        )
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, edges: edges, by: CGVector(dx: 1000, dy: 0)),
            CGRect(x: 340, y: 100, width: 160, height: 300)
        )
    }

    func testARefusedSizeKeepsTheEdgesThatWerentGrabbed() {
        let requested = CGRect(x: 300, y: 50, width: 200, height: 400)
        let origin = HoldToMovePlanner.origin(
            forAcceptedSize: CGSize(width: 260, height: 400),
            requested: requested,
            edges: HoldToMoveResizeEdges(left: true, top: true)
        )
        XCTAssertEqual(origin, CGPoint(x: 240, y: 50))
    }

    func testSavedSettingsMissingFieldsUseDefaults() throws {
        let decoded = try JSONDecoder().decode(HoldToMoveSettings.self, from: Data(#"{"moveKeys":["option","control"]}"#.utf8))
        XCTAssertEqual(decoded.moveKeys, [.control, .option])
        XCTAssertEqual(decoded.resizeKeys, HoldToMoveSettings.default.resizeKeys)
        XCTAssertTrue(decoded.enabled)
        XCTAssertTrue(decoded.bringsWindowToFront)
    }
}
#endif
