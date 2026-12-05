#if canImport(XCTest)
import XCTest
@testable import TilePilot

final class ShortcutChangePlannerTests: XCTestCase {
    func testFindsTheLineHoweverItsModifiersAreSpelled() {
        let megamap = entry("hyper - s", "open megamap", line: 97)
        let entries = [entry("alt - j", "focus west", line: 2), megamap]

        XCTAssertEqual(ShortcutChangePlanner.entry(pressed: "ctrl + shift + alt + cmd - s", in: entries)?.stableKey, megamap.stableKey)
        XCTAssertNil(ShortcutChangePlanner.entry(pressed: "alt - s", in: entries))
    }

    func testPicksTheFirstLineWhenTwoUseTheSameKeys() {
        let entries = [entry("alt - j", "second", line: 40), entry("alt - j", "first", line: 2)]

        XCTAssertEqual(ShortcutChangePlanner.entry(pressed: "alt - j", in: entries)?.command, "first")
    }

    func testNewKeysAreFreeUnchangedOrTaken() {
        let focus = entry("alt - j", "focus west", line: 2)
        let move = entry("shift + alt - j", "warp west", line: 8)
        let entries = [focus, move]

        XCTAssertEqual(ShortcutChangePlanner.verdict(newCombo: "alt - h", for: focus, in: entries), .free)
        XCTAssertEqual(ShortcutChangePlanner.verdict(newCombo: "alt-j", for: focus, in: entries), .unchanged)
        XCTAssertEqual(ShortcutChangePlanner.verdict(newCombo: "alt + shift - j", for: focus, in: entries), .taken(by: move))
    }

    private func entry(_ combo: String, _ command: String, line: Int) -> ShortcutEntry {
        ShortcutEntry(id: UUID(), combo: combo, command: command, category: "Spaces", sourceLine: line,
                      sourceFile: "skhdrc", warning: nil)
    }
}
#endif
