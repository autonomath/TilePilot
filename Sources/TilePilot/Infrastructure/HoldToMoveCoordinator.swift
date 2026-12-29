import AppKit
import ApplicationServices
import Foundation

/// Hold to Move & Resize: holding the move or resize keys and moving the pointer moves or resizes
/// the window that was under the pointer when it started. Nothing is clicked, so a listen-only tap
/// is enough and every key and pointer event still reaches its app.
@MainActor
final class HoldToMoveCoordinator {
    /// Runs once a window has been grabbed and before it moves; TilePilot floats tiled windows here.
    var prepareWindow: ((Int) async -> Void)?
    /// Runs after a window stops following the pointer.
    var onFinish: (() -> Void)?

    private enum Phase {
        case idle
        /// The keys are held; the window is grabbed once the pointer travels far enough.
        case waiting(anchor: CGPoint)
        case grabbing
        case moving
        /// Nothing to grab, or a click ended the move. Waits for the keys to change.
        case ignoring
    }

    private let mover = HoldToMoveWindowMover()
    private var settings = HoldToMoveSettings.default
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var heldMode: HoldToMoveMode?
    private var phase: Phase = .idle
    /// Bumped whenever a grab ends, so late answers from the mover's queue are dropped.
    private var grabGeneration = 0
    private var appNapActivity: NSObjectProtocol?

    /// Whether a window is being grabbed or is following the pointer right now.
    var isMovingWindow: Bool {
        switch phase {
        case .grabbing, .moving: return true
        case .idle, .waiting, .ignoring: return false
        }
    }

    /// Applies new settings. Returns false when the event tap can't start, which happens without
    /// Accessibility access. Checking that access never prompts.
    func configure(_ newSettings: HoldToMoveSettings) -> Bool {
        finishMove()
        heldMode = nil
        phase = .idle
        updateAppNapActivity()
        settings = newSettings
        let needsTap = newSettings.enabled && !(newSettings.moveKeys.isEmpty && newSettings.resizeKeys.isEmpty)
        guard needsTap else {
            removeEventTap()
            return true
        }
        return eventTap != nil || installEventTap()
    }

    private func installEventTap() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let coordinator = Unmanaged<HoldToMoveCoordinator>.fromOpaque(userInfo).takeUnretainedValue()
                MainActor.assumeIsolated { coordinator.handle(type, event) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        ) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        return true
    }

    private func removeEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .flagsChanged, .mouseMoved:
            // Every pointer event carries the held keys too, so a release missed during sleep or a
            // lock ends the move on the next movement.
            let mode = settings.mode(for: event.flags)
            if mode != heldMode { keysChanged(to: mode, at: event.location) }
            if type == .mouseMoved, heldMode != nil { pointerMoved(to: event.location) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // The click belongs to the app, or to yabai's own click-drag. It ends this move.
            guard heldMode != nil else { return }
            finishMove()
            phase = .ignoring
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
        default:
            break
        }
    }

    private func keysChanged(to mode: HoldToMoveMode?, at location: CGPoint) {
        finishMove()
        heldMode = mode
        phase = mode == nil ? .idle : .waiting(anchor: location)
        updateAppNapActivity()
    }

    private func pointerMoved(to location: CGPoint) {
        switch phase {
        case .waiting(let anchor):
            guard let heldMode,
                  hypot(location.x - anchor.x, location.y - anchor.y) >= CGFloat(settings.startThreshold) else {
                return
            }
            grab(mode: heldMode, anchor: anchor)
            mover.follow(location)
        case .grabbing, .moving:
            mover.follow(location)
        case .idle, .ignoring:
            break
        }
    }

    private func grab(mode: HoldToMoveMode, anchor: CGPoint) {
        grabGeneration += 1
        let generation = grabGeneration
        phase = .grabbing
        // Window outlines are TilePilot panels lying right on top of their windows; look through them.
        let clickThroughWindows = Set(NSApp.windows.filter { $0.isVisible && $0.ignoresMouseEvents }.map(\.windowNumber))
        mover.grab(
            mode: mode,
            at: anchor,
            lookingThrough: clickThroughWindows,
            bringToFront: settings.bringsWindowToFront
        ) { [weak self] windowID in
            guard let self, self.grabGeneration == generation else { return }
            guard let windowID else {
                self.phase = .ignoring
                return
            }
            self.phase = .moving
            Task { [weak self] in
                await self?.prepareWindow?(windowID)
                guard let self, self.grabGeneration == generation else { return }
                self.mover.startFollowing()
            }
        }
    }

    /// Lets go of the grabbed window, if any.
    private func finishMove() {
        guard isMovingWindow else { return }
        grabGeneration += 1
        phase = .idle
        mover.release()
        onFinish?()
    }

    /// App Nap would delay the pointer events while the keys are held.
    private func updateAppNapActivity() {
        if heldMode != nil, appNapActivity == nil {
            appNapActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Hold to Move & Resize"
            )
        } else if heldMode == nil, let activity = appNapActivity {
            ProcessInfo.processInfo.endActivity(activity)
            appNapActivity = nil
        }
    }
}

/// Does the Accessibility work for Hold to Move & Resize on its own queue, so a slow or hung app
/// can't stall TilePilot. Pointer positions arriving while a write is under way collapse into the
/// newest one, so the window never lags behind a backlog.
final class HoldToMoveWindowMover: @unchecked Sendable {
    private struct Grab {
        let window: AXUIElement
        let mode: HoldToMoveMode
        let anchor: CGPoint
        let startFrame: CGRect
        var sides: HoldToMoveResizeSides
        var isFollowing = false
    }

