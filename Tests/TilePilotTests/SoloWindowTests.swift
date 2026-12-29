#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

final class SoloWindowTests: XCTestCase {
    private func window(_ id: Int, focused: Bool = false, visible: Bool = true, display: Int = 1,
                        space: Int = 1, subrole: String = "AXStandardWindow", fullscreen: Bool = false,
                        pid: Int = 25) -> WindowState {
        WindowState(id: id, pid: pid, app: "Reader", space: space, display: display,
                    frameX: 80, frameY: 60, frameW: 420, frameH: 342, floating: true,
                    hasAXReference: true, canMove: true, canResize: false, title: "Document",
                    role: "AXWindow", subrole: subrole, focused: focused, isVisible: visible,
                    isMinimized: false, isHidden: false, hasWindowServerMatch: true,
                    source: .live, isNativeFullscreen: fullscreen)
    }

    func testMenuTargetSurvivesFocusLossButNeverSubstitutesAnotherWindow() {
        let target = SoloMenuTarget(windowID: 1, pid: 25)
        let space = SpaceState(index: 1, label: nil, displayId: 1, focused: true, visible: true,
                               layout: "float", windowCount: 2, source: .live)
        let other = window(2, focused: true)
        XCTAssertEqual(target.resolve(in: [other, window(1)], spaces: [space])?.id, 1)
        XCTAssertNil(target.resolve(in: [other], spaces: [space]))
        XCTAssertNil(target.resolve(in: [window(1, pid: 99)], spaces: [space]))
        XCTAssertNil(target.resolve(in: [window(1, visible: false)], spaces: [space]))
        XCTAssertNil(target.resolve(in: [window(1, space: 2)], spaces: [space]))
    }

    func testCenterUsesOffsetWorkAreaAndNeverShrinks() {
        let area = CGRect(x: -1640, y: -710, width: 1000, height: 600)
        let normal = CGSize(width: 420, height: 342)
        XCTAssertEqual(SoloWindowPlanner.origin(for: normal, in: area), CGPoint(x: -1350, y: -581))
        let large = CGSize(width: 1280, height: 800)
        let origin = SoloWindowPlanner.origin(for: large, in: area)
        XCTAssertEqual(origin, CGPoint(x: -1780, y: -710))
        XCTAssertEqual(CGRect(origin: origin, size: large).midX, area.midX)
    }

    func testManualResizeCannotBeReversedByReattachingATile() {
        let original = CGRect(x: 0, y: 28, width: 550, height: 802)
        XCTAssertTrue(SoloWindowPlanner.sameTile(original, original))
        XCTAssertFalse(SoloWindowPlanner.sameTile(original, original.offsetBy(dx: 450, dy: 0)))
        XCTAssertFalse(SoloWindowPlanner.sameSize(original.size, CGSize(width: 551, height: 802)))
        XCTAssertFalse(SoloWindowPlanner.sameSize(original.size, CGSize(width: 550, height: 790)))
    }

    func testFollowsOnlyEligibleWindowsOnTheCurrentDesktop() {
        let current = window(1)
        func result(_ other: WindowState, follow: Bool = true) -> SoloWindowPlanner.Decision {
            SoloWindowPlanner.decision(current: current, windows: [current, other], frontPID: other.pid, followFocus: follow)
        }
        XCTAssertEqual(result(window(2, focused: true)), .follow(2))
        XCTAssertEqual(result(window(2, focused: true, pid: 42)), .follow(2))
        XCTAssertEqual(result(window(2, focused: true), follow: false), .leave)
        XCTAssertEqual(result(window(2, focused: true, space: 2)), .leave)
        XCTAssertEqual(result(window(2, focused: true, display: 2)), .leave)
        XCTAssertEqual(result(window(2, focused: true, subrole: "AXDialog")), .stay)
        XCTAssertEqual(result(window(2, focused: true, subrole: "AXDialog", pid: 42)), .leave)
        XCTAssertTrue(SoloWindowPlanner.eligible(current)) // Fixed-size windows work.
        XCTAssertFalse(SoloWindowPlanner.eligible(window(2, fullscreen: true)))
    }

