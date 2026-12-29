#if canImport(XCTest)
import XCTest
@testable import TilePilot

final class ManagedShortcutMigrationTests: XCTestCase {
    func testReplacesOnlyMarkedScriptLines() {
        let grid = #"/usr/bin/open -g "tilepilot://feature/screen.grid-floating""#
        let body = """
        # Release default shortcuts:
        # TILEPILOT_FEATURE screen.grid-floating
        ctrl + shift + alt - p : ~/.config/yabai/scripts/grid-tiling-floating.sh
        # TILEPILOT_FEATURE screen.balance-current-desktop
        shift + cmd - o : yabai -m space --balance
        # TILEPILOT_FEATURE screen.unknown
        alt - x : ~/.config/yabai/scripts/unknown.sh
        alt - y : ~/.config/yabai/scripts/mine.sh
        """
        XCTAssertEqual(
            ManagedShortcutMigration.replacingScripts(in: body, commands: [
                "screen.grid-floating": grid,
                "screen.balance-current-desktop": "never used",
            ]),
            body.replacingOccurrences(of: "~/.config/yabai/scripts/grid-tiling-floating.sh", with: grid)
        )
    }
}
#endif
