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

    /// What a shortcut says on screen: the reason, unless it went on to do something else instead.
    @MainActor
    func testOnlyFailuresThatNothingMadeUpForCount() async throws {
        func run(_ command: String, failing: String...) async throws -> (reason: String?, did: [String]) {
            var did: [String] = []
            let failure = await (try XCTUnwrap(ShortcutProgram(command))).run(window: { words in
                did.append(words.last!)
                return WindowControl.result(words.joined(separator: " "), startedAt: Date(), failure: failing.contains(words.last!) ? words.last! : nil)
            }, link: { did.append($0.lastPathComponent) })
            return (failure?.stderr, did)
        }
        let focus = "yabai -m window --focus west || open -g tilepilot://feature/action.focus-left"
        var result = try await run(focus, failing: "west")
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.did, ["west", "action.focus-left"])
        result = try await run(focus)
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.did, ["west"])
        // The desktop changes, but the window stayed behind.
        result = try await run("yabai -m window --space 2; yabai -m space --focus 3", failing: "2")
        XCTAssertEqual(result.reason, "2")
        XCTAssertEqual(result.did, ["2", "3"])
        result = try await run("yabai -m window --space 2 && yabai -m space --focus 3", failing: "2")
        XCTAssertEqual(result.reason, "2")
        XCTAssertEqual(result.did, ["2"])
        result = try await run("yabai -m window --display next || yabai -m window --display first", failing: "next", "first")
        XCTAssertEqual(result.reason, "first")
    }

    @MainActor
    func testTheEdgeOfADesktopNeedsNoExplanation() {
        for reason in [
            AppModel.noWindowThatWay, "Focus Left didn’t work: No window that way.",
            "could not locate a westward managed window.\n", "could not locate a northward managed window.", "could not locate the next managed window.", "could not locate the prev stacked window.",
            "could not locate a eastward display.", "cannot locate a bsp node fence.",
        ] {
            XCTAssertFalse(AppModel.isWorthSaying(reason), reason)
        }
        for reason in ["There’s no Desktop 5.", "Tiling is off on this desktop, so there are no tiles to arrange.", "cannot adjust ratio of a non-managed window."] {
            XCTAssertTrue(AppModel.isWorthSaying(reason), reason)
        }
    }

    @MainActor
    func testANoteHoldsOneShortLine() {
        XCTAssertEqual(AppModel.gist(of: "There’s no Desktop 5."), "There’s no Desktop 5.")
        XCTAssertEqual(AppModel.gist(of: "Traceback:\n  line 3\nValueError: no such thing\n\n"), "ValueError: no such thing")
        XCTAssertEqual(AppModel.gist(of: String(repeating: "x", count: 900)).count, 200)
        XCTAssertTrue(AppModel.isWorthSaying(AppModel.gist(of: "No window that way.\nThis needs yabai, which runs only while a desktop is tiled.")))
    }

    /// Alone on a floating desktop, a toggle does nothing and says so. Followed by a grid, it is how a
    /// shortcut floats and centers a window.
    func testOneCommandAlone() {
        for (command, isOne) in [
            ("yabai -m window --toggle float", true), ("yabai -m window --toggle float --grid 4:4:1:1:2:2", false),
            ("yabai -m window --toggle float; yabai -m space --layout bsp", false), ("open -g tilepilot://feature/app.open-megamap", true),
        ] {
            XCTAssertEqual(ShortcutProgram(command)?.isOneCommand, isOne, command)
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
