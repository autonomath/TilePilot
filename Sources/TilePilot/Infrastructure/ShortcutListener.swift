import AppKit
import Carbon.HIToolbox
import os

/// Listens for shortcuts in two ways at once. An event tap takes them before any other app or tool
/// can. macOS's own hotkeys stand behind it: they still work while a password field is active, when
/// a tap sees nothing. Only ⌥ or ⇧⌥ with a letter or digit types there, as it should in a password.
/// A press the tap took never becomes a hotkey.
@MainActor
final class ShortcutListener {
    /// Runs a command from skhdrc. "isRepeat" is true for the extra runs while the keys stay down.
    var run: ((_ command: String, _ isRepeat: Bool) -> Void)?
    /// Whether holding the keys should keep running a command.
    var repeatsWhileHeld: ((String) -> Bool)?
    /// A shortcut with more presses to go has begun: the shortcuts it can still become, and how many
    /// presses there were. Empty once that is settled.
    var onWaiting: ((_ candidates: [ShortcutBinding], _ pressCount: Int) -> Void)?

    private struct HotKey {
        let reference: EventHotKeyRef
        let id: UInt32
    }

    private struct Hold {
        let chord: ShortcutChord
        let repeating: @MainActor () -> Void
        let end: @MainActor () -> Void
    }

    private static let signature: OSType = 0x5450_4C54 // TPLT
    private static let logger = Logger(subsystem: "com.klode.tilepilot", category: "Shortcuts")

    private var bindings: [ShortcutBinding] = []
    private var quietApps: Set<String> = []
    private var sequenceTimeout: TimeInterval?
    /// The shortcuts that do something in the app in front.
    private var active: [ShortcutBinding] = []
    private var frontAppNames: Set<String> = []
    /// The shortcut recorder has the keys.
    private var suspended = false
    /// The app switcher has the keys. Only macOS's hotkeys need to know, as the tap keeps out by itself.
    private var appSwitcherIsOpen = false
    /// On a locked screen every key belongs to the password.
    private var locked = LoginSession.screenIsLocked
    private var sequencer = ShortcutSequencer()
    private var sequenceTimer: Timer?
    /// What TilePilot listens for right now.
    private var listening: Set<ShortcutChord> = []
    private var hotKeys: [ShortcutChord: HotKey] = [:]
    private var chordsByID: [UInt32: ShortcutChord] = [:]
    private var lastID: UInt32 = 0
    private var hold: Hold?
    private var handler: EventHandlerRef?
    private var frontAppObserver: NSObjectProtocol?
    private var lockObservers: [NSObjectProtocol] = []
    private let tap = ShortcutTap()

    init() {
        tap.setAppSwitcherHandler { [weak self] isOpen in
            self?.appSwitcherIsOpen = isOpen
            self?.register()
        }
        tap.setHandler { [weak self] chord, phase in
            switch phase {
            case .press: self?.press(chord, reportsRelease: true)
            case .stillHeld: self?.stillHeld(chord)
            case .release: self?.release(chord)
            }
        }
    }

    /// Without Accessibility access, mouse buttons do nothing and other apps can take the same keys.
    var needsAccessibility: Bool { tap.needsAccessibility }

    func listen(to bindings: [ShortcutBinding], quietApps: Set<String> = [], sequenceTimeout: TimeInterval? = nil) {
        self.bindings = bindings
        self.quietApps = quietApps
        self.sequenceTimeout = sequenceTimeout
        observeFrontApp()
        observeLock()
        frontAppNames = Self.names(of: NSWorkspace.shared.frontmostApplication)
        startOver()
    }

    /// Runs with the health check: Accessibility may have been granted since, macOS can pause a tap,
    /// and a lock or unlock can go unnoticed.
    func checkUp() {
        setLocked(LoginSession.screenIsLocked)
        tap.ensureRunning()
    }

