import AppKit
import ApplicationServices
import Foundation

/// Focuses, moves, resizes, minimizes, and closes windows through macOS itself.
///
/// Each call waits on the window's app, which may be busy, so it runs off the main thread with a
/// time limit. TilePilot's own windows are the exception: AppKit wants those on the main thread.
enum WindowControl {
    private static let queue = DispatchQueue(label: "TilePilot.WindowControl", qos: .userInitiated, attributes: .concurrent)
    private static let timeout: Float = 1

    /// Brings a window forward and gives it the keyboard, restoring it first when it is minimized
    /// or its app is hidden. macOS switches desktops along the way when the window is on another.
    /// Without `waits`, it returns once the request is out.
    static func focus(windowID: Int, pid: Int, waits: Bool = true) async -> CommandResult {
        if let own = await ownWindow(windowID, pid, "focus", { window in
            window.deminiaturize(nil)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }) { return own }
        return await run("focus window \(windowID)") {
            let pid = pid_t(pid)
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, timeout)
            if bool(app, kAXHiddenAttribute) == true {
                AXUIElementSetAttributeValue(app, kAXHiddenAttribute as CFString, kCFBooleanFalse)
            }
            let window = WindowAttributeReader.shared.element(windowID: windowID, pid: pid)
            if let window {
                AXUIElementSetMessagingTimeout(window, timeout)
                if bool(window, kAXMinimizedAttribute) == true {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
            }
            if !WindowServer.focus(windowID: windowID, pid: pid) {
                NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
            }
            if let window {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            guard waits else { return nil }
            // The app comes forward a moment later. Its window list tells which window has focus.
            for attempt in 0..<20 {
                if WindowServer.frontmostPID() == pid {
                    guard window != nil, let focused = SoloWindowPosition.focusedElement(pid: pid),
                          let focusedID = AccessibilityWindowFrames.windowID(of: focused), focusedID > 0, focusedID != windowID,
                          // A sheet, such as a save dialog, has the keyboard on behalf of its window.
                          WindowAttributeReader.parentWindow(of: focused).flatMap(AccessibilityWindowFrames.windowID(of:)) != windowID else {
                        return nil
                    }
                    if attempt == 8, let window {
                        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                        AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    }
                }
                usleep(15_000)
            }
            return WindowServer.frontmostPID() == pid ? "The app came forward with another window." : "The app didn’t come forward."
        }
    }

    /// Puts a window in front without moving the keyboard to it.
    static func raise(windowID: Int, pid: Int) async -> CommandResult {
        if let own = await ownWindow(windowID, pid, "raise", { $0.orderFrontRegardless() }) { return own }
        return await act("raise", windowID, pid) { window in
            AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success ? nil : "The app refused to raise it."
        }
    }

    static func setMinimized(_ minimized: Bool, windowID: Int, pid: Int) async -> CommandResult {
        let name = minimized ? "minimize" : "restore"
        if let own = await ownWindow(windowID, pid, name, { window in
            if minimized { window.miniaturize(nil) } else { window.deminiaturize(nil) }
        }) { return own }
        return await act(name, windowID, pid) { window in
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, minimized ? kCFBooleanTrue : kCFBooleanFalse) == .success
                ? nil
                : "The app refused to \(name) it."
        }
    }

