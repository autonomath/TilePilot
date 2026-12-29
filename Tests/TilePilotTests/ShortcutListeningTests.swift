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

    private func key(_ code: UInt16, down: Bool, _ flags: CGEventFlags, isRepeat: Bool = false, from sender: Int64 = 0) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: sender)
        return event
    }

    /// Switching desktops presses macOS's own ⌃1 while ⌥1 is still down. Holding ⌥1 must not type "¡".
    func testHeldShortcutStaysTakenWhileTilePilotPressesTheSameKey() {
        let option1 = ShortcutChord(trigger: .key(18), modifiers: [.option])
        var filter = ShortcutFilter()
        filter.wanted = [option1]
        let pressed = filter.decide(.keyDown, key(18, down: true, .maskAlternate))
        XCTAssertTrue(pressed.takes)
        XCTAssertEqual(pressed.report?.phase, .press)

        let own = Int64(getpid())
        XCTAssertFalse(filter.decide(.keyDown, key(18, down: true, .maskControl, from: own)).takes)
        XCTAssertFalse(filter.decide(.keyUp, key(18, down: false, .maskControl, from: own)).takes)

        let held = filter.decide(.keyDown, key(18, down: true, .maskAlternate, isRepeat: true))
        XCTAssertTrue(held.takes)
        XCTAssertEqual(held.report?.phase, .stillHeld)
        let released = filter.decide(.keyUp, key(18, down: false, .maskAlternate))
        XCTAssertTrue(released.takes)
        XCTAssertEqual(released.report?.phase, .release)
        XCTAssertFalse(filter.decide(.keyUp, key(18, down: false, [])).takes)
    }

    func testKeysThatAreNoShortcutPassOn() {
        var filter = ShortcutFilter()
        filter.wanted = [ShortcutChord(trigger: .key(18), modifiers: [.option])]
        let typed = filter.decide(.keyDown, key(18, down: true, []))
        XCTAssertFalse(typed.takes)
        XCTAssertNil(typed.report)
        XCTAssertFalse(filter.decide(.keyDown, key(18, down: true, [], isRepeat: true)).takes)
        filter.reportsOtherKeys = true
        XCTAssertEqual(filter.decide(.keyDown, key(0, down: true, [])).report?.chord, ShortcutChord(trigger: .key(0)))
    }

    /// Letting go of ⌥ first ends the repeats, but the key that is still down doesn't start typing.
    func testLettingGoOfTheModifierFirstTypesNothing() {
        var filter = ShortcutFilter()
        filter.wanted = [ShortcutChord(trigger: .key(18), modifiers: [.option])]
        XCTAssertTrue(filter.decide(.keyDown, key(18, down: true, .maskAlternate)).takes)
        let held = filter.decide(.keyDown, key(18, down: true, [], isRepeat: true))
        XCTAssertTrue(held.takes)
        XCTAssertNil(held.report)
        XCTAssertTrue(filter.decide(.keyUp, key(18, down: false, [])).takes)
    }

    func testAppSwitcherGetsShortcutKeys() {
        let quit = ShortcutChord(trigger: .key(12), modifiers: [.command])
        var filter = ShortcutFilter()
        filter.wanted = [quit]
        XCTAssertTrue(filter.decide(.keyDown, key(12, down: true, .maskCommand)).takes)
        XCTAssertTrue(filter.decide(.keyUp, key(12, down: false, .maskCommand)).takes)
        XCTAssertFalse(filter.decide(.keyDown, key(48, down: true, .maskCommand)).takes)
        XCTAssertFalse(filter.decide(.keyDown, key(12, down: true, .maskCommand)).takes)
        XCTAssertFalse(filter.decide(.flagsChanged, key(55, down: false, [])).takes)
        XCTAssertTrue(filter.decide(.keyDown, key(12, down: true, .maskCommand)).takes)
    }

    /// One ⌘Tab switched every shortcut off when none of them used ⌘: nothing told that ⌘ was let go.
    func testEveryKeyShortcutHearsWhenTheAppSwitcherCloses() {
        let flagsChanged = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        XCTAssertNotEqual(ShortcutTap.mask(for: [ShortcutChord(trigger: .key(38), modifiers: [.option])]) & flagsChanged, 0)
        XCTAssertEqual(ShortcutTap.mask(for: [ShortcutChord(trigger: .mouseButton(4))]) & flagsChanged, 0)
        XCTAssertEqual(ShortcutTap.mask(for: []), 0)
    }

    /// Holding ⌥J until an app without shortcuts comes to the front must not type "∆∆∆" there.
    func testHeldKeyStaysTakenAfterItsShortcutIsGone() {
        let optionJ = ShortcutChord(trigger: .key(38), modifiers: [.option])
        var filter = ShortcutFilter()
        filter.wanted = [optionJ]
        XCTAssertTrue(filter.decide(.keyDown, key(38, down: true, .maskAlternate)).takes)
        filter.wanted = []
        XCTAssertEqual(filter.held, [.key(38)])
        XCTAssertTrue(filter.decide(.keyDown, key(38, down: true, .maskAlternate, isRepeat: true)).takes)
        XCTAssertTrue(filter.decide(.keyUp, key(38, down: false, .maskAlternate)).takes)
        XCTAssertTrue(filter.held.isEmpty)
        XCTAssertFalse(filter.decide(.keyDown, key(38, down: true, .maskAlternate)).takes)
    }

    func testForgettingPressesNamesTheirShortcuts() {
        let optionJ = ShortcutChord(trigger: .key(38), modifiers: [.option])
        var filter = ShortcutFilter()
        filter.wanted = [optionJ]
        _ = filter.decide(.keyDown, key(38, down: true, .maskAlternate))
        XCTAssertEqual(filter.forgetPresses(), [optionJ])
        XCTAssertTrue(filter.held.isEmpty)
        XCTAssertEqual(filter.forgetPresses(), [])
    }

    func testModifiersMatchMacOSHotkeys() {
        XCTAssertEqual(KeyboardLayerModifiers.hyper.carbonFlags, 0x1B00)
        XCTAssertEqual(KeyboardLayerModifiers([.option]).carbonFlags, 0x0800)
    }
}
