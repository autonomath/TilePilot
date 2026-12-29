import AppKit
import XCTest
@testable import TilePilot

final class ShortcutStatementTests: XCTestCase {
    private func statement(_ text: String, line: UInt = #line) throws -> ShortcutStatement {
        let pieces = ShortcutFile.split(text)
        XCTAssertEqual(pieces.count, 1, line: line)
        return try ShortcutStatement(XCTUnwrap(pieces.first, line: line).text)
    }

    func testWritesBackWhatItRead() throws {
        for text in [
            "alt - j : yabai -m window --focus west || /usr/bin/open -g \"tilepilot://feature/action.focus-left\"",
            "cmd - q, cmd - q | cmd - q",
            "ctrl - h | left",
            "resize, move < h ; default",
            "cmd - r -> : echo \"a # b\"",
            "alt - j [\n    \"AnyDesk\" ~\n    @browsers | cmd - k\n    * : yabai -m window --focus west\n]",
            "alt - b [\n    \"Safari\" : one \\\n  two\n]",
        ] {
            XCTAssertEqual(try statement(text).text, text)
        }
    }

    func testReachSaysWhereItWorks() throws {
        XCTAssertEqual(try statement("alt - j : a").reach, .everyApp)
        XCTAssertEqual(try statement("alt - j [ \"AnyDesk\" ~ \"Mail\" ~ * : a\n]").reach, .except(["AnyDesk", "Mail"]))
        XCTAssertEqual(try statement("alt - j [ \"Safari\" : a\n]").reach, .only(["Safari"]))
        XCTAssertEqual(try statement("alt - j [ \"Safari\" : a\n * ~ ]").reach, .only(["Safari"]))
        for text in ["alt - j [ \"Safari\" : a\n * : b\n]", "alt - j [ @browsers ~ * : a\n]", "alt - j [ \"Safari\" : a\n \"Mail\" ~ * : a\n]"] {
            XCTAssertEqual(try statement(text).reach, .mixed, text)
        }
    }

    func testReachChangesWithoutLosingTheCommand() throws {
        var shortcut = try statement("alt - j : echo \"[*]\" ~ # note")
        for reach in [ShortcutStatement.Reach.except(["AnyDesk"]), .only(["Safari", "Mail"]), .except(["AnyDesk", "RustDesk"]), .everyApp] {
            shortcut.setReach(reach)
            XCTAssertEqual(shortcut.reach, reach)
            shortcut = try statement(shortcut.text)
            XCTAssertEqual(shortcut.command, "echo \"[*]\" ~ # note")
        }
        XCTAssertEqual(shortcut.text, "alt - j : echo \"[*]\" ~ # note")
        shortcut.setReach(.only([]))
        XCTAssertEqual(shortcut.reach, .everyApp)
    }

    func testNewKeysStayPressedTwice() throws {
        var twice = try statement("alt - a, alt - a [ \"AnyDesk\" ~ * : one\n]")
        twice.record("cmd - b")
        XCTAssertEqual(twice.presses, ["cmd - b", "cmd - b"])
        XCTAssertEqual(twice.reach, .except(["AnyDesk"]))
        var row = try statement("cmd - k, cmd - s : one")
        row.record("cmd - b")
        XCTAssertEqual(row.presses, ["cmd - b"])
    }

    func testMainActionChangesEverywhereItRuns() throws {
        var shortcut = try statement("ctrl - h [ \"Safari\" | left \"Mail\" ~ ]")
        shortcut.setMainAction(.press("right"))
        XCTAssertEqual(shortcut.apps.map(\.action), [.press("right"), .leave])
        XCTAssertEqual(shortcut.pressedInstead, "right")
    }

    @MainActor
    func testReminders() throws {
        func text(_ lines: [String], after count: Int = 1) throws -> String {
            AppModel.shortcutReminderText(try lines.map { try ShortcutStatement($0) }, after: count, app: "Safari") { $0.uppercased() }
        }
        XCTAssertEqual(try text([ManagedShortcuts.quitTwice]), "Press CMD - Q again to quit Safari")
        XCTAssertEqual(try text(["alt - a, alt - a : one"]), "Press ALT - A again")
        XCTAssertEqual(try text(["cmd - k, cmd - s : one"]), "CMD - K, then CMD - S")
        XCTAssertEqual(try text(["cmd - k, cmd - s : one", "cmd - k, cmd - t : two"]), "CMD - K, then…")
        XCTAssertEqual(try text(["cmd - k, cmd - s, cmd - x : one"], after: 2), "CMD - K CMD - S, then CMD - X")
    }
}

