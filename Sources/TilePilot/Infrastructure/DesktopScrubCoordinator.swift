import AppKit
import ApplicationServices
import Foundation
import OSLog

/// Desktop Scrub: hold keys and move the pointer sideways to pull the next desktop in, as a
/// trackpad swipe does.
@MainActor
final class DesktopScrubCoordinator {
    var onStatusChange: ((String?, Bool) -> Void)?
    private let scrubLogger = Logger(subsystem: "com.klode.tilepilot", category: "DesktopScrub")
    private var interactiveMouseEventCount = 0
    private var interactiveNotificationObservers: [NSObjectProtocol] = []
    private var interactiveEventTap: CFMachPort?
    private var interactiveEventTapRunLoopSource: CFRunLoopSource?
    private var dockSwipeRepeatEndTimer: Timer?
    private var dockSwipeRepeatFinalTimer: Timer?
    private var isInteractiveScrubArmed = false
    private var isInteractiveScrubbing = false
    private var accumulatedHorizontalDelta: CGFloat = 0
    private var lastDockSwipeDelta: Double = 0
    private var dockSwipeOriginOffset: Double = 0
    private var startedDockSwipeGesture = false
    private var interactiveHorizontalScale: Double = 1.0 / 1600.0
    private var scrubTriggerModifiers: NSEvent.ModifierFlags = DesktopScrubModifier.flags(for: DesktopScrubModifier.defaultSelection)
    private var scrubTriggerCharacter: DesktopScrubCharacterKey = .none
    private var scrubKeyCapture = DesktopScrubKeyCapture()
    private var scrubSensitivity = 1.0
    private var scrubInvertDirection = true
    private let scrubPerEventDeltaClamp = 0.18
    private let scrubOriginOffsetClamp = 3.0
    private let scrubActivationThreshold = 0.5
    private let scrubCommitThreshold = 0.14
    private let scrubSpaceSeparatorWidth = 63.0

    func configureInteractiveScrub(
        enabled: Bool,
        triggerModifiers: NSEvent.ModifierFlags,
        triggerCharacter: DesktopScrubCharacterKey,
        sensitivity: Double,
        invertDirection: Bool
    ) -> Bool {
        endInteractiveScrub(commit: false)
        scrubTriggerModifiers = triggerModifiers.intersection([.shift, .control, .option, .command])
        scrubTriggerCharacter = triggerCharacter
        scrubKeyCapture.cancelTrigger()
        scrubSensitivity = min(max(sensitivity, 0.4), 5.0)
        scrubInvertDirection = invertDirection

        guard enabled else {
            disableInteractiveScrubMode()
            return true
        }

        if isInteractiveScrubArmed {
            return true
        }

        return enableInteractiveScrubMode()
    }

    private func enableInteractiveScrubMode() -> Bool {
        if isInteractiveScrubbing {
            endInteractiveScrub(commit: false)
        }
        if isInteractiveScrubArmed {
            removeInteractiveMonitors()
            isInteractiveScrubArmed = false
        }
        let installed = installInteractiveMonitors()
        isInteractiveScrubArmed = installed
        return installed
    }

    func disableInteractiveScrubMode() {
        guard isInteractiveScrubArmed || isInteractiveScrubbing else { return }
        endInteractiveScrub(commit: false)
        removeInteractiveMonitors()
        isInteractiveScrubArmed = false
    }

