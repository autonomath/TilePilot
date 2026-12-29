import XCTest
@testable import TilePilot

final class YabaiSettingTests: XCTestCase {
    func testAutoBalanceComesBackInWordsYabaiAccepts() {
        XCTAssertEqual(YabaiSetting.input("auto_balance", from: "horizontal\n"), "x-axis")
        XCTAssertEqual(YabaiSetting.input("auto_balance", from: "vertical\n"), "y-axis")
        XCTAssertEqual(YabaiSetting.input("auto_balance", from: "on\n"), "on")
        XCTAssertEqual(YabaiSetting.input("split_type", from: "vertical\n"), "vertical")
        XCTAssertEqual(YabaiSetting.input("window_placement", from: ""), "")
    }
}
