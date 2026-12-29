#if canImport(XCTest)
import XCTest
@testable import TilePilot

final class RecentWindowTilerInventoryPolicyTests: XCTestCase {
    func testTooltipsAndDialogsAreExcluded() {
        XCTAssertFalse(RecentWindowTilerInventoryPolicy.supportsRole(role: "AXHelpTag", subrole: ""))
        XCTAssertFalse(RecentWindowTilerInventoryPolicy.supportsRole(role: "AXWindow", subrole: "AXDialog"))
    }

    func testStandardAndMissingWindowMetadataRemainEligible() {
        XCTAssertTrue(RecentWindowTilerInventoryPolicy.supportsRole(role: "AXWindow", subrole: "AXStandardWindow"))
        XCTAssertTrue(RecentWindowTilerInventoryPolicy.supportsRole(role: "AXWindow", subrole: ""))
        XCTAssertTrue(RecentWindowTilerInventoryPolicy.supportsRole(role: "", subrole: ""))
    }
}
#endif
