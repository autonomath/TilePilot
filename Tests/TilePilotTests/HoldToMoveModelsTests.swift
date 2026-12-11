#if canImport(XCTest)
import CoreGraphics
import XCTest
@testable import TilePilot

final class HoldToMoveModelsTests: XCTestCase {
    func testKeysMustMatchExactly() {
        let settings = HoldToMoveSettings.default
        XCTAssertEqual(settings.mode(for: .maskSecondaryFn), .move)
        XCTAssertEqual(settings.mode(for: .maskShift), .resize)
        XCTAssertNil(settings.mode(for: [.maskSecondaryFn, .maskShift]))
        XCTAssertNil(settings.mode(for: [.maskSecondaryFn, .maskCommand]))
        XCTAssertNil(settings.mode(for: []))
    }

    func testCapsLockAndKeypadFlagsDoNotCount() {
        XCTAssertEqual(HoldToMoveSettings.default.mode(for: [.maskSecondaryFn, .maskAlphaShift, .maskNumericPad]), .move)
    }

    func testNoKeysOrOffNeverMatches() {
        var settings = HoldToMoveSettings(
            enabled: true,
            moveKeys: [],
            resizeKeys: [.option, .control],
            bringsWindowToFront: true,
            startThreshold: 4
        )
        XCTAssertNil(settings.mode(for: []))
        XCTAssertEqual(settings.mode(for: [.maskControl, .maskAlternate]), .resize)
        settings.enabled = false
        XCTAssertNil(settings.mode(for: [.maskControl, .maskAlternate]))
    }

    func testResizeGrabsTheBottomRightCornerUnlessItStartsInTheLeftOrTopThird() {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        XCTAssertEqual(HoldToMoveResizeCorner(pointer: CGPoint(x: 120, y: 120), in: frame), HoldToMoveResizeCorner(left: false, top: false))
        XCTAssertEqual(HoldToMoveResizeCorner(pointer: CGPoint(x: 90, y: 90), in: frame), HoldToMoveResizeCorner(left: true, top: true))
        XCTAssertEqual(HoldToMoveResizeCorner(pointer: CGPoint(x: 90, y: 250), in: frame), HoldToMoveResizeCorner(left: true, top: false))
        XCTAssertEqual(HoldToMoveResizeCorner(pointer: CGPoint(x: 250, y: 90), in: frame), HoldToMoveResizeCorner(left: false, top: true))
    }

    func testResizingFromALeftCornerKeepsTheRightEdgeAndTheMinimumWidth() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 300)
        let corner = HoldToMoveResizeCorner(left: true, top: false)
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, corner: corner, by: CGVector(dx: -50, dy: 30)),
            CGRect(x: 50, y: 100, width: 450, height: 330)
        )
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, corner: corner, by: CGVector(dx: 1000, dy: 0)),
            CGRect(x: 340, y: 100, width: 160, height: 300)
        )
    }

    func testARefusedSizeKeepsTheOppositeCorner() {
        let requested = CGRect(x: 300, y: 50, width: 200, height: 400)
        let origin = HoldToMovePlanner.origin(
            forAcceptedSize: CGSize(width: 260, height: 400),
            requested: requested,
            corner: HoldToMoveResizeCorner(left: true, top: true)
        )
        XCTAssertEqual(origin, CGPoint(x: 240, y: 50))
    }

    func testSavedSettingsMissingFieldsUseDefaults() throws {
        let decoded = try JSONDecoder().decode(HoldToMoveSettings.self, from: Data(#"{"moveKeys":["option","control"]}"#.utf8))
        XCTAssertEqual(decoded.moveKeys, [.control, .option])
        XCTAssertEqual(decoded.resizeKeys, HoldToMoveSettings.default.resizeKeys)
        XCTAssertEqual(decoded.startThreshold, HoldToMoveSettings.default.startThreshold)
        XCTAssertTrue(decoded.enabled)
        XCTAssertTrue(decoded.bringsWindowToFront)
    }

    func testSavedThresholdOutsideTheRangeIsBroughtBack() throws {
        let tooFar = try JSONDecoder().decode(HoldToMoveSettings.self, from: Data(#"{"startThreshold":900}"#.utf8))
        let negative = try JSONDecoder().decode(HoldToMoveSettings.self, from: Data(#"{"startThreshold":-5}"#.utf8))
        XCTAssertEqual(tooFar.startThreshold, 200)
        XCTAssertEqual(negative.startThreshold, 0)
    }
}
#endif
