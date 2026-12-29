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

    func testStartingNearASideGrabsItSoItCanShrink() {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        XCTAssertEqual(HoldToMoveResizeSides(pointer: CGPoint(x: 380, y: 200), in: frame), HoldToMoveResizeSides(left: false, top: nil))
        XCTAssertEqual(HoldToMoveResizeSides(pointer: CGPoint(x: 20, y: 20), in: frame), HoldToMoveResizeSides(left: true, top: true))
        XCTAssertEqual(HoldToMoveResizeSides(pointer: CGPoint(x: 200, y: 200), in: frame), HoldToMoveResizeSides(left: nil, top: nil))

        var nearRight = HoldToMoveResizeSides(pointer: CGPoint(x: 380, y: 200), in: frame)
        nearRight.decide(from: CGVector(dx: -60, dy: 0))
        XCTAssertEqual(nearRight.left, false)
    }

    func testFromTheMiddleEachAxisFollowsTheFirstClearMovementAlongIt() {
        var sides = HoldToMoveResizeSides()
        sides.decide(from: CGVector(dx: 12, dy: -3))
        XCTAssertEqual(sides, HoldToMoveResizeSides(left: false, top: nil))
        sides.decide(from: CGVector(dx: -40, dy: 9))
        XCTAssertEqual(sides, HoldToMoveResizeSides(left: false, top: false))

        var upAndLeft = HoldToMoveResizeSides()
        upAndLeft.decide(from: CGVector(dx: -9, dy: -9))
        XCTAssertEqual(upAndLeft, HoldToMoveResizeSides(left: true, top: true))
    }

    func testMovingBackShrinksThePulledSideDownToTheMinimumWidth() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 300)
        let sides = HoldToMoveResizeSides(left: false, top: nil)
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, sides: sides, by: CGVector(dx: -50, dy: 30)),
            CGRect(x: 100, y: 100, width: 350, height: 300)
        )
        XCTAssertEqual(
            HoldToMovePlanner.resizedFrame(start, sides: sides, by: CGVector(dx: -1000, dy: 0)),
            CGRect(x: 100, y: 100, width: 160, height: 300)
        )
    }

    func testARefusedSizeKeepsTheOppositeCorner() {
        let requested = CGRect(x: 300, y: 50, width: 200, height: 400)
        let origin = HoldToMovePlanner.origin(
            forAcceptedSize: CGSize(width: 260, height: 400),
            requested: requested,
            sides: HoldToMoveResizeSides(left: true, top: true)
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
