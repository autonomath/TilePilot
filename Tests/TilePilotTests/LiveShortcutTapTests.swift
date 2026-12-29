import CoreGraphics
import XCTest
@testable import TilePilot

/// Presses real keys, so it runs only when asked, on an unlocked Mac whose terminal has Accessibility
/// access:
///
///     TILEPILOT_LIVE_TESTS=1 DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter LiveShortcutTapTests
///
/// The key is ⌥F14, which nothing should use. What gets past the tap is caught before any app sees it.
@MainActor
final class LiveShortcutTapTests: XCTestCase {
    private let key: CGKeyCode = 107
    /// Function keys carry fn, as on a keyboard.
    private let flags: CGEventFlags = [.maskAlternate, .maskSecondaryFn]

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TILEPILOT_LIVE_TESTS"] == "1", "Presses keys. Set TILEPILOT_LIVE_TESTS=1 to run it.")
        try XCTSkipIf(LoginSession.screenIsLocked, "The Mac is locked.")
        try XCTSkipUnless(AXIsProcessTrusted(), "This terminal has no Accessibility access.")
    }

    /// Letting go of a shortcut's key after the shortcut is gone must not type it, and the tap goes away
    /// once nobody needs it.
    func testKeyStaysWithTheTapUntilItComesUp() async throws {
        let others = Net()
        try others.start()
        defer { others.stop() }
        let before = enabledTaps()
        let tap = ShortcutTap()
        var phases: [ShortcutTap.Phase] = []
        tap.setHandler { _, phase in phases.append(phase) }
        let chord = ShortcutChord(trigger: .key(UInt16(key)), modifiers: KeyboardLayerModifiers(flags))
        tap.listen(for: [chord])
        XCTAssertEqual(enabledTaps(), before + 1)

        press(down: true)
        await pause()
        press(down: true, repeats: true)
        await pause()
        // The shortcut is changed while its keys are down.
        tap.listen(for: [])
        XCTAssertEqual(enabledTaps(), before + 1, "The tap waits for the key to come up")
        for _ in 0..<3 {
            press(down: true, repeats: true)
            await pause()
        }
        press(down: false)
        await pause()
        await pause()

        XCTAssertEqual(phases, [.press, .stillHeld, .stillHeld, .stillHeld, .stillHeld, .release])
        XCTAssertEqual(others.caught, 0, "No app may see any of it")
        XCTAssertEqual(enabledTaps(), before, "No tap is left")
    }

    private func press(down: Bool, repeats: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return XCTFail("No event") }
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeats ? 1 : 0)
        event.post(tap: .cghidEventTap)
    }

    private func pause() async { try? await Task.sleep(for: .milliseconds(60)) }

    /// Taps of this process that can take events.
    private func enabledTaps() -> Int {
        var count: UInt32 = 0
        CGGetEventTapList(0, nil, &count)
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        CGGetEventTapList(count, &taps, &count)
        return taps.prefix(Int(count)).filter { $0.tappingProcess == getpid() && $0.enabled && $0.options == .defaultTap }.count
    }

    /// Sits behind every other tap and keeps the test's key from the apps.
    private final class Net {
        private(set) var caught = 0
        private var tap: CFMachPort?

        func start() throws {
            let callback: CGEventTapCallBack = { _, _, event, context in
                guard let context, event.getIntegerValueField(.keyboardEventKeycode) == 107 else { return Unmanaged.passUnretained(event) }
                Unmanaged<Net>.fromOpaque(context).takeUnretainedValue().caught += 1
                return nil
            }
            tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                eventsOfInterest: 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
            let port = try XCTUnwrap(tap)
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        }

        func stop() {
            if let tap { CFMachPortInvalidate(tap) }
        }
    }
}