final class ShortcutFileEditingTests: XCTestCase {
    private let text = """
    # mine
    alt - j [
        # the other Mac gets these
        "AnyDesk" ~
        * : one
    ]
    alt - k : two   # stays
    # TILEPILOT_FEATURE a
    alt - l : three
    """

    func testChangingTouchesOnlyThatShortcut() throws {
        let changed = try XCTUnwrap(ShortcutFile.changing(shortcutAt: 2, keys: "alt - j", in: text) { shortcut in
            var shortcut = shortcut
            shortcut.record("cmd - j")
            return shortcut
        })
        XCTAssertEqual(changed, text.replacingOccurrences(of: "alt - j [", with: "cmd - j ["))
        let elsewhere = try XCTUnwrap(ShortcutFile.changing(shortcutAt: 2, keys: "alt - j", in: text) { shortcut in
            var shortcut = shortcut
            shortcut.setReach(.only(["Mail"]))
            return shortcut
        })
        XCTAssertEqual(elsewhere, "# mine\nalt - j [\n    \"Mail\" : one\n]\nalt - k : two   # stays\n# TILEPILOT_FEATURE a\nalt - l : three")
        XCTAssertEqual(
            ShortcutFile.changing(shortcutAt: 7, keys: "alt-k", in: text) { var shortcut = $0; shortcut.record("alt - x"); return shortcut },
            text.replacingOccurrences(of: "alt - k", with: "alt - x")
        )
    }

    func testTakingOutLeavesTheRest() {
        XCTAssertEqual(
            ShortcutFile.changing(shortcutAt: 2, keys: "alt - j", in: text) { _ in nil },
            "# mine\nalt - k : two   # stays\n# TILEPILOT_FEATURE a\nalt - l : three"
        )
    }

    func testRefusesAnythingElse() {
        // Other keys by now, not the start of a shortcut, or something else on the same line.
        XCTAssertNil(ShortcutFile.changing(shortcutAt: 7, keys: "alt - j", in: text) { $0 })
        XCTAssertNil(ShortcutFile.changing(shortcutAt: 4, keys: "alt - j", in: text) { $0 })
        XCTAssertNil(ShortcutFile.changing(shortcutAt: 1, keys: "alt - a", in: "alt - a [ \"Mail\" ~ ] alt - b : two") { $0 })
    }

    func testMarkedShortcutsMayTakeSeveralLines() {
        let marker = ManagedShortcuts.featureMarker("a")
        let body = "\(marker)\nalt - a [\n    \"AnyDesk\" ~\n    * : one\n]\n\n# TILEPILOT_FEATURE b\nalt - b : two"
        XCTAssertEqual(ManagedShortcuts.statement(below: marker, in: body), "alt - a [\n    \"AnyDesk\" ~\n    * : one\n]")
        XCTAssertEqual(
            ManagedShortcuts.setting("alt - x : one", below: marker, in: body),
            "\(marker)\nalt - x : one\n\n# TILEPILOT_FEATURE b\nalt - b : two"
        )
        XCTAssertEqual(ManagedShortcuts.setting(nil, below: marker, in: body), "# TILEPILOT_FEATURE b\nalt - b : two")
        XCTAssertEqual(
            ManagedShortcuts.setting("alt - c : three", below: "# TILEPILOT_FEATURE c", in: body),
            body + "\n\n# TILEPILOT_FEATURE c\nalt - c : three"
        )
    }

    func testMarkerWithNothingBelowGetsItsShortcut() {
        let body = "# TILEPILOT_FEATURE a\n# TILEPILOT_FEATURE b\nalt - b : two"
        XCTAssertNil(ManagedShortcuts.statement(below: "# TILEPILOT_FEATURE a", in: body))
        XCTAssertEqual(
            ManagedShortcuts.setting("alt - a : one", below: "# TILEPILOT_FEATURE a", in: body),
            "# TILEPILOT_FEATURE a\nalt - a : one\n# TILEPILOT_FEATURE b\nalt - b : two"
        )
    }

