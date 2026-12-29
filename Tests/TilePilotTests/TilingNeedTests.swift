#if canImport(XCTest)
import XCTest
@testable import TilePilot

final class TilingNeedTests: XCTestCase {
    func testNothingTiledNeedsNoYabai() {
        XCTAssertFalse(TilingNeed().isNeeded)
        XCTAssertFalse(TilingNeed(desktopPreferences: [1: false, 2: false]).isNeeded)
    }

    func testEachWayOfTilingNeedsIt() {
        XCTAssertTrue(TilingNeed(desktopPreferences: [1: false, 2: true]).isNeeded)
        XCTAssertTrue(TilingNeed(hasTiledWorkSet: true).isNeeded)
        XCTAssertTrue(TilingNeed(usesFocusFeatures: true).isNeeded)
        XCTAssertTrue(TilingNeed(hasShortcutsForYabai: true).isNeeded)
        XCTAssertTrue(TilingNeed(config: YabaiConfigNeed(content: "yabai -m config focus_follows_mouse autoraise window_gap 5")).isNeeded)
        XCTAssertTrue(TilingNeed(config: YabaiConfigNeed(content: "yabai -m config layout bsp")).isNeeded)
    }

    func testADesktopTiledFromElsewhereCountsUntilItIsSwitchedOff() {
        XCTAssertTrue(TilingNeed(tiledDesktops: [3]).isNeeded)
        XCTAssertFalse(TilingNeed(desktopPreferences: [3: false], tiledDesktops: [3]).isNeeded)
    }

    func testATiledDesktopThatIsGoneNeedsNoYabai() {
        XCTAssertFalse(TilingNeed(desktopPreferences: [1: false, 3: true], desktops: [1, 2]).isNeeded)
        XCTAssertTrue(TilingNeed(desktopPreferences: [1: false, 3: true], desktops: [1, 2, 3]).isNeeded)
    }

    func testFloatingConfigWithRulesNeedsNoYabai() {
        let config = YabaiConfigNeed(content: """
        #!/usr/bin/env sh
        yabai -m signal --remove event=window_created label=auto_browser_relief 2>/dev/null || true
        # yabai -m config layout bsp
        yabai -m config layout float
        yabai -m config window_gap 5
        yabai -m rule --add label=tp_never_eufy app="eufy" manage=off
        """)
        XCTAssertEqual(config, YabaiConfigNeed())
    }

    func testTheLastDefaultLayoutWins() {
        XCTAssertFalse(YabaiConfigNeed(content: "yabai -m config layout bsp\nyabai -m config layout float").tilesDesktops)
        XCTAssertTrue(YabaiConfigNeed(content: "yabai -m config layout float\nyabai -m config layout stack").tilesDesktops)
    }

    func testOneTiledDesktopIsEnough() {
        XCTAssertTrue(YabaiConfigNeed(content: "yabai -m config --space 2 layout bsp\nyabai -m config layout float").tilesDesktops)
        XCTAssertTrue(YabaiConfigNeed(content: "yabai -m space 2 --layout bsp").tilesDesktops)
    }

    /// yabai's example config, with the layout changed.
    func testCommandsSpreadOverLinesCount() {
        let config = YabaiConfigNeed(content: """
        # global settings
        yabai -m config                                 \\
            external_bar                 off:40:0       \\
            layout                       bsp            \\
            window_gap                   06
        yabai -m rule --add app="^System Settings$" \\
            manage=off
        # a comment ends with its line \\
        yabai -m config window_shadow off
        """)
        XCTAssertTrue(config.tilesDesktops)
        XCTAssertFalse(config.hasOwnAutomation)
    }

    func testOwnAutomationKeepsYabai() {
        XCTAssertTrue(YabaiConfigNeed(content: "yabai -m signal --add event=window_focused action=true").hasOwnAutomation)
        XCTAssertTrue(YabaiConfigNeed(content: #"yabai -m rule --add app="Mail" space=3"#).hasOwnAutomation)
        XCTAssertTrue(YabaiConfigNeed(content: #"yabai -m rule --add app="Mail" manage=off grid=1:2:0:0:1:1"#).hasOwnAutomation)
        XCTAssertFalse(YabaiConfigNeed(content: #"yabai -m rule --add app="Mail" manage=off"#).hasOwnAutomation)
    }
}
#endif
