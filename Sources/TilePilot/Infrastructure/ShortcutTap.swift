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
    private var wanted: Set<ShortcutChord> = []
    private var reportsOtherKeys = false
    /// Presses that were taken, so their repeats, drags, and releases stay away from the app too.
    private var taken: [ShortcutChord.Trigger: ShortcutChord] = [:]
    private var appSwitcher = AppSwitcherWatch() {
        didSet {
            guard appSwitcher.isOpen != oldValue.isOpen, let appSwitcherHandler else { return }
            let isOpen = appSwitcher.isOpen
            DispatchQueue.main.async { appSwitcherHandler(isOpen) }
        }
    }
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
            wanted = chords
            reportsOtherKeys = otherKeys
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
            lock.withLock { taken = [:] }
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
            defer { (self.tap, self.source, self.runLoop, taken, appSwitcher) = (nil, nil, nil, [:], AppSwitcherWatch()) }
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
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            taken = [:]
            appSwitcher = AppSwitcherWatch()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown, .keyUp:
            guard let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return false }
            if type == .keyUp { return release(.key(code)) }
            guard event.getIntegerValueField(.keyboardEventAutorepeat) != 0 else { return press(.key(code), event.flags) }
            guard let chord = taken[.key(code)] else { return false }
            // Letting go of a modifier ends the repeats, though the key still doesn't type.
            if KeyboardLayerModifiers(event.flags) == chord.modifiers { report(chord, .stillHeld) }
            return true
        case .flagsChanged:
            appSwitcher.modifiersChanged(to: KeyboardLayerModifiers(event.flags))
            return false
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            // Clicks TilePilot makes itself go on to the app.
            guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return false }
            let button = ShortcutChord.Trigger.mouseButton(Int(event.getIntegerValueField(.mouseEventButtonNumber)) + 1)
            switch type {
            case .otherMouseDown: return press(button, event.flags)
            case .otherMouseUp: return release(button)
            default: return taken[button] != nil
            }
        default:
            return false
        }
    }

    private func press(_ trigger: ShortcutChord.Trigger, _ flags: CGEventFlags) -> Bool {
        let chord = ShortcutChord(trigger: trigger, modifiers: KeyboardLayerModifiers(flags))
        guard wanted.contains(chord), !appSwitcher.isOpen else {
            taken[trigger] = nil
            appSwitcher.press(chord)
            if reportsOtherKeys { report(chord, .press) }
            return false
        }
        taken[trigger] = chord
        report(chord, .press)
        return true
    }

    private func release(_ trigger: ShortcutChord.Trigger) -> Bool {
        guard let chord = taken.removeValue(forKey: trigger) else { return false }
        report(chord, .release)
        return true
    }

    private func report(_ chord: ShortcutChord, _ phase: Phase) {
        guard let handler else { return }
        DispatchQueue.main.async { handler(chord, phase) }
    }
}