    static func close(windowID: Int, pid: Int) async -> CommandResult {
        if let own = await ownWindow(windowID, pid, "close", { $0.performClose(nil) }) { return own }
        return await act("close", windowID, pid) { window in
            var button: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button) == .success,
                  let button, CFGetTypeID(button) == AXUIElementGetTypeID() else {
                return "The window has no close button."
            }
            return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success ? nil : "The close button didn’t respond."
        }
    }

    /// Moves a window and, when it allows, resizes it. Fails unless the window ends up where asked,
    /// give or take a few points. Its size is up to the app in the end.
    static func setFrame(_ frame: CGRect, windowID: Int, pid: Int) async -> CommandResult {
        if let own = await ownWindow(windowID, pid, "place", { window in
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            window.setFrame(CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height), display: true)
        }) { return own }
        let place = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        return await run("place window \(windowID) at \(place)") {
            guard let window = element(windowID, pid) else { return "The app doesn’t share this window." }
            guard canSet(kAXPositionAttribute, on: window) else { return "The window can’t be moved." }
            let canResize = canSet(kAXSizeAttribute, on: window)
            let app = AXUIElementCreateApplication(pid_t(pid))
            AXUIElementSetMessagingTimeout(app, timeout)
            // Some assistive apps turn on a mode in which windows glide to their frame, too slowly for
            // the size and position to land together.
            let glides = bool(app, "AXEnhancedUserInterface") == true
            if glides { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
            defer { if glides { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }

            if NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier == "com.apple.finder" {
                // Finder's move animation cancels a size set at the same time.
                setPosition(frame.origin, of: window)
                usleep(300_000)
            } else {
                // macOS keeps windows on their display, so a window may have to shrink before it can
                // move and can only take its full size once it is there.
                if canResize { setSize(frame.size, of: window) }
                setPosition(frame.origin, of: window)
            }
            var actual: CGRect?
            for _ in 0..<2 {
                if canResize { setSize(frame.size, of: window) }
                // Apps acknowledge before the new frame shows.
                for attempt in 0..<12 {
                    if attempt > 0 { usleep(10_000) }
                    actual = AccessibilityWindowFrames.frame(of: window)
                    guard let actual else { continue }
                    if isClose(actual, CGRect(origin: frame.origin, size: canResize ? frame.size : actual.size)) { return nil }
                }
            }
            // Many apps have a smallest size, and macOS stops a window at the edge of its display.
            // It is where it belongs all the same.
            guard let actual, isClose(actual, CGRect(origin: frame.origin, size: actual.size)) else {
                return "The window didn’t take that frame."
            }
            return nil
        }
    }

    /// Sends a window to a desktop, on any display, and waits until it is there.
    static func send(windowID: Int, toDesktop desktop: Int) async -> CommandResult {
        let name = "send window \(windowID) to desktop \(desktop)"
        let startedAt = Date()
        guard let space = WindowServer.desktops()?.spaces.first(where: { $0.index == desktop }) else {
            return result(name, startedAt: startedAt, failure: "Desktop \(desktop) doesn’t exist.")
        }
        if WindowServer.spaceIDs(ofWindow: windowID) == [space.id] { return result(name, startedAt: startedAt, failure: nil) }
        guard !space.isFullScreen else {
            return result(name, startedAt: startedAt, failure: "Desktop \(desktop) is a full-screen app.")
        }
        guard await WindowServer.requestMove(windowID: windowID, toSpace: space.id) else {
            return result(name, startedAt: startedAt, failure: "This version of macOS doesn’t allow it.")
        }
        for _ in 0..<25 {
            if WindowServer.spaceIDs(ofWindow: windowID).contains(space.id) {
                return result(name, startedAt: startedAt, failure: nil)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return result(name, startedAt: startedAt, failure: "macOS didn’t move the window.")
    }

    static func accessibilityIdentifier(windowID: Int, pid: Int) -> String? {
        guard let window = element(windowID, pid) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXIdentifier" as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func isClose(_ actual: CGRect, _ wanted: CGRect, tolerance: CGFloat = 8) -> Bool {
        abs(actual.minX - wanted.minX) <= tolerance && abs(actual.minY - wanted.minY) <= tolerance &&
            abs(actual.width - wanted.width) <= tolerance && abs(actual.height - wanted.height) <= tolerance
    }

    // MARK: - Running

    /// Runs `work` off the main thread. It returns what went wrong, or nil.
    private static func run(_ name: String, _ work: @escaping @Sendable () -> String?) async -> CommandResult {
        let startedAt = Date()
        guard AXIsProcessTrusted() else {
            return result(name, startedAt: startedAt, failure: "TilePilot needs Accessibility access.")
        }
        let failure: String? = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
        return result(name, startedAt: startedAt, failure: failure)
    }

    private static func act(_ name: String, _ windowID: Int, _ pid: Int, _ work: @escaping @Sendable (AXUIElement) -> String?) async -> CommandResult {
        await run("\(name) window \(windowID)") {
            guard let window = element(windowID, pid) else { return "The app doesn’t share this window." }
            return work(window)
        }
    }

    @MainActor
    private static func ownWindow(_ windowID: Int, _ pid: Int, _ name: String, _ work: @MainActor (NSWindow) -> Void) -> CommandResult? {
        guard pid == Int(getpid()) else { return nil }
        let startedAt = Date()
        let window = NSApp.window(withWindowNumber: windowID)
        if let window { work(window) }
        return result("\(name) window \(windowID)", startedAt: startedAt, failure: window == nil ? "The window is gone." : nil)
    }

    /// Shaped like a command's result so it shows up in the command log with everything else.
    static func result(_ name: String, startedAt: Date, failure: String?) -> CommandResult {
        CommandResult(
            command: "TilePilot \(name)",
            startedAt: startedAt,
            endedAt: Date(),
            exitStatus: failure == nil ? 0 : 1,
            stdout: "",
            stderr: failure ?? "",
            errorType: failure == nil ? .none : .nonZeroExit
        )
    }

    // MARK: - Accessibility

    private static func element(_ windowID: Int, _ pid: Int) -> AXUIElement? {
        guard let element = WindowAttributeReader.shared.element(windowID: windowID, pid: pid_t(pid)) else { return nil }
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? Bool
    }

    private static func canSet(_ attribute: String, on element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func setPosition(_ position: CGPoint, of window: AXUIElement) {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func setSize(_ size: CGSize, of window: AXUIElement) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }
}