    /// While TilePilot records a shortcut, the keys belong to the recorder.
    func setSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        startOver()
    }

    func stop() {
        bindings = []
        startOver()
        if let frontAppObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontAppObserver) }
        frontAppObserver = nil
        lockObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        lockObservers = []
    }

    // MARK: - Locking

    private func observeLock() {
        guard lockObservers.isEmpty else { return }
        for (name, isLocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            lockObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.setLocked(isLocked) }
            })
        }
    }

    private func setLocked(_ value: Bool) {
        guard locked != value else { return }
        locked = value
        startOver()
    }

    // MARK: - The app in front

    static func names(of app: NSRunningApplication?) -> Set<String> {
        guard let app else { return [] }
        return Set([
            app.localizedName, app.bundleIdentifier, app.executableURL?.lastPathComponent,
            app.bundleURL?.deletingPathExtension().lastPathComponent,
        ].compactMap { $0?.lowercased() })
    }

    private func observeFrontApp() {
        guard frontAppObserver == nil else { return }
        frontAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self else { return }
                self.frontAppNames = Self.names(of: app)
                // Shortcuts that work everywhere stay as they are.
                guard !self.quietApps.isEmpty || self.sequencer.isWaiting || self.bindings.contains(where: { !$0.apps.isEmpty }) else { return }
                self.startOver()
            }
        }
    }

    // MARK: - Registering

    private func startOver() {
        sequenceTimer?.invalidate()
        if sequencer.isWaiting { onWaiting?([], 0) }
        sequencer = ShortcutSequencer()
        active = quietApps.isDisjoint(with: frontAppNames)
            ? bindings.filter { $0.response(inApp: frontAppNames) != nil }
            : []
        register()
    }

    /// Listens for exactly the keys that matter right now.
    private func register() {
        let wanted = suspended || locked ? [] : sequencer.wanted(among: active)
        let wantedHotKeys = appSwitcherIsOpen ? [] : wanted
        for (chord, hotKey) in hotKeys where !wantedHotKeys.contains(chord) {
            UnregisterEventHotKey(hotKey.reference)
            hotKeys[chord] = nil
            chordsByID[hotKey.id] = nil
        }
        if let hold, !wanted.contains(hold.chord) { endHold() }
        for chord in wantedHotKeys where hotKeys[chord] == nil {
            guard case .key(let code) = chord.trigger else { continue }
            installHandler()
            lastID += 1
            var reference: EventHotKeyRef?
            // Not exclusive: a tool that starts later and wants the same keys would fail to.
            let status = RegisterEventHotKey(
                UInt32(code), chord.modifiers.carbonFlags, EventHotKeyID(signature: Self.signature, id: lastID),
                GetEventDispatcherTarget(), 0, &reference
            )
            guard status == noErr, let reference else {
                // The tap still has it.
                Self.logger.error("macOS refused a hotkey: key \(code), error \(status)")
                continue
            }
            hotKeys[chord] = HotKey(reference: reference, id: lastID)
            chordsByID[lastID] = chord
        }
        listening = wanted
        tap.listen(for: wanted, otherKeys: sequencer.isWaiting)
    }

    private func installHandler() {
        guard handler == nil else { return }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &key
            ) == noErr, key.signature == ShortcutListener.signature else { return OSStatus(eventNotHandledErr) }
            let id = key.id
            let isPress = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let listener = Unmanaged<ShortcutListener>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard let chord = listener.chordsByID[id] else { return }
                // Hotkeys for the next press come and go, and take their release with them.
                if isPress { listener.press(chord, reportsRelease: false) } else { listener.release(chord) }
            }
            return noErr
        }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // MARK: - Presses

    private func press(_ chord: ShortcutChord, reportsRelease: Bool) {
        endHold()
        sequenceTimer?.invalidate()
        let wasWaiting = sequencer.isWaiting
        let ready = sequencer.press(chord, among: active)
        if sequencer.isWaiting {
            // A shorter shortcut runs only once the wait is over, so that wait is short.
            let delay = sequenceTimeout ?? (sequencer.hasShorter(among: active) ? 0.3 : 1.5)
            sequenceTimer = after(delay) { [weak self] in
                guard let self else { return }
                let shorter = self.sequencer.giveUp(among: self.active)
                self.register()
                self.onWaiting?([], 0)
                if let shorter { self.perform(shorter, heldBy: nil) }
            }
        }
        if wasWaiting || sequencer.isWaiting {
            register()
            onWaiting?(sequencer.candidates(among: active), sequencer.pressed.count)
        }
        for binding in ready {
            let canBeHeld = binding.chords == [chord] || (reportsRelease && binding.chords.last == chord)
            perform(binding, heldBy: canBeHeld ? chord : nil)
        }
    }

    private func release(_ chord: ShortcutChord) {
        if hold?.chord == chord { endHold() }
    }

    private func perform(_ binding: ShortcutBinding, heldBy chord: ShortcutChord?) {
        Self.logger.debug("Shortcut on line \(binding.line) pressed")
        switch binding.response(inApp: frontAppNames) {
        case .run(let command):
            run?(command, false)
            if let chord, repeatsWhileHeld?(command) == true {
                hold = Hold(chord: chord, repeating: { [weak self] in self?.run?(command, true) }, end: {})
            }
        case .press(let target):
            // Sent through macOS, one of TilePilot's own shortcuts would only start itself again.
            let pid = listening.contains(target) ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
            KeyPresser.press(target, to: pid)
            guard let chord else {
                KeyPresser.release(target, to: pid)
                return
            }
            hold = Hold(
                chord: chord,
                repeating: { KeyPresser.press(target, isRepeat: true, to: pid) },
                end: { KeyPresser.release(target, to: pid) }
            )
        case nil:
            break
        }
    }

    /// The keyboard repeats a key that stays down. Hotkeys report no repeats, so while a password
    /// field is active a held shortcut runs once.
    private func stillHeld(_ chord: ShortcutChord) {
        if let hold, hold.chord == chord { hold.repeating() }
    }

    private func endHold() {
        let ended = hold
        hold = nil
        ended?.end()
    }

    private func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { work() } }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

