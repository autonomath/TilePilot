import XCTest
@testable import TilePilot

/// Letters and digits on a U.S. keyboard.
let usKeyCodes: [Character: UInt16] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
    "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
    "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
    "n": 45, "m": 46,
]

func shortcutFile(_ text: String, folder: String = "") -> ShortcutFile {
    ShortcutFile(text, folder: folder) { usKeyCodes[$0] }
}

func chord(_ key: UInt16, _ modifiers: KeyboardLayerModifiers = []) -> ShortcutChord {
    ShortcutChord(trigger: .key(key), modifiers: modifiers)
}

final class ShortcutFileTests: XCTestCase {
    private func onlyContent(_ text: String, line: UInt = #line) throws -> ShortcutFile.Statement.Content {
        let file = shortcutFile(text)
        XCTAssertEqual(file.problems, [], line: line)
        return try XCTUnwrap(file.statements.first, line: line).content
    }

    func testReadsKeysAndCommand() {
        let file = shortcutFile("ctrl + shift + alt - d : /usr/bin/open -g \"tilepilot://feature/x\"\n0x2a : a\nhyper - f19 : b")
        XCTAssertEqual(file.problems, [])
        XCTAssertEqual(file.bindings.map(\.chords), [[chord(2, [.control, .shift, .option])], [chord(42)], [chord(80, .hyper)]])
        XCTAssertEqual(file.bindings[0].elsewhere, .run("/usr/bin/open -g \"tilepilot://feature/x\""))
    }

    func testUnreadableLineCostsOnlyThatLine() {
        let file = shortcutFile("alt - a : one\nctrl + shift + alt - ~ : two\nalt - b : three\noption - c : four\nalt - d\nalt - e : five")
        XCTAssertEqual(file.bindings.map(\.line), [1, 3, 6])
        XCTAssertEqual(file.problems.map(\.line), [2, 4, 5])
        XCTAssertTrue(file.problems[0].text.contains("0x32"))
        XCTAssertTrue(file.problems[1].text.contains("alt"))
    }

    func testCommandRunsToTheEndOfItsLine() {
        let file = shortcutFile("alt - a : echo \"x: y\" # kept \\\n  && echo z\r\nalt - b : true\n")
        XCTAssertEqual(file.bindings.map(\.line), [1, 3])
        XCTAssertEqual(file.bindings[0].elsewhere, .run("echo \"x: y\" # kept \\\n  && echo z"))
    }

    func testFnComesWithArrowsButIsHeldWithLetters() throws {
        XCTAssertEqual(try onlyContent("alt + cmd + fn - right : a"), .shortcut(.init(line: 1, chords: [chord(124, [.option, .command])], elsewhere: .run("a"))))
        XCTAssertEqual(try onlyContent("fn - j : a"), .extra(chords: [chord(38)]))
    }

    func testAppsCanAnswerDifferently() throws {
        let text = """
        alt - j [
            # the other Mac gets these
            "AnyDesk" ~
            "Safari"  : echo "a [b]" ]
            "Mail"    | cmd - k
            *         : yabai -m window --focus west
        ]
        alt - k : after
        """
        let file = shortcutFile(text)
        XCTAssertEqual(file.problems, [])
        XCTAssertEqual(file.bindings.map(\.line), [1, 8])
        let binding = file.bindings[0]
        XCTAssertNil(binding.response(inApp: ["anydesk"]))
        XCTAssertEqual(binding.response(inApp: ["safari", "com.apple.safari"]), .run("echo \"a [b]\" ]"))
        XCTAssertEqual(binding.response(inApp: ["mail"]), .press(chord(40, .command)))
        XCTAssertEqual(binding.response(inApp: ["finder"]), .run("yabai -m window --focus west"))
    }

    func testListMayOpenOnTheNextLine() {
        let file = shortcutFile("cmd - q, cmd - q\n[ \"Google Chrome\" | cmd - q ]\nalt - a : b")
        XCTAssertEqual(file.problems, [])
        XCTAssertEqual(file.bindings.map(\.chords.count), [2, 1])
        XCTAssertNil(file.bindings[0].response(inApp: ["finder"]))
    }

    func testMouseButtonsAndOtherKeys() throws {
        XCTAssertEqual(try onlyContent("mouse4 : a"), .shortcut(.init(line: 1, chords: [.init(trigger: .mouseButton(4))], elsewhere: .run("a"))))
        XCTAssertEqual(try onlyContent("ctrl - h | left"), .shortcut(.init(line: 1, chords: [chord(4, .control)], elsewhere: .press(chord(123)))))
        XCTAssertEqual(try onlyContent("cmd - mouse1 : a"), .extra(chords: [.init(trigger: .mouseButton(1), modifiers: .command)]))
    }