    func testSettingsReadBackFromTheFile() throws {
        var body = "alt - a : one"
        body = ManagedShortcuts.setting(ManagedShortcuts.quietAppsStatement(["AnyDesk", "T3 Code (Beta)"]), below: ManagedShortcuts.quietAppsMarker, in: body)
        body = ManagedShortcuts.setting(ManagedShortcuts.quitTwice, below: ManagedShortcuts.quitTwiceMarker, in: body)
        body = ManagedShortcuts.adding("ctrl - h | left", to: body)
        let file = shortcutFile("alt - z : mine\n\(ManagedShortcuts.beginMarker)\n\(body)\n\(ManagedShortcuts.endMarker)\nalt - y | up")
        XCTAssertEqual(file.problems, [])
        XCTAssertEqual(file.quietApps.map(\.name), ["AnyDesk", "T3 Code (Beta)"])
        XCTAssertEqual(file.quietApps.first?.line, file.statement(below: ManagedShortcuts.quietAppsMarker)?.line)
        let quit = try XCTUnwrap(file.statement(below: ManagedShortcuts.quitTwiceMarker)?.shortcut)
        XCTAssertTrue(ManagedShortcuts.isQuitTwice(quit))
        XCTAssertEqual(file.keySenders.map { file.managedLines.contains($0.line) }, [true, true, false])
        XCTAssertEqual(file.bindings.first { $0.chords.count == 2 }?.elsewhere, .press(chord(12, .command)))
        XCTAssertEqual(ShortcutPlan(file).helper, [])

        body = ManagedShortcuts.setting(ManagedShortcuts.quietAppsStatement([]), below: ManagedShortcuts.quietAppsMarker, in: body)
        body = ManagedShortcuts.setting(nil, below: ManagedShortcuts.quitTwiceMarker, in: body)
        XCTAssertEqual(body, "alt - a : one\n\nctrl - h | left")
    }

    func testListedShortcutsKnowTheirWholeStatement() {
        let result = ShortcutEntryLoader().read("""
        alt - j : one # note
        ctrl - h | left
        # TILEPILOT_FEATURE a
        cmd - k, cmd - s [
            "Mail" ~
            * : two
        ]
        option - x : bad
        .blacklist ["AnyDesk"]
        """, filePath: "/tmp/skhdrc")
        // A line with a name TilePilot doesn't know stays in the list, where it can be recorded again.
        XCTAssertEqual(result.entries.map(\.combo), ["alt - j", "cmd - k, cmd - s", "option - x"])
        XCTAssertEqual(result.entries.map(\.command), ["one", "two", "bad"])
        XCTAssertEqual(result.entries.map(\.sourceLine), [1, 4, 8])
        XCTAssertEqual(result.entries.map(\.managedFeatureID), [nil, "a", nil])
        XCTAssertEqual(result.entries[1].statement?.reach, .except(["Mail"]))
    }
}

final class ShortcutRowTests: XCTestCase {
    func testPressesInARowAreOneShortcut() {
        XCTAssertEqual(ShortcutComboIdentity.normalized("shift+cmd-q ,cmd - Q"), "shift + cmd - q, cmd - q")
        XCTAssertNotEqual(ShortcutComboIdentity.normalized("cmd - q, cmd - q"), ShortcutComboIdentity.normalized("cmd - q"))
        let entries = ["cmd - q, cmd - q", "cmd - w"].enumerated().map {
            ShortcutEntry(id: UUID(), combo: $1, command: "x", category: "Other", sourceLine: $0 + 1, sourceFile: "", warning: nil)
        }
        XCTAssertEqual(ShortcutChangePlanner.entry(pressed: "cmd - q", in: entries)?.sourceLine, 1)
        XCTAssertNil(ShortcutChangePlanner.entry(pressed: "cmd - e", in: entries))
    }

    func testSequencerKnowsWhatCanFollow() {
        let bindings = shortcutFile("alt - a : one\nalt - a, alt - a : two\nalt - b, alt - c : three").bindings
        var sequencer = ShortcutSequencer()
        XCTAssertEqual(sequencer.press(chord(0, .option), among: bindings), [])
        XCTAssertTrue(sequencer.hasShorter(among: bindings))
        XCTAssertEqual(sequencer.candidates(among: bindings).map(\.line), [2])
        XCTAssertEqual(sequencer.press(chord(11, .option), among: bindings).map(\.line), [1])
        XCTAssertFalse(sequencer.hasShorter(among: bindings))
        XCTAssertEqual(sequencer.candidates(among: bindings).map(\.line), [3])
    }

    func testRecordsMouseButtons() throws {
        func event(_ button: UInt32, _ flags: CGEventFlags = []) throws -> NSEvent {
            let click = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: XCTUnwrap(CGMouseButton(rawValue: button))))
            click.flags = flags
            return try XCTUnwrap(NSEvent(cgEvent: click))
        }
        XCTAssertEqual(ShortcutRecordingKey.combo(for: try event(3)), "mouse4")
        XCTAssertEqual(ShortcutRecordingKey.combo(for: try event(2, [.maskAlternate, .maskShift])), "shift + alt - mouse3")
        XCTAssertNil(ShortcutRecordingKey.combo(for: try event(7)))
        XCTAssertFalse(ShortcutRecordingKey.blocksTyping(try event(3)))
        XCTAssertFalse(ShortcutRecordingKey.cancelsRecording(try event(3)))
    }
}