    func testClosingHidingOrReusingTheIDEndsSolo() {
        let current = window(1)
        for changed in [[], [window(1, visible: false)], [window(1, pid: 52)], [window(1, space: 2)],
                        [window(1, fullscreen: true)], [window(2, focused: true)]] {
            XCTAssertEqual(SoloWindowPlanner.decision(current: current, windows: changed, frontPID: current.pid, followFocus: true), .leave)
        }
    }

    private func wire(_ id: Int = 99, onScreen: Bool = true) -> WindowState {
        WindowState(id: id, pid: 784, app: "Wire", space: 2, display: 2,
                    frameX: -959, frameY: -1718, frameW: 1134, frameH: 1075, floating: false,
                    hasAXReference: false, canMove: false, canResize: false, title: "",
                    role: "", subrole: "", focused: false, isVisible: onScreen,
                    isMinimized: false, isHidden: false, hasWindowServerMatch: onScreen,
                    source: .live)
    }

    func testWireWithoutYabaiFocusUsesTheFrontAppAndIgnoresPreviousAppFocus() {
        let current = window(1, focused: true, display: 2, space: 2)
        let windows = [current, wire()]
        XCTAssertEqual(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 784)?.id, 99)
        XCTAssertEqual(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 784, accessibilityID: 99)?.id, 99)
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 784, accessibilityID: 1))
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 42))
        XCTAssertEqual(SoloWindowPlanner.decision(current: current, windows: windows, frontPID: 784, followFocus: true), .follow(99))
        XCTAssertEqual(SoloWindowPlanner.decision(current: wire(), windows: windows, frontPID: 784, followFocus: true), .stay)
        XCTAssertEqual(SoloWindowPlanner.decision(current: current, windows: windows, frontPID: 784, followFocus: false), .leave)
    }

    func testWireCentersOnlyWithAnUntransformedAccessibilityFrame() {
        let frame = CGRect(x: -959, y: -1718, width: 1134, height: 1075)
        XCTAssertEqual(SoloWindowPosition.placement(for: wire(), accessibilityFrame: frame, visible: frame), .center(frame))
        XCTAssertEqual(SoloWindowPosition.placement(for: wire(), accessibilityFrame: nil, visible: frame), .inPlace)
        XCTAssertNil(SoloWindowPosition.placement(for: wire(), accessibilityFrame: frame, visible: frame.offsetBy(dx: 800, dy: 0)))
        XCTAssertNil(SoloWindowPosition.placement(for: wire(onScreen: false), accessibilityFrame: nil, visible: frame))
        XCTAssertNil(SoloWindowPosition.placement(for: window(1, fullscreen: true), accessibilityFrame: frame, visible: frame))
    }

    func testLimitedWindowFocusRequiresAnExactIDOrOneUnambiguousVisibleWindow() {
        let windows = [wire(), wire(100)]
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 784))
        XCTAssertEqual(SoloWindowPlanner.focusedWindow(in: windows, frontPID: 784, accessibilityID: 100)?.id, 100)
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: [wire(onScreen: false)], frontPID: 784))
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: [wire(), window(101, subrole: "AXDialog", pid: 784)], frontPID: 784))
        XCTAssertNil(SoloWindowPlanner.focusedWindow(in: [window(5)], frontPID: 25))
    }

    func testEscapeDismissesOnceAndConsumesItsReleaseEvenAfterSoloEnds() {
        var key = SoloEscapeKey()
        XCTAssertEqual(key.handle(.keyDown, keyCode: 53, flags: .maskAlphaShift, isRepeat: false, canDismiss: true), .dismiss)
        XCTAssertEqual(key.handle(.keyDown, keyCode: 53, flags: [], isRepeat: true, canDismiss: false), .consume)
        XCTAssertEqual(key.handle(.keyDown, keyCode: 3, flags: [], isRepeat: false, canDismiss: false), .pass)
        XCTAssertEqual(key.handle(.keyUp, keyCode: 53, flags: .maskShift, isRepeat: false, canDismiss: false), .consume)
        XCTAssertFalse(key.awaitingRelease)
        XCTAssertEqual(key.handle(.keyDown, keyCode: 53, flags: [], isRepeat: false, canDismiss: false), .pass)
        XCTAssertEqual(key.handle(.keyUp, keyCode: 53, flags: [], isRepeat: false, canDismiss: false), .pass)
    }

    func testOtherKeysModifiedEscapeAndExistingRepeatsPassThrough() {
        var key = SoloEscapeKey()
        for flags: CGEventFlags in [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn, [.maskCommand, .maskAlternate]] {
            XCTAssertEqual(key.handle(.keyDown, keyCode: 53, flags: flags, isRepeat: false, canDismiss: true), .pass)
            XCTAssertEqual(key.handle(.keyUp, keyCode: 53, flags: [], isRepeat: false, canDismiss: true), .pass)
        }
        XCTAssertEqual(key.handle(.keyDown, keyCode: 53, flags: [], isRepeat: true, canDismiss: true), .pass)
        XCTAssertEqual(key.handle(.keyDown, keyCode: 36, flags: [], isRepeat: false, canDismiss: true), .pass)
        XCTAssertFalse(key.awaitingRelease)
    }

    func testPeekWhenOptionRemainsHeldAfterTheShortcut() {
        var settings = SoloWindowSettings()
        XCTAssertFalse(settings.shouldPeek(with: [.control, .option]))
        XCTAssertTrue(settings.shouldPeek(with: .option))
        XCTAssertTrue(settings.shouldPeek(with: [.capsLock, .option]))
        for extra in [NSEvent.ModifierFlags.command, .shift, .function] {
            XCTAssertFalse(settings.shouldPeek(with: [.option, extra]))
        }
        XCTAssertFalse(settings.shouldPeek(with: []))
        settings.peek = false
        XCTAssertFalse(settings.shouldPeek(with: .option))
    }

    func testSettingsRoundTripAndReset() throws {
        let suite = "SoloWindowTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = SoloWindowSettings(color: .tiledDefault, opacity: 0.65, allDisplays: true, peek: false, followFocus: false)
        custom.save(to: defaults)
        XCTAssertEqual(SoloWindowSettings.load(from: defaults), custom)
        ReleaseDefaultsService().currentProfile().userState.soloWindow.save(to: defaults)
        XCTAssertEqual(SoloWindowSettings.load(from: defaults), SoloWindowSettings())
    }

    @MainActor
    func testFirstBackdropClickDismissesWithoutTakingFocus() throws {
        _ = NSApplication.shared
        var clicks = 0
        let panel = BackdropPanel { clicks += 1 }
        defer { panel.close() }
        let view = try XCTUnwrap(panel.contentView)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
                                                    modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(view.acceptsFirstMouse(for: click))
        view.mouseDown(with: click)
        XCTAssertEqual(clicks, 1)
    }

    @MainActor
    func testActionCanBeAssignedToShortcutAndKeyboardLayer() throws {
        let model = AppModel()
        let feature = try XCTUnwrap(model.featureDefinitions.first { $0.id == AppModel.soloWindowFeatureID })
        let command = try XCTUnwrap(feature.preferredCommand)
        XCTAssertEqual(command, "/usr/bin/open -g \"tilepilot://feature/action.solo-window\"")
        let bindings = ReleaseDefaultsService().currentProfile().configState.managedShortcuts
        let soloLines = bindings.split(separator: "\n").filter { $0.hasSuffix(command) }.map(String.init)
        XCTAssertEqual(soloLines, ["ctrl + alt - f : " + command])
        XCTAssertTrue(bindings.contains("# TILEPILOT_FEATURE action.solo-window\nctrl + alt - f : " + command))
        XCTAssertEqual(KeyboardLayerActionCatalog.placement(featureID: feature.id.rawValue, group: feature.group).category, .windows)
    }
}
#endif
