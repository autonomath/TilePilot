import XCTest
@testable import TilePilot

final class ShortcutProgramTests: XCTestCase {
    func testReadsYabaiCommandsAndLinks() {
        XCTAssertEqual(ShortcutProgram("yabai -m window --resize left:-80:0")?.parts, [
            .init(condition: .always, step: .window(["window", "--resize", "left:-80:0"])),
        ])
        XCTAssertEqual(ShortcutProgram("yabai -m window --space 1; yabai -m space --focus 1;")?.parts, [
            .init(condition: .always, step: .window(["window", "--space", "1"])),
            .init(condition: .always, step: .window(["space", "--focus", "1"])),
        ])
        XCTAssertEqual(ShortcutProgram("yabai -m window --focus west || /usr/bin/open -g \"tilepilot://feature/action.focus-left\"")?.parts, [
            .init(condition: .always, step: .window(["window", "--focus", "west"])),
            .init(condition: .afterFailure, step: .link(URL(string: "tilepilot://feature/action.focus-left")!)),
        ])
    }

    func testLeavesEverythingElseToTheShell() {
        for command in [
            "~/.config/yabai/scripts/space-relief.sh 2 6 2,3,4", "/usr/bin/open -a \"TilePilot\"",
            "yabai -m window --focus west | cat", "yabai -m window --focus west &", "yabai -m window --focus $(cat x)",
            "yabai -m window --focus west > /tmp/x", "yabai -m config layout bsp", "yabai -m window --focus west # left",
            "yabai -m window --focus \"we\"st", "open -g https://example.com", "&& yabai -m space --balance", "yabai -m space --balance &&",
            "yabai -m window --focus west; echo hi", "",
        ] {
            XCTAssertNil(ShortcutProgram(command), command)
        }
    }

    func testOnlyMovingSizingAndSteppingRepeatWhileHeld() {
        for (command, repeats) in [
            ("yabai -m window --resize right:80:0", true), ("yabai -m window --focus west", true), ("yabai -m window --move rel:10:0", true),
            ("yabai -m window --toggle float", false), ("yabai -m space --focus 2", false), ("open -g tilepilot://feature/app.open-megamap", false),
        ] {
            XCTAssertEqual(ShortcutProgram(command)?.repeatsWhileHeld, repeats, command)
        }
    }

    func testEveryDefaultShortcutRunsWithoutAShell() {
        for binding in shortcutFile(DefaultShortcutProfile.managedSectionBody()).bindings {
            guard case .run(let command) = binding.elsewhere, !command.contains("open -a") else { continue }
            XCTAssertNotNil(ShortcutProgram(command), command)
        }
    }
}

final class ShortcutSequencerTests: XCTestCase {
    private let bindings = shortcutFile("""
    cmd - k : single
    cmd - k, cmd - k : double
    cmd - k, cmd - c : comment
    cmd - q, cmd - q : quit
    alt - a : plain
    """).bindings

    private func ran(_ result: [ShortcutBinding]) -> [Int] { result.map(\.line) }

    func testPlainShortcutRunsAtOnce() {
        var sequencer = ShortcutSequencer()
        XCTAssertEqual(ran(sequencer.press(chord(0, .option), among: bindings)), [5])
        XCTAssertFalse(sequencer.isWaiting)
        XCTAssertEqual(ran(sequencer.press(chord(1, .option), among: bindings)), [])
    }

    func testSecondPressDecides() {
        var sequencer = ShortcutSequencer()
        XCTAssertEqual(ran(sequencer.press(chord(40, .command), among: bindings)), [])
        XCTAssertTrue(sequencer.wanted(among: bindings).contains(chord(8, .command)))
        XCTAssertEqual(ran(sequencer.press(chord(8, .command), among: bindings)), [3])
        XCTAssertFalse(sequencer.wanted(among: bindings).contains(chord(8, .command)))
        _ = sequencer.press(chord(40, .command), among: bindings)
        XCTAssertEqual(ran(sequencer.press(chord(40, .command), among: bindings)), [2])
    }

    func testShorterShortcutRunsWhenNothingFollows() {
        var sequencer = ShortcutSequencer()
        _ = sequencer.press(chord(40, .command), among: bindings)
        XCTAssertEqual(sequencer.giveUp(among: bindings)?.line, 1)
        _ = sequencer.press(chord(12, .command), among: bindings)
        XCTAssertNil(sequencer.giveUp(among: bindings))
        XCTAssertFalse(sequencer.isWaiting)
    }

    func testAnotherShortcutBreaksTheRow() {
        var sequencer = ShortcutSequencer()
        _ = sequencer.press(chord(40, .command), among: bindings)
        XCTAssertEqual(ran(sequencer.press(chord(0, .option), among: bindings)), [1, 5])
        _ = sequencer.press(chord(12, .command), among: bindings)
        XCTAssertEqual(ran(sequencer.press(chord(40, .command), among: bindings)), [])
        XCTAssertEqual(sequencer.pressed, [chord(40, .command)])
    }
}
