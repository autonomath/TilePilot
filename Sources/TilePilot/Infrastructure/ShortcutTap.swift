import AppKit
import ApplicationServices
import os

/// Follows ⌘Tab. While the app switcher is open, keys such as ⌘Q act on the app picked there.
struct AppSwitcherWatch: Sendable {
    private(set) var isOpen = false

    mutating func press(_ chord: ShortcutChord) {
        switch chord.trigger {
        case .key(48) where chord.modifiers.subtracting(.shift) == .command: isOpen = true
        case .key(53): isOpen = false
        default: break
        }
    }

    mutating func modifiersChanged(to modifiers: KeyboardLayerModifiers) {
        if !modifiers.contains(.command) { isOpen = false }
    }
}

/// Decides which presses are shortcuts, and so stay away from every app.
struct ShortcutFilter: Sendable {
    /// Every keyboard and app has presses of its own. TilePilot itself presses ⌃1 for macOS while the
    /// 1 of ⌥1 is still down.
    private struct Press: Hashable {
        let trigger: ShortcutChord.Trigger
        /// The process that sent it, or 0 for a real keyboard or mouse.
        let sender: Int64
    }

    var wanted: Set<ShortcutChord> = []
    /// Also reports presses that aren't wanted, without taking them.
    var reportsOtherKeys = false
    private(set) var appSwitcher = AppSwitcherWatch()
    /// Presses that were taken, so their repeats, drags, and releases stay away from the app too.
    private var taken: [Press: ShortcutChord] = [:]

    /// After a pause, nobody knows which keys were let go meanwhile.
    mutating func forgetPresses() {
        taken = [:]
        appSwitcher = AppSwitcherWatch()
    }

    /// Whether the event stays away from everyone else, and what TilePilot should know about it.
    mutating func decide(_ type: CGEventType, _ event: CGEvent) -> (takes: Bool, report: (chord: ShortcutChord, phase: ShortcutTap.Phase)?) {
        let sender = event.getIntegerValueField(.eventSourceUnixProcessID)
        switch type {
        case .keyDown, .keyUp:
            guard let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return (false, nil) }
            let key = Press(trigger: .key(code), sender: sender)
            if type == .keyUp { return release(key) }
            guard event.getIntegerValueField(.keyboardEventAutorepeat) != 0 else { return press(key, event.flags) }
            guard let chord = taken[key] else { return (false, nil) }
            // Letting go of a modifier ends the repeats, though the key still doesn't type.
            return (true, KeyboardLayerModifiers(event.flags) == chord.modifiers ? (chord, .stillHeld) : nil)
        case .flagsChanged:
            appSwitcher.modifiersChanged(to: KeyboardLayerModifiers(event.flags))
            return (false, nil)
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            // Clicks TilePilot makes itself go on to the app.
            guard sender != Int64(getpid()) else { return (false, nil) }
            let button = Press(trigger: .mouseButton(Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1), sender: sender)
            switch type {
            case .otherMouseDown: return press(button, event.flags)
            case .otherMouseUp: return release(button)
            default: return (taken[button] != nil, nil)
            }
        default:
            return (false, nil)
        }
    }

    private mutating func press(_ press: Press, _ flags: CGEventFlags) -> (Bool, (ShortcutChord, ShortcutTap.Phase)?) {
        let chord = ShortcutChord(trigger: press.trigger, modifiers: KeyboardLayerModifiers(flags))
        guard wanted.contains(chord), !appSwitcher.isOpen else {
            taken[press] = nil
            appSwitcher.press(chord)
            return (false, reportsOtherKeys ? (chord, .press) : nil)
        }
        taken[press] = chord
        return (true, (chord, .press))
    }

    private mutating func release(_ press: Press) -> (Bool, (ShortcutChord, ShortcutTap.Phase)?) {
        guard let chord = taken.removeValue(forKey: press) else { return (false, nil) }
        return (true, (chord, .release))
    }
}

/// Takes shortcuts before any app or other tool sees them. Wheel and side buttons come only this
/// way. It exists only while there are shortcuts, and runs on its own thread, so typing never waits
/// on TilePilot's main thread.
final class ShortcutTap: @unchecked Sendable {
    enum Phase: Sendable {
        case press
        /// The keyboard's own repeat while the keys stay down.
        case stillHeld
        case release
    }

