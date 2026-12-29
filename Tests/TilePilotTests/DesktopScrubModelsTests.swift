#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

final class DesktopScrubModelsTests: XCTestCase {
    func testLoadFromUserDefaultsFallsBackToDefaultSelectionWhenTooFewKeysProvided() {
        let loaded = DesktopScrubModifier.loadFromUserDefaults(rawValues: ["option"])

        XCTAssertEqual(loaded, DesktopScrubModifier.defaultSelection)
    }

    func testNormalizePreservesCanonicalModifierOrder() {
        let normalized = DesktopScrubModifier.normalize([.command, .shift, .option])

        XCTAssertEqual(normalized, [.shift, .option, .command])
    }

    func testFlagsHoldEveryModifier() {
        XCTAssertEqual(DesktopScrubModifier.flags(for: [.shift, .control, .option]), [.shift, .control, .option])
    }

    func testEveryCharacterKeyHasItsOwnKeyCode() {
        let keyCodes = DesktopScrubCharacterKey.allCases.compactMap(\.keyCode)

        XCTAssertEqual(Set(keyCodes).count, 36)
        XCTAssertNil(DesktopScrubCharacterKey.none.keyCode)
    }
}
#endif
