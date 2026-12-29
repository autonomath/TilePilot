import AppKit
import Carbon.HIToolbox

struct SoloEscapeKey {
    enum Decision { case pass, dismiss, consume }
    private(set) var awaitingRelease = false

    mutating func handle(_ type: CGEventType, keyCode: Int64, flags: CGEventFlags, isRepeat: Bool,
                         canDismiss: @autoclosure () -> Bool) -> Decision {
        guard keyCode == kVK_Escape else { return .pass }
        if type == .keyUp {
            guard awaitingRelease else { return .pass }
            awaitingRelease = false
            return .consume
        }
        guard type == .keyDown else { return .pass }
        if isRepeat { return awaitingRelease ? .consume : .pass }
        awaitingRelease = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
            && canDismiss()
        return awaitingRelease ? .dismiss : .pass
    }
}

/// Solo leaves the document app in front. Take just the Escape press that dismisses
/// the backdrop, so the same key doesn't also cancel an edit in the document.
@MainActor
final class SoloEscapeMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var dismiss: (() -> Void)?
    private var key = SoloEscapeKey()
    private var releaseTimeout: Task<Void, Never>?

    func start(dismiss: @escaping () -> Void) -> Bool {
        releaseTimeout?.cancel()
        releaseTimeout = nil
        if tap == nil {
            guard AXIsProcessTrusted() else { return false }
            let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            let callback: CGEventTapCallBack = { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<SoloEscapeMonitor>.fromOpaque(context).takeUnretainedValue()
                let consumed = MainActor.assumeIsolated { monitor.handle(type, event) }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(mask), callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
            self.tap = tap
            self.source = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        self.dismiss = dismiss
        return true
    }

    func stop() {
        dismiss = nil
        guard key.awaitingRelease else { removeTap(); return }
        // Restoration can finish before key-up. Bound the wait if a lock or sleep hides it.
        releaseTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.removeTap() }
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // A TilePilot picker or shortcut recorder should get its own Escape first.
        let decision = key.handle(
            type, keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            canDismiss: dismiss != nil && NSApp.keyWindow == nil && !LoginSession.screenIsLocked
        )
        if decision == .dismiss { dismiss?() }
        if dismiss == nil && !key.awaitingRelease { removeTap() }
        return decision != .pass
    }

    private func removeTap() {
        releaseTimeout?.cancel()
        releaseTimeout = nil
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        key = SoloEscapeKey()
    }
}
