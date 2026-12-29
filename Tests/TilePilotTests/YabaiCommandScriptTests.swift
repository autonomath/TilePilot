#if canImport(XCTest)
import Foundation
import XCTest
@testable import TilePilot

/// Runs the "yabai" command TilePilot gives shortcuts, against stand-ins for yabai and open.
final class YabaiCommandScriptTests: XCTestCase {
    private var folder: URL!
    /// Apart from the folder, because socket paths can't be long.
    private let socketPath = "/tmp/tilepilot-test-\(UUID().uuidString.prefix(8)).socket"

    override func setUpWithError() throws {
        // An apostrophe and a space, as a home folder may have.
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Tile's Pilot \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try install("#!/bin/sh\nprintf 'opened %s' \"$*\"\n", as: "open")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func install(_ script: String, as name: String) throws {
        let url = folder.appendingPathComponent(name)
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func run(_ arguments: [String], yabai: String) throws -> (output: String, error: String, status: Int32) {
        try install("#!/bin/sh\n" + yabai, as: "real-yabai")
        try install(
            YabaiCommandScript.text(
                managedPath: folder.appendingPathComponent("real-yabai").path,
                socketPath: socketPath,
                openPath: folder.appendingPathComponent("open").path
            ),
            as: "yabai"
        )
        let process = Process()
        let output = Pipe()
        let error = Pipe()
        process.executableURL = folder.appendingPathComponent("yabai")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = error
        try process.run()
        process.waitUntilExit()
        func text(_ pipe: Pipe) -> String { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        return (text(output), text(error), process.terminationStatus)
    }

    private let off = "echo 'yabai-msg: failed to connect to socket..' >&2; exit 1"

    func testPassesEverythingThroughWhileYabaiRuns() throws {
        let result = try run(["-m", "query", "--windows"], yabai: #"printf '[{"id":1}]\n%s' "$*""#)
        XCTAssertEqual(result.output, "[{\"id\":1}]\n-m query --windows")
        XCTAssertEqual(result.status, 0)
    }

    func testKeepsYabaisOwnFailures() throws {
        let result = try run(["-m", "window", "--focus", "west"], yabai: "echo 'could not locate a westward managed window.' >&2; exit 1")
        XCTAssertEqual(result.output, "")
        XCTAssertEqual(result.error, "could not locate a westward managed window.\n")
        XCTAssertEqual(result.status, 1)
    }

    func testHandsCommandsToTilePilotWhileYabaiIsOff() throws {
        let result = try run(["-m", "window", "--resize", "left:-80:0"], yabai: off)
        XCTAssertEqual(result.output, "opened -g -u tilepilot://yabai/window/--resize/left:-80:0 --args --tilepilot-login-launch")
        XCTAssertEqual(result.error, "")
        XCTAssertEqual(result.status, 0)
    }

    func testWhatTilePilotCannotAnswerStillFails() throws {
        for arguments in [["-m", "query", "--windows"], ["-m", "window", "--focus", "a b"], ["--check-sa"]] {
            let result = try run(arguments, yabai: off)
            XCTAssertEqual(result.output, "", arguments.joined(separator: " "))
            XCTAssertTrue(result.error.contains("failed to connect to socket"))
            XCTAssertEqual(result.status, 1)
        }
    }

    func testARunningTilePilotAnswersDirectly() throws {
        let listener = CommandListener()
        XCTAssertTrue(listener.start(path: socketPath) { words in
            words.first == "query"
                ? .init(succeeded: true, text: "[{\"id\":1}]")
                : .init(succeeded: words.last == "west", text: words.last == "west" ? "" : "No window that way.")
        })
        defer { listener.stop() }

        let query = try run(["-m", "query", "--windows", "id,app", "--space", "2"], yabai: off)
        XCTAssertEqual(query.output, "[{\"id\":1}]\n")
        XCTAssertEqual(query.status, 0)

        let found = try run(["-m", "window", "--focus", "west"], yabai: off)
        XCTAssertEqual([found.output, found.error], ["", ""])
        XCTAssertEqual(found.status, 0)

        // The status lets a shortcut fall back with ||.
        let missing = try run(["-m", "window", "--focus", "east"], yabai: off)
        XCTAssertEqual([missing.output, missing.error], ["", "No window that way.\n"])
        XCTAssertEqual(missing.status, 1)
    }

    func testTilePilotChangesLayoutsAndDesktopsEvenWhileYabaiRuns() throws {
        let running = #"printf 'yabai %s' "$*""#
        // Without TilePilot, yabai does it.
        XCTAssertEqual(try run(["-m", "space", "--layout", "float"], yabai: running).output, "yabai -m space --layout float")

        let listener = CommandListener()
        XCTAssertTrue(listener.start(path: socketPath) { .init(succeeded: true, text: "TilePilot " + $0.joined(separator: " ")) })
        defer { listener.stop() }
        XCTAssertEqual(try run(["-m", "space", "--layout", "float"], yabai: running).output, "TilePilot space --layout float\n")
        XCTAssertEqual(try run(["-m", "space", "2", "--layout", "bsp"], yabai: running).output, "TilePilot space 2 --layout bsp\n")
        XCTAssertEqual(try run(["-m", "space", "--focus", "2"], yabai: running).output, "TilePilot space --focus 2\n")
        XCTAssertEqual(try run(["-m", "window", "--focus", "west"], yabai: running).output, "yabai -m window --focus west")
        XCTAssertEqual(try run(["-m", "space", "--balance"], yabai: running).output, "yabai -m space --balance")
        XCTAssertEqual(try run(["-m", "config", "layout", "bsp"], yabai: running).output, "yabai -m config layout bsp")
    }

    func testOnlyThisUserCanOpenTheSocket() throws {
        let listener = CommandListener()
        XCTAssertTrue(listener.start(path: socketPath) { _ in .init(succeeded: true, text: "") })
        defer { listener.stop() }
        let attributes = try FileManager.default.attributesOfItem(atPath: socketPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testLinksReadBackAsTheSameArguments() throws {
        let url = try XCTUnwrap(URL(string: "tilepilot://yabai/window/--resize/left:-80:0"))
        XCTAssertEqual(YabaiCommandScript.arguments(in: url), ["window", "--resize", "left:-80:0"])
        XCTAssertNil(YabaiCommandScript.arguments(in: try XCTUnwrap(URL(string: "tilepilot://desktop/2"))))
        XCTAssertNil(YabaiCommandScript.arguments(in: try XCTUnwrap(URL(string: "tilepilot://yabai"))))
    }

    /// yabai runs a signal's action in a shell, and any web page can open a link.
    func testLinksCannotReachTheRestOfYabai() throws {
        for path in ["signal/--add/event=window_focused/action=say%20hi", "config/layout/bsp", "rule/--add/app=.*/manage=off",
                     "window/--opacity/0.5", "query/--windows", "window/--move/abs:nan:0"] {
            XCTAssertNil(YabaiCommandScript.arguments(in: try XCTUnwrap(URL(string: "tilepilot://yabai/" + path))), path)
        }
    }

    func testShortcutsFindTheCommandBeforeYabai() throws {
        let path = ManagedHelperService.shared.environmentWithManagedHelpers(base: ["PATH": "/usr/bin"])["PATH"] ?? ""
        let folders = path.split(separator: ":").map(String.init)
        let command = try XCTUnwrap(folders.firstIndex { $0.hasSuffix("/TilePilot/commands") })
        XCTAssertLessThan(command, try XCTUnwrap(folders.firstIndex { $0.hasSuffix("/TilePilot/bin") }))
        XCTAssertLessThan(command, try XCTUnwrap(folders.firstIndex(of: "/opt/homebrew/bin")))
    }

    func testYabaisOwnConfigTalksToYabai() {
        let path = ManagedHelperService.shared.environmentWithManagedHelpers(base: ["PATH": "/usr/bin"], for: .yabai)["PATH"] ?? ""
        XCTAssertTrue(path.split(separator: ":").first?.hasSuffix("/TilePilot/bin") == true)
        XCTAssertFalse(path.contains("/TilePilot/commands"))
    }
}
#endif
