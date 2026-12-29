#if canImport(XCTest)
import XCTest
@testable import TilePilot

final class YabaiRuleTests: XCTestCase {
    private func rule(app: String = "", title: String = "", manage: String, oneShot: Bool = false, grid: String = "0:0:0:0:0:0", flags: String) -> String {
        """
        {
        	"index":0, "label":"", "app":"\(app)", "title":"\(title)", "role":"", "subrole":"", "display":0, "space":0,
        	"follow_space":false, "opacity":0.0000, "manage":\(manage), "sticky":null, "mouse_follows_focus":null, "sub-layer":"",
        	"native-fullscreen":null, "grid":"\(grid)", "scratchpad":"", "one-shot":\(oneShot), "flags":"\(flags)"
        }
        """
    }

    func testRepeatsOnlyWhatRulesSayAboutTiling() {
        let rules = YabaiRule.list(from: "[" + [
            rule(app: #"System\\ Settings"#, manage: "false", grid: "4:4:1:1:2:2", flags: "0x00000001"),
            rule(app: "Notes", title: "^Quick", manage: "true", flags: "0x00000023"),
            rule(app: "Mail", manage: "null", flags: "0x00020001"),
            rule(app: "Safari", manage: "false", oneShot: true, flags: "0x00000101"),
            rule(app: ".*", manage: "false", flags: "0x00000001"),
        ].joined(separator: ",") + "]")
        XCTAssertEqual(rules.count, 5)
        // In their own order, because the last rule that matches a window decides.
        XCTAssertEqual(rules.compactMap(\.tilingArguments), [
            [#"app=System\ Settings"#, "manage=off"],
            ["app=Notes", "title!=^Quick", "manage=on"],
            ["app=.*", "manage=off"],
        ])
    }

    func testNoRulesAndNoAnswerMeanNothingToDo() {
        XCTAssertEqual(YabaiRule.list(from: "[]"), [])
        XCTAssertEqual(YabaiRule.list(from: "yabai-msg: failed to connect to socket.."), [])
    }
}
#endif
