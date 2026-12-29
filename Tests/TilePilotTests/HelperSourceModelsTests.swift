#if canImport(XCTest)
import Foundation
import XCTest
@testable import TilePilot

final class HelperSourceModelsTests: XCTestCase {
    func testReadsVersionFromHelperVersionOutput() {
        XCTAssertEqual(HelperVersion.numbers(in: "yabai-v7.1.17"), [7, 1, 17])
        XCTAssertEqual(HelperVersion.numbers(in: "0.2.4"), [0, 2, 4])
        XCTAssertNil(HelperVersion.numbers(in: "Detected"))
    }

    func testComparesVersionsNumerically() {
        XCTAssertTrue(HelperVersion.isOlder("7.1.17", than: "7.1.25"))
        XCTAssertTrue(HelperVersion.isOlder("7.1.9", than: "7.1.10"))
        XCTAssertFalse(HelperVersion.isOlder("7.1.25", than: "7.1.25"))
        XCTAssertFalse(HelperVersion.isOlder("7.2", than: "7.1.25"))
    }

    func testOlderHomebrewHelperGetsANote() {
        let usage = HelperBinaryUsage(
            helper: .yabai,
            path: "/opt/homebrew/bin/yabai",
            versionOutput: "yabai-v7.1.17",
            isManaged: false,
            bundledVersion: "7.1.25"
        )

        XCTAssertEqual(usage.externalNote, ExternalHelperNote(
            detail: "Using yabai 7.1.17 from /opt/homebrew/bin. TilePilot includes 7.1.25.",
            isOlderThanBundled: true
        ))
    }

    func testCurrentExternalHelperGetsANoteWithoutBeingOutdated() {
        let usage = HelperBinaryUsage(helper: .yabai, path: "/usr/local/bin/yabai", versionOutput: "yabai-v7.1.25", isManaged: false, bundledVersion: "7.1.25")

        XCTAssertEqual(usage.externalNote?.isOlderThanBundled, false)
    }

    func testManagedOrUnbundledHelperGetsNoNote() {
        let managed = HelperBinaryUsage(helper: .yabai, path: "/tmp/TilePilot/bin/yabai", versionOutput: "yabai-v7.1.25", isManaged: true, bundledVersion: "7.1.25")
        let unbundled = HelperBinaryUsage(helper: .yabai, path: "/opt/homebrew/bin/yabai", versionOutput: "yabai-v7.1.17", isManaged: false, bundledVersion: nil)

        XCTAssertNil(managed.externalNote)
        XCTAssertNil(unbundled.externalNote)
    }

    func testLaunchAgentMatchesTheProgramItStartsNotItsFileName() throws {
        let yabaiService = try plist(["Label": "com.asmvik.yabai", "ProgramArguments": ["/opt/homebrew/bin/yabai"]])
        let shortcutService = try plist(["Label": "com.jackielii.skhd", "Program": "/opt/homebrew/opt/skhd-zig/bin/skhd"])
        let unrelatedYabaiNamedAgent = try plist(["Label": "com.example.yabai-borders", "ProgramArguments": ["/opt/homebrew/bin/borders"]])

        XCTAssertTrue(ExternalHelperLaunchAgent.starts(.yabai, plistData: yabaiService))
        XCTAssertFalse(ExternalHelperLaunchAgent.starts(.shortcutListener, plistData: yabaiService))
        XCTAssertTrue(ExternalHelperLaunchAgent.starts(.shortcutListener, plistData: shortcutService))
        XCTAssertFalse(ExternalHelperLaunchAgent.starts(.yabai, plistData: unrelatedYabaiNamedAgent))
    }

    func testBackupKeepsAnEarlierBackupOfTheSameAgent() {
        let agent = URL(fileURLWithPath: "/Users/me/Library/LaunchAgents/com.asmvik.yabai.plist")
        let directory = URL(fileURLWithPath: "/tmp/Backups/LaunchAgents", isDirectory: true)

        let first = ExternalHelperLaunchAgent.backupURL(for: agent, in: directory, date: Date()) { _ in false }
        let second = ExternalHelperLaunchAgent.backupURL(for: agent, in: directory, date: Date()) { $0 == first }

        XCTAssertEqual(first.lastPathComponent, "com.asmvik.yabai.plist")
        XCTAssertNotEqual(second, first)
        XCTAssertTrue(second.lastPathComponent.hasPrefix("com.asmvik.yabai-"))
    }

    private func plist(_ dictionary: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }
}
#endif