    /// Slow apps get this long to answer each Accessibility call.
    private static let messagingTimeout: Float = 0.25

    private let queue = DispatchQueue(label: "com.klode.tilepilot.hold-to-move", qos: .userInteractive)
    private let newestPointerLock = NSLock()
    /// Set from the main thread, taken by the queue. Guarded by `newestPointerLock`.
    private var newestPointer: CGPoint?
    // Used on `queue` only.
    private var grabbed: Grab?
    private var pointer: CGPoint?

    /// Finds the window under `anchor` and reads its real frame. Reports the window's ID, or nil
    /// when nothing there can be moved (or resized) through Accessibility.
    func grab(
        mode: HoldToMoveMode,
        at anchor: CGPoint,
        lookingThrough skippedWindowNumbers: Set<Int>,
        bringToFront: Bool,
        completion: @escaping @MainActor (Int?) -> Void
    ) {
        queue.async { [self] in
            grabbed = nil
            pointer = nil
            var grabbedWindowID: Int?
            if let target = Self.windowUnder(anchor, skipping: skippedWindowNumbers),
               let window = Self.accessibilityWindow(id: target.windowID, pid: target.pid),
               Self.canChange(window, mode: mode),
               let frame = AccessibilityWindowFrames.frame(of: window),
               // The window server's frames move during Mission Control and Show Desktop; the real
               // frame must be under the pointer too.
               frame.contains(anchor) {
                if bringToFront { Self.bringToFront(window, pid: target.pid) }
                grabbed = Grab(
                    window: window,
                    mode: mode,
                    anchor: anchor,
                    startFrame: frame,
                    sides: HoldToMoveResizeSides(pointer: anchor, in: frame)
                )
                grabbedWindowID = target.windowID
            }
            let result = grabbedWindowID
            Task { @MainActor in completion(result) }
        }
    }

    /// Starts writing frames: the window catches up with the pointer right away.
    func startFollowing() {
        queue.async { [self] in
            grabbed?.isFollowing = true
            writeNewestFrame()
        }
    }

    func follow(_ location: CGPoint) {
        newestPointerLock.lock()
        let writeIsQueued = newestPointer != nil
        newestPointer = location
        newestPointerLock.unlock()
        guard !writeIsQueued else { return }
        queue.async { [self] in writeNewestFrame() }
    }

    func release() {
        queue.async { [self] in
            grabbed = nil
            pointer = nil
            newestPointerLock.lock()
            newestPointer = nil
            newestPointerLock.unlock()
        }
    }

    private func writeNewestFrame() {
        newestPointerLock.lock()
        if let newestPointer { pointer = newestPointer }
        newestPointer = nil
        newestPointerLock.unlock()
        guard var grabbed, grabbed.isFollowing, let pointer else { return }
        let delta = CGVector(dx: pointer.x - grabbed.anchor.x, dy: pointer.y - grabbed.anchor.y)
        switch grabbed.mode {
        case .move:
            Self.setOrigin(HoldToMovePlanner.movedFrame(grabbed.startFrame, by: delta).origin, of: grabbed.window)
        case .resize:
            grabbed.sides.decide(from: delta)
            self.grabbed = grabbed
            let frame = HoldToMovePlanner.resizedFrame(grabbed.startFrame, sides: grabbed.sides, by: delta)
            let movesOrigin = grabbed.sides.left == true || grabbed.sides.top == true
            if movesOrigin { Self.setOrigin(frame.origin, of: grabbed.window) }
            Self.setSize(frame.size, of: grabbed.window)
            if movesOrigin, let accepted = Self.size(of: grabbed.window), accepted != frame.size {
                Self.setOrigin(
                    HoldToMovePlanner.origin(forAcceptedSize: accepted, requested: frame, sides: grabbed.sides),
                    of: grabbed.window
                )
            }
        }
    }

    /// The topmost ordinary window under the point, from the window server. The Dock and some apps
    /// cover whole displays with clear windows on higher layers, so only layer 0 counts. TilePilot's
    /// own windows don't move this way.
    private static func windowUnder(_ point: CGPoint, skipping skippedWindowNumbers: Set<Int>) -> (windowID: Int, pid: pid_t)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let windowID = info[kCGWindowNumber as String] as? Int,
                  !skippedWindowNumbers.contains(windowID),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(point) else {
                continue
            }
            return pid == getpid() ? nil : (windowID, pid)
        }
        return nil
    }

    private static func accessibilityWindow(id: Int, pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement],
              let window = windows.first(where: { AccessibilityWindowFrames.windowID(of: $0) == id }) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(window, messagingTimeout)
        return window
    }

    /// Full-screen windows stay put, and so do windows whose app won't let them move or resize.
    private static func canChange(_ window: AXUIElement, mode: HoldToMoveMode) -> Bool {
        var fullScreen: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreen) == .success,
           (fullScreen as? Bool) == true {
            return false
        }
        let attribute = mode == .move ? kAXPositionAttribute : kAXSizeAttribute
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func bringToFront(_ window: AXUIElement, pid: pid_t) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    private static func setOrigin(_ origin: CGPoint, of window: AXUIElement) {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func setSize(_ size: CGSize, of window: AXUIElement) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    private static func size(of window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }
}