    private static let logger = Logger(subsystem: "com.klode.tilepilot", category: "Shortcuts")

    private let lock = NSLock()
    // Guarded by lock: shared by the main thread and the tap thread.
    private var filter = ShortcutFilter()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var handler: (@MainActor (ShortcutChord, Phase) -> Void)?
    private var appSwitcherHandler: (@MainActor (Bool) -> Void)?
    // Main thread only.
    @MainActor private var watched: CGEventMask = 0
    @MainActor private(set) var needsAccessibility = false

    /// Called for each press, repeat, and release of a wanted shortcut.
    func setHandler(_ handler: @escaping @MainActor (ShortcutChord, Phase) -> Void) {
        lock.withLock { self.handler = handler }
    }

    /// Called as the app switcher opens and closes. No key is taken in between.
    func setAppSwitcherHandler(_ handler: @escaping @MainActor (Bool) -> Void) {
        lock.withLock { appSwitcherHandler = handler }
    }

    /// "otherKeys" also reports presses that aren't wanted, without taking them, so a row of presses
    /// ends when something else is typed.
    @MainActor
    func listen(for chords: Set<ShortcutChord>, otherKeys: Bool = false) {
        let mask = Self.mask(for: chords)
        if mask != watched { stop() }
        lock.withLock {
            filter.wanted = chords
            filter.reportsOtherKeys = otherKeys
        }
        watched = mask
        ensureRunning()
    }

    /// Starts the tap once Accessibility allows it, and turns it back on after macOS paused it.
    @MainActor
    func ensureRunning() {
        guard watched != 0 else {
            needsAccessibility = false
            return
        }
        // Never prompt here. A tap needs the Accessibility access the user already granted.
        needsAccessibility = !AXIsProcessTrusted()
        guard !needsAccessibility else {
            stop()
            return
        }
        guard let tap = lock.withLock({ self.tap }) else {
            start()
            return
        }
        if !CGEvent.tapIsEnabled(tap: tap) {
            lock.withLock { withFilter { $0.forgetPresses() } }
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private static func mask(for chords: Set<ShortcutChord>) -> CGEventMask {
        var types: Set<CGEventType> = []
        for chord in chords {
            switch chord.trigger {
            case .key: types.formUnion(chord.modifiers.contains(.command) ? [.keyDown, .keyUp, .flagsChanged] : [.keyDown, .keyUp])
            case .mouseButton: types.formUnion([.otherMouseDown, .otherMouseUp, .otherMouseDragged])
            }
        }
        return types.reduce(0) { $0 | (1 << $1.rawValue) }
    }

    @MainActor
    private func start() {
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<ShortcutTap>.fromOpaque(context).takeUnretainedValue()
            return owner.takes(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: watched, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            Self.logger.error("macOS refused the shortcut tap")
            return
        }
        lock.withLock {
            self.tap = tap
            self.source = source
        }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let current = CFRunLoopGetCurrent()
            lock.withLock {
                runLoop = current
                if let source = self.source { CFRunLoopAddSource(current, source, .commonModes) }
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "TilePilot Shortcuts"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    @MainActor
    private func stop() {
        let (tap, source, runLoop) = lock.withLock { () -> (CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
            defer { (self.tap, self.source, self.runLoop) = (nil, nil, nil) }
            withFilter { $0.forgetPresses() }
            return (self.tap, self.source, self.runLoop)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop {
            if let source { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
            CFRunLoopStop(runLoop)
        }
    }

    /// Runs on the tap thread. Returns whether the event stays away from everyone else.
    private func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            withFilter { $0.forgetPresses() }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let decision = withFilter { $0.decide(type, event) }
        if let report = decision.report, let handler {
            DispatchQueue.main.async { handler(report.chord, report.phase) }
        }
        return decision.takes
    }

    /// Call with the lock held. Says so when the app switcher opened or closed.
    private func withFilter<Result>(_ work: (inout ShortcutFilter) -> Result) -> Result {
        let wasOpen = filter.appSwitcher.isOpen
        let result = work(&filter)
        let isOpen = filter.appSwitcher.isOpen
        if isOpen != wasOpen, let appSwitcherHandler { DispatchQueue.main.async { appSwitcherHandler(isOpen) } }
        return result
    }
}