extension KeyboardLayerModifiers {
    /// The same modifiers as macOS's hotkeys name them.
    var carbonFlags: UInt32 {
        var flags = 0
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.shift) { flags |= shiftKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}

/// Presses keys and mouse buttons for shortcuts that send something else.
@MainActor
enum KeyPresser {
    private static let source: CGEventSource? = {
        let source = CGEventSource(stateID: .privateState)
        source?.localEventsSuppressionInterval = 0
        return source
    }()

    /// "pid" sends the press straight to one app, past every shortcut.
    static func press(_ chord: ShortcutChord, isRepeat: Bool = false, to pid: pid_t?) {
        post(chord, down: true, isRepeat: isRepeat, to: pid)
    }

    static func release(_ chord: ShortcutChord, to pid: pid_t?) {
        post(chord, down: false, isRepeat: false, to: pid)
    }

    private static func post(_ chord: ShortcutChord, down: Bool, isRepeat: Bool, to pid: pid_t?) {
        let event: CGEvent?
        switch chord.trigger {
        case .key(let code):
            event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = chord.modifiers.cgEventFlags.union(KeyboardLayerEventTap.implicitFlags(for: code))
            if isRepeat { event?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        case .mouseButton(let number):
            guard !isRepeat, let button = CGMouseButton(rawValue: UInt32(number - 1)) else { return }
            let type: CGEventType = switch number {
            case 1: down ? .leftMouseDown : .leftMouseUp
            case 2: down ? .rightMouseDown : .rightMouseUp
            default: down ? .otherMouseDown : .otherMouseUp
            }
            event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGEvent(source: nil)?.location ?? .zero, mouseButton: button)
            event?.flags = chord.modifiers.cgEventFlags
        }
        event?.setIntegerValueField(.eventSourceUserData, value: KeyboardLayerEventTap.syntheticEventMarker)
        if let pid { event?.postToPid(pid) } else { event?.post(tap: .cghidEventTap) }
    }
}
