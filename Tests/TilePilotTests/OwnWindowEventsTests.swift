#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

@MainActor
final class OwnWindowEventsTests: XCTestCase {
    func testTilePilotsOwnWindowReportsEachMoveResizeAndCloseAtOnce() {
        _ = NSApplication.shared
        let window = makeWindow([.titled, .closable, .resizable])
        let observer = WindowEventObserver()
        var frames: [CGRect] = []
        var closed: [Int] = []
        observer.onFrameChange = { id, frame in
            XCTAssertEqual(id, window.windowNumber)
            frames.append(frame)
        }
        observer.onWindowClose = { closed.append($0) }
        observer.observe(pids: [getpid()])
        observer.observe(pids: [getpid()])

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        window.setFrameOrigin(CGPoint(x: 40, y: 50))
        XCTAssertEqual(frames, [CGRect(x: 40, y: primaryHeight - 50 - window.frame.height, width: window.frame.width, height: window.frame.height)])

        window.setFrame(CGRect(x: 40, y: 50, width: 400, height: 300), display: false)
        XCTAssertEqual(frames.last, CGRect(x: 40, y: primaryHeight - 350, width: 400, height: 300))

        window.close()
        XCTAssertEqual(closed, [window.windowNumber])
    }

    func testOutlinePanelsAndUnobservedWindowsStayQuiet() {
        _ = NSApplication.shared
        let outline = makeWindow([.borderless])
        let window = makeWindow([.titled])
        let observer = WindowEventObserver()
        var events = 0
        observer.onFrameChange = { _, _ in events += 1 }
        observer.observe(pids: [getpid()])

        outline.setFrameOrigin(CGPoint(x: 40, y: 50))
        XCTAssertEqual(events, 0, "An outline that followed itself would never stop")

        observer.observe(pids: [])
        window.setFrameOrigin(CGPoint(x: 40, y: 50))
        XCTAssertEqual(events, 0)
    }

    func testOutlineOfTilePilotsOwnWindowIsAttachedToIt() {
        _ = NSApplication.shared
        let window = makeWindow([.titled], of: ShownWindow.self)
        let outline = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        outline.isReleasedWhenClosed = false

        WindowBadgeOverlayController.attach(outline, toOwnWindow: 0)
        XCTAssertNil(outline.parent, "Another app's window can't have one")

        WindowBadgeOverlayController.attach(outline, toOwnWindow: window.windowNumber)
        WindowBadgeOverlayController.attach(outline, toOwnWindow: window.windowNumber)
        XCTAssertTrue(outline.parent === window)
        XCTAssertEqual(window.childWindows?.count, 1)
        window.removeChildWindow(outline)
        outline.orderOut(nil)
    }

    private func makeWindow(_ style: NSWindow.StyleMask, of type: NSWindow.Type = NSWindow.self) -> NSWindow {
        let window = type.init(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}

private final class ShownWindow: NSWindow {
    override var isVisible: Bool { true }
}
#endif
