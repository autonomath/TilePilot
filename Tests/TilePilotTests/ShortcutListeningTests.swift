import XCTest
@testable import TilePilot

final class ShortcutListeningTests: XCTestCase {
    func testSummarySaysWhoListens() {
        XCTAssertEqual(ShortcutListeningStatus(own: 47).summary, "TilePilot is listening for 47 shortcuts.")
        XCTAssertEqual(ShortcutListeningStatus(own: 1, helped: 2).summary, "TilePilot is listening for 1 shortcut, and skhd.zig for 2 more.")
        XCTAssertEqual(ShortcutListeningStatus(helped: 3, helperTakesAll: true).summary, "skhd.zig is listening for 3 shortcuts.")
        XCTAssertTrue(ShortcutListeningStatus(helped: 3).summary.contains("modes"))
        XCTAssertEqual(ShortcutListeningStatus(own: 47).checkStatus, .good)
        XCTAssertEqual(ShortcutListeningStatus().checkStatus, .notice)
    }

    func testProblemsAreNamedByLine() {
        let status = ShortcutListeningStatus(own: 3, problems: [.init(line: 12, text: "A key is missing."), .init(line: 20, text: "x")])
        XCTAssertEqual(status.checkStatus, .warning)
        XCTAssertTrue(status.summary.contains("Line 12 of skhdrc: A key is missing."))
        XCTAssertEqual(ShortcutListeningStatus(own: 3, helped: 1, helper: .stopped("It quit.")).checkStatus, .error)
    }

    /// The first two lines are what skhd.zig 0.2.4 printed for a line it couldn't read.
    func testReadsWhichLineTheHelperTurnedDown() {
        let errors = """
        error(skhd): skhd: /tmp/a b/skhdrc:116:22: error: Expected key, key hex, or literal near '~'
        error: ParseErrorOccurred
        """
        XCTAssertEqual(ShortcutHelper.unreadableLine(in: errors)?.index, 115)
        XCTAssertEqual(ShortcutHelper.unreadableLine(in: errors)?.reason, "Expected key, key hex, or literal near '~'")
        XCTAssertNil(ShortcutHelper.unreadableLine(in: "error: AccessibilityPermissionDenied"))
    }

    func testOnlyRecentCrashesCount() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(CrashRecovery.recent([now - 400, now - 299, now - 1], now: now), [now - 299, now - 1])
    }

    @MainActor
    func testSetupAsksForNoShortcutStep() {
        let kinds = AppModel().setupGuideSteps.map(\.kind)
        XCTAssertEqual(kinds.first, .accessibility)
        XCTAssertFalse(kinds.contains(.installHelpers))
        XCTAssertFalse(kinds.contains(.startHelperServices))
    }

    /// ⌘Q in the app switcher quits the app picked there, so it must not count as the first of two.
    func testAppSwitcherKeepsItsKeys() {
        var watch = AppSwitcherWatch()
        func press(_ key: UInt16, _ modifiers: KeyboardLayerModifiers) -> Bool {
            watch.press(.init(trigger: .key(key), modifiers: modifiers))
            return watch.isOpen
        }
        XCTAssertFalse(press(48, [.control]))
        XCTAssertFalse(press(12, [.command]))
        XCTAssertTrue(press(48, [.command]))
        XCTAssertTrue(press(48, [.command, .shift]))
        XCTAssertTrue(press(12, [.command]))
        watch.modifiersChanged(to: [.command, .shift])
        XCTAssertTrue(watch.isOpen)
        watch.modifiersChanged(to: [])
        XCTAssertFalse(watch.isOpen)
        XCTAssertTrue(press(48, [.command]))
        XCTAssertFalse(press(53, [.command]))
    }

    func testModifiersMatchMacOSHotkeys() {
        XCTAssertEqual(KeyboardLayerModifiers.hyper.carbonFlags, 0x1B00)
        XCTAssertEqual(KeyboardLayerModifiers([.option]).carbonFlags, 0x0800)
    }
}