    private func installInteractiveMonitors() -> Bool {
        removeInteractiveMonitors()
        // Consuming a global chord requires existing Accessibility trust. This
        // check must never prompt when restoring the user's enabled setting.
        guard AXIsProcessTrusted() else { return false }
        let mask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let coordinator = Unmanaged<DesktopScrubCoordinator>.fromOpaque(userInfo).takeUnretainedValue()
            let consumed = MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    coordinator.endInteractiveScrub(commit: false)
                    coordinator.scrubKeyCapture.reset()
                    if let tap = coordinator.interactiveEventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return false
                }
                return coordinator.handleInteractiveCGEvent(type: type, event: event)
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
        ) else {
            return false
        }
        interactiveEventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        interactiveEventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        let resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.endInteractiveScrub(commit: false)
                self?.scrubKeyCapture.cancelTrigger()
            }
        }
        interactiveNotificationObservers = [resignObserver]
        return true
    }

    private func removeInteractiveMonitors() {
        if let tap = interactiveEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = interactiveEventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        interactiveEventTapRunLoopSource = nil
        interactiveEventTap = nil
        scrubKeyCapture.reset()
        for observer in interactiveNotificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        interactiveNotificationObservers.removeAll()
        invalidateDockSwipeRepeatTimers()
    }

    private func handleInteractiveCGEvent(type: CGEventType, event: CGEvent) -> Bool {
        guard isInteractiveScrubArmed else { return false }

        switch type {
        case .flagsChanged:
            let triggerActive = scrubTriggerIsActive(NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)))
            if triggerActive, !isInteractiveScrubbing {
                beginInteractiveScrub()
            } else if !triggerActive, isInteractiveScrubbing {
                endInteractiveScrub(commit: true)
            }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard isInteractiveScrubbing else { return false }
            interactiveMouseEventCount += 1
            let deltaX = CGFloat(event.getIntegerValueField(.mouseEventDeltaX))
            guard abs(deltaX) > scrubActivationThreshold else { return false }
            handleInteractiveMouseDelta(deltaX)
        case .keyDown:
            let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            let decision = scrubKeyCapture.keyDown(
                event.getIntegerValueField(.keyboardEventKeycode),
                configuredTrigger: scrubTriggerCharacter.keyCode,
                modifiersMatch: flags.intersection([.shift, .control, .option, .command]) == scrubTriggerModifiers,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                isScrubbing: isInteractiveScrubbing
            )
            if decision == .cancel {
                endInteractiveScrub(commit: false)
            } else if decision == .begin {
                beginInteractiveScrub()
            }
            return decision.consumesEvent

        case .keyUp:
            let decision = scrubKeyCapture.keyUp(event.getIntegerValueField(.keyboardEventKeycode))
            if decision == .commit { endInteractiveScrub(commit: true) }
            return decision.consumesEvent
        default:
            break
        }
        return false
    }

    private func scrubTriggerIsActive(_ flags: NSEvent.ModifierFlags) -> Bool {
        let relevant = flags.intersection([.shift, .control, .option, .command])
        guard relevant == scrubTriggerModifiers else { return false }
        if scrubTriggerCharacter == .none {
            return true
        }
        return scrubKeyCapture.isTriggerHeld
    }

    private func beginInteractiveScrub() {
        guard !isInteractiveScrubbing else { return }
        isInteractiveScrubbing = true
        interactiveMouseEventCount = 0
        onStatusChange?(nil, false)
        scrubLogger.notice("Desktop Scrub gesture started")
        startedDockSwipeGesture = false
        accumulatedHorizontalDelta = 0
        lastDockSwipeDelta = 0
        dockSwipeOriginOffset = 0
        interactiveHorizontalScale = horizontalScrubScale()
    }

    private func handleInteractiveMouseDelta(_ rawDeltaX: CGFloat) {
        guard abs(rawDeltaX) > scrubActivationThreshold else { return }
        accumulatedHorizontalDelta += rawDeltaX
        let directionMultiplier = scrubInvertDirection ? 1.0 : -1.0
        let scaledDelta = directionMultiplier * Double(rawDeltaX) * interactiveHorizontalScale * scrubSensitivity
        let stepDelta = max(min(scaledDelta, scrubPerEventDeltaClamp), -scrubPerEventDeltaClamp)
        let targetOffset = max(min(dockSwipeOriginOffset + stepDelta, scrubOriginOffsetClamp), -scrubOriginOffsetClamp)
        let appliedDelta = targetOffset - dockSwipeOriginOffset
        guard abs(appliedDelta) > .ulpOfOne else { return }

        if !startedDockSwipeGesture {
            startedDockSwipeGesture = postDockSwipeEvent(delta: appliedDelta, phase: 1)
            if !startedDockSwipeGesture { endInteractiveScrub(commit: false) }
        } else {
            if !postDockSwipeEvent(delta: appliedDelta, phase: 2) {
                endInteractiveScrub(commit: false)
            }
        }
    }

    private func endInteractiveScrub(commit: Bool) {
        guard isInteractiveScrubbing else { return }
        let mouseEvents = interactiveMouseEventCount
        let travel = Double(accumulatedHorizontalDelta)
        let offset = dockSwipeOriginOffset
        let gesturePosted = startedDockSwipeGesture
        scrubLogger.notice("Desktop Scrub gesture ended: mouseEvents=\(mouseEvents), travel=\(travel), offset=\(offset), gesturePosted=\(gesturePosted), commit=\(commit)")

        if isInteractiveScrubbing && startedDockSwipeGesture {
            let shouldCommit = commit && abs(dockSwipeOriginOffset) >= scrubCommitThreshold
            postDockSwipeEvent(delta: 0, phase: shouldCommit ? 4 : 8)
        }
        isInteractiveScrubbing = false
        startedDockSwipeGesture = false
        accumulatedHorizontalDelta = 0
        lastDockSwipeDelta = 0
        dockSwipeOriginOffset = 0
    }

    private func horizontalScrubScale() -> Double {
        let screenWidth = max(Double(NSScreen.main?.frame.width ?? 1440), 1)
        let originOffsetForOneSpace = 1.5
        let scale = originOffsetForOneSpace / (screenWidth + scrubSpaceSeparatorWidth)
        if scale.isFinite, scale > 0 {
            return scale
        }
        return 1.0 / 1600.0
    }

    @discardableResult
    private func postDockSwipeEvent(delta: Double, phase: Int64) -> Bool {
        let endedPhase: Int64 = 4
        let cancelledPhase: Int64 = 8

        if phase == 1 {
            invalidateDockSwipeRepeatTimers()
            dockSwipeOriginOffset = delta
        } else if phase == 2 {
            if delta == 0 { return false }
            dockSwipeOriginOffset += delta
        }

        var effectivePhase = phase
        if phase == endedPhase {
            let sameSign = (lastDockSwipeDelta == 0 || dockSwipeOriginOffset == 0)
                || ((lastDockSwipeDelta > 0) == (dockSwipeOriginOffset > 0))
            effectivePhase = sameSign ? endedPhase : cancelledPhase
        }

        let isOver = effectivePhase == endedPhase || effectivePhase == cancelledPhase
        let posted = postDockSwipePhaseOnly(
            phase: effectivePhase,
            exitSpeed: isOver ? lastDockSwipeDelta * 100 : nil,
            originOffset: dockSwipeOriginOffset
        )
        if isOver { scheduleDockSwipeRepeatEvents(phase: effectivePhase, exitSpeed: lastDockSwipeDelta * 100) }

        lastDockSwipeDelta = delta
        return posted
    }

    private func scheduleDockSwipeRepeatEvents(phase: Int64, exitSpeed: Double) {
        invalidateDockSwipeRepeatTimers()
        // Ending the interactive session resets its progress immediately. Keep
        // the release position for delayed end events so they cannot snap back.
        let finalOriginOffset = dockSwipeOriginOffset
        func repeated(after delay: TimeInterval) -> Timer {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    _ = self?.postDockSwipePhaseOnly(phase: phase, exitSpeed: exitSpeed, originOffset: finalOriginOffset)
                }
            }
        }
        dockSwipeRepeatEndTimer = repeated(after: 0.2)
        dockSwipeRepeatFinalTimer = repeated(after: 0.5)
    }

    private func invalidateDockSwipeRepeatTimers() {
        dockSwipeRepeatEndTimer?.invalidate()
        dockSwipeRepeatFinalTimer?.invalidate()
        dockSwipeRepeatEndTimer = nil
        dockSwipeRepeatFinalTimer = nil
    }

    private func postDockSwipePhaseOnly(phase: Int64, exitSpeed: Double?, originOffset: Double) -> Bool {
        guard let events = DockSwipeEventBuilder.makeEvents(
            originOffset: originOffset, phase: phase, exitSpeed: exitSpeed, type: 1, invertedFromDevice: false
        ) else {
            let message = DockSwipeEventBuilder.unavailableReason
                ?? "macOS could not create the Desktop Scrub gesture."
            onStatusChange?(message, true)
            scrubLogger.error("Desktop Scrub event construction failed: \(message, privacy: .public)")
            return false
        }
        for event in events {
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }
}
