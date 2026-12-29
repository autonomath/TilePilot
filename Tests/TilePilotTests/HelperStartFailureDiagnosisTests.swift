#if canImport(XCTest)
import XCTest
@testable import TilePilot

/// Abort lines below are copied from the bundled yabai 7.1.25 binary.
final class HelperStartFailureDiagnosisTests: XCTestCase {
    func testRecognizesYabaiAccessibilityAbort() {
        let failure = HelperStartFailureDiagnosis.failure(
            for: .yabai,
            errorLog: "yabai: could not access accessibility features! abort..\n"
        )
        XCTAssertEqual(failure, HelperStartFailure(helper: .yabai, reason: .accessibilityNotAllowed))
    }

    func testRecognizesYabaiSeparateSpacesAbort() {
        let failure = HelperStartFailureDiagnosis.failure(
            for: .yabai,
            errorLog: "yabai: 'display has separate spaces' is disabled! abort..\n"
        )
        XCTAssertEqual(failure?.reason, .separateSpacesOff)
    }

    func testNewestAbortLineWins() {
        let log = """
        yabai: could not access accessibility features! abort..
        yabai: 'display has separate spaces' is disabled! abort..
        """
        XCTAssertEqual(HelperStartFailureDiagnosis.failure(for: .yabai, errorLog: log)?.reason, .separateSpacesOff)
    }

    func testIgnoresUnrelatedOutput() {
        XCTAssertNil(HelperStartFailureDiagnosis.failure(for: .yabai, errorLog: "yabai: config file not found\n"))
        XCTAssertNil(HelperStartFailureDiagnosis.failure(for: .yabai, errorLog: ""))
    }

    func testAdviceAsksForASecondStart() {
        let advice = HelperStartFailureDiagnosis.advice(for: [
            HelperStartFailure(helper: .yabai, reason: .accessibilityNotAllowed),
        ])
        XCTAssertEqual(advice?.problem, "macOS has not allowed yabai in Accessibility yet.")
        XCTAssertTrue(advice?.fix.hasSuffix("Then click Start Tiling again.") == true)
    }

    func testNoAdviceWithoutFailures() {
        XCTAssertNil(HelperStartFailureDiagnosis.advice(for: []))
    }
}
#endif