    func testWhatOnlyTheHelperCanDo() throws {
        XCTAssertEqual(try onlyContent("lalt - h : a"), .extra(chords: [chord(4, .option)]))
        XCTAssertEqual(try onlyContent("cmd - h -> : a"), .extra(chords: [chord(4, .command)]))
        XCTAssertEqual(try onlyContent("sound_up : a"), .extra(chords: []))
        XCTAssertEqual(try onlyContent("cmd - h [ @browsers ~ ]"), .extra(chords: [chord(4, .command)]))
        for text in [":: resize @", "cmd - r ; resize", "resize < h : a", "cmd - r [ \"kitty\" ; resize ]"] {
            XCTAssertEqual(try onlyContent(text), .mode, text)
        }
        XCTAssertEqual(try onlyContent("default < cmd - r : a"), .shortcut(.init(line: 1, chords: [chord(15, .command)], elsewhere: .run("a"))))
    }

    func testOptions() {
        let file = shortcutFile("""
        .blacklist [
            "AnyDesk"
            "RustDesk"
        ]
        .sequence_timeout 1s
        .shell "/bin/bash"
        .path "~/bin"
        .load "more.skhdrc"
        .remap caps_lock [device builtin] {
            tap : escape
        }
        cmd - h ~
        alt - a : b
        """, folder: "/tmp/config")
        XCTAssertEqual(file.quietApps.map(\.name), ["AnyDesk", "RustDesk"])
        XCTAssertEqual(file.sequenceTimeout, 1)
        XCTAssertEqual(file.shell, "/bin/bash")
        XCTAssertEqual(file.searchPaths, ["~/bin"])
        XCTAssertEqual(file.statements.first { $0.line == 8 }?.text, ".load \"/tmp/config/more.skhdrc\"")
        XCTAssertEqual(file.problems.map(\.line), [9])
        XCTAssertEqual(file.bindings.map(\.line), [13])
    }
}

final class ShortcutPlanTests: XCTestCase {
    func testDefaultShortcutsNeedNoHelper() {
        let file = shortcutFile(DefaultShortcutProfile.managedSectionBody())
        let plan = ShortcutPlan(file)
        XCTAssertEqual(file.problems, [])
        XCTAssertGreaterThan(plan.own.count, 50)
        XCTAssertEqual(plan.helper, [])
        XCTAssertEqual(plan.repeats, [])
    }

    func testHelperGetsOnlyWhatItMustRun() {
        let plan = ShortcutPlan(shortcutFile("alt - a : one\n.define browsers [\"safari\"]\nlalt - h : two\nalt - h : three\n.sequence_timeout 500ms"))
        XCTAssertEqual(plan.own.map(\.line), [1])
        XCTAssertEqual(plan.helper.map(\.line), [2, 3, 4, 5])
        XCTAssertEqual(plan.helperShortcutCount, 2)
    }

    func testDefinitionsAloneNeedNoHelper() {
        XCTAssertEqual(ShortcutPlan(shortcutFile(".define browsers [\"safari\"]\nalt - a : one")).helper, [])
    }

    func testModesTakeTheWholeFile() {
        let plan = ShortcutPlan(shortcutFile("alt - a : one\n:: resize\ncmd - r ; resize"))
        XCTAssertEqual(plan.own, [])
        XCTAssertEqual(plan.helper.map(\.line), [1, 2, 3])
    }

    func testFallbackTakesEveryLineItCanRead() {
        let file = shortcutFile("alt - a : one\nalt - b : two")
        XCTAssertEqual(ShortcutPlan(file, helperTakesAll: true).helper.map(\.line), [1, 2])
        XCTAssertEqual(ShortcutPlan(file, helperTakesAll: true, unreadable: [2]).helper.map(\.line), [1])
    }

    func testFirstLineWinsAndOnlyRealClashesAreMentioned() {
        let plan = ShortcutPlan(shortcutFile("shift + alt - r : a\nalt + shift - r : a\nalt - b : x\nalt - b : y"))
        XCTAssertEqual(plan.own.map(\.line), [1, 3])
        XCTAssertEqual(plan.repeats.map(\.line), [4])
    }

    func testHelperConfigKnowsWhereEachLineCameFrom() {
        let plan = ShortcutPlan(shortcutFile("\nlalt - h [\n  \"safari\" ~\n]\nralt - j : a"))
        let config = plan.helperConfig(commandFolder: "/tmp/a b")
        let text = config.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(text[1], ".path \"/tmp/a b\"")
        XCTAssertEqual(config.lines[text.firstIndex(of: "ralt - j : a")!], 5)
        XCTAssertEqual(config.lines[text.firstIndex(of: "]")!], 2)
    }
}
