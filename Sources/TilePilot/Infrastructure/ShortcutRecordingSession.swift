import AppKit
import ApplicationServices

/// A temporary capture that runs ahead of every other listener while the recording window is key.
@MainActor
final class ShortcutRecordingSession {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var localMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var window: NSWindow?
    private var pendingKeyDown: NSEvent?
    private var takenKeyCodes: Set<UInt16> = []
    private var requiresActiveApp = true
    private var takesMouseButtons = false
    private var pendingButtonDown: NSEvent?
    private var passesKey: ((NSEvent) -> Bool)?
    private var onRecord: ((NSEvent) -> Void)?
    private var onCancel: (() -> Void)?

    /// Returns whether already-assigned global shortcuts can also be captured. A non-activating
    /// panel is key while another app is active, so it passes `requiresActiveApp: false`.
    /// `passesKey` names key presses to leave alone, such as a keyboard layer's. `takesMouseButtons`
    /// also records the wheel and side buttons.
    func start(
        window: NSWindow?,
        requiresActiveApp: Bool = true,
        takesMouseButtons: Bool = false,
        passesKey: ((NSEvent) -> Bool)? = nil,
        onRecord: @escaping (NSEvent) -> Void,
        onCancel: @escaping () -> Void
    ) -> Bool {
        stop()
        self.window = window
        self.requiresActiveApp = requiresActiveApp
        self.takesMouseButtons = takesMouseButtons
        self.passesKey = passesKey
        self.onRecord = onRecord
        self.onCancel = onCancel

        let buttons: NSEvent.EventTypeMask = takesMouseButtons ? [.otherMouseDown, .otherMouseUp] : []
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: buttons.union([.keyDown, .keyUp])) { [weak self] event in
            guard let self, self.canCapture else { return event }
            return self.handle(event) ? nil : event
        }
        for (name, object) in [
            (NSApplication.didResignActiveNotification, nil as AnyObject?),
            (NSWindow.didResignKeyNotification, window),
            (NSWindow.willCloseNotification, window),
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onCancel?() }
            })
        }

        // Never ask for permission from recording. Without existing trust the
        // local monitor still records shortcuts delivered to TilePilot.
        guard AXIsProcessTrusted() else { return false }
        var mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        if takesMouseButtons { mask |= (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let session = Unmanaged<ShortcutRecordingSession>.fromOpaque(userInfo).takeUnretainedValue()
            let consumed = MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = session.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return false
                }
                guard session.canCapture, let keyEvent = NSEvent(cgEvent: event) else {
                    return false
                }
                return session.handle(keyEvent)
            }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        pendingKeyDown = nil
        pendingButtonDown = nil
        takenKeyCodes = []
        passesKey = nil
        onRecord = nil
        onCancel = nil
        window = nil
    }

    private var canCapture: Bool {
        onRecord != nil && (!requiresActiveApp || NSApp.isActive) && window?.isKeyWindow == true
    }

    /// Returns whether the event was taken, so no one else sees it.
    private func handle(_ event: NSEvent) -> Bool {
        if event.type == .otherMouseDown {
            pendingButtonDown = event
            return true
        }
        if event.type == .otherMouseUp {
            guard let recorded = pendingButtonDown, recorded.buttonNumber == event.buttonNumber else { return false }
            pendingButtonDown = nil
            onRecord?(recorded)
            return true
        }
        if event.type == .keyDown {
            // Repeats never get through: the shortcut that opened the window may still be held.
            if event.isARepeat { return true }
            if passesKey?(event) == true { return false }
            takenKeyCodes.insert(event.keyCode)
            if pendingKeyDown == nil { pendingKeyDown = event }
            return true
        }
        let wasTaken = takenKeyCodes.remove(event.keyCode) != nil
        if event.type == .keyUp, let recorded = pendingKeyDown, recorded.keyCode == event.keyCode {
            // Wait for release so a held key cannot trigger its newly saved
            // shortcut (or its old one) through key-repeat.
            pendingKeyDown = nil
            onRecord?(recorded)
            return true
        }
        // The release of a key that was passed on belongs with its press.
        return wasTaken || passesKey == nil
    }
}
