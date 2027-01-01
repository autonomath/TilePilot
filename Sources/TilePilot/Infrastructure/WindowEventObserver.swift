import AppKit
import ApplicationServices
import Combine

/// Accessibility notifications from apps' windows, so overlays react as windows change instead of
/// waiting for the next poll. yabai listens to the same notifications. TilePilot's own windows
/// report through AppKit.
@MainActor
final class WindowEventObserver {
    /// A window moved or resized: its window ID and new top-origin frame.
    var onFrameChange: ((Int, CGRect) -> Void)?
    /// Focus, stacking, or the set of windows changed.
    var onWindowsChange: (() -> Void)?
    /// A window passed to `watchClose(of:)` closed: its window ID.
    var onWindowClose: ((Int) -> Void)?

    private var observers: [pid_t: AXObserver] = [:]
    private var retryAfter: [pid_t: Date] = [:]
    /// Closing is announced only to observers of the window itself, never of its app.
    private var closeWatches: [Int: (pid: pid_t, window: AXUIElement)] = [:]
    private var closeWatchRetryAfter: [Int: Date] = [:]
    private var ownWindowEvents: Set<AnyCancellable> = []

    private static let appNotifications = [
        kAXWindowResizedNotification, kAXWindowCreatedNotification,
        kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]
    private static let ownWindowNotifications = [
        NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
        NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
    ]

    /// Observes exactly these apps. Call again as apps come and go.
    func observe(pids: Set<pid_t>) {
        observeOwnWindows(pids.contains(getpid()))
        let pids = pids.subtracting([getpid()])
        for (pid, observer) in observers where !pids.contains(pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            observers[pid] = nil
        }
        closeWatches = closeWatches.filter { observers[$0.value.pid] != nil }
        retryAfter = retryAfter.filter { pids.contains($0.key) }
        guard AXIsProcessTrusted() else { return }
        let now = Date()
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for pid in pids where observers[pid] == nil && (retryAfter[pid] ?? .distantPast) < now {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.1)
            var created: AXObserver?
            guard AXObserverCreate(pid, windowEventCallback, &created) == .success, let observer = created,
                  AXObserverAddNotification(observer, app, kAXWindowMovedNotification as CFString, refcon) == .success else {
                // A just-launched or hung app refuses; asking again on every pass would stall the main thread.
                retryAfter[pid] = now.addingTimeInterval(3)
                continue
            }
            for name in Self.appNotifications {
                AXObserverAddNotification(observer, app, name as CFString, refcon)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            observers[pid] = observer
        }
    }

    /// Watches exactly these windows for closing, grouped by app. Their apps must be observed.
    func watchClose(of windowIDsByPID: [pid_t: Set<Int>]) {
        let wanted = windowIDsByPID.values.reduce(into: Set<Int>()) { $0.formUnion($1) }
        for (windowID, watch) in closeWatches where !wanted.contains(windowID) {
            if let observer = observers[watch.pid] {
                AXObserverRemoveNotification(observer, watch.window, kAXUIElementDestroyedNotification as CFString)
            }
            closeWatches[windowID] = nil
        }
        closeWatchRetryAfter = closeWatchRetryAfter.filter { wanted.contains($0.key) }
        let now = Date()
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for (pid, windowIDs) in windowIDsByPID {
            let missing = windowIDs.filter { closeWatches[$0] == nil && (closeWatchRetryAfter[$0] ?? .distantPast) < now }
            guard !missing.isEmpty, let observer = observers[pid] else { continue }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.1)
            var value: CFTypeRef?
            let windows = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success
                ? value as? [AXUIElement] ?? []
                : []
            for window in windows {
                guard let windowID = AccessibilityWindowFrames.windowID(of: window), missing.contains(windowID),
                      AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, refcon) == .success else {
                    continue
                }
                closeWatches[windowID] = (pid, window)
            }
            // Not found or refused: the poll still catches the close, so ask again only now and then.
            for windowID in missing where closeWatches[windowID] == nil {
                closeWatchRetryAfter[windowID] = now.addingTimeInterval(3)
            }
        }
    }

    private func observeOwnWindows(_ wanted: Bool) {
        guard wanted == ownWindowEvents.isEmpty else { return }
        ownWindowEvents.removeAll()
        guard wanted else { return }
        for name in Self.ownWindowNotifications {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] in self?.handleOwn($0) }
                .store(in: &ownWindowEvents)
        }
    }

    private func handleOwn(_ notification: Notification) {
        // Outlines, backdrops, and bars have no title bar. An outline must not follow itself.
        guard let window = notification.object as? NSWindow, window.styleMask.contains(.titled) else { return }
        switch notification.name {
        case NSWindow.didMoveNotification, NSWindow.didResizeNotification:
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            var frame = window.frame
            frame.origin.y = primaryHeight - frame.maxY
            onFrameChange?(window.windowNumber, frame)
        case NSWindow.willCloseNotification:
            onWindowClose?(window.windowNumber)
        default:
            onWindowsChange?()
        }
    }

    fileprivate func handle(_ element: AXUIElement, _ notification: String) {
        if notification == kAXUIElementDestroyedNotification {
            // A destroyed element can no longer be asked for its window ID.
            guard let windowID = closeWatches.first(where: { CFEqual($0.value.window, element) })?.key else { return }
            closeWatches[windowID] = nil
            onWindowClose?(windowID)
            return
        }
        guard notification == kAXWindowMovedNotification || notification == kAXWindowResizedNotification else {
            onWindowsChange?()
            return
        }
        AXUIElementSetMessagingTimeout(element, 0.2)
        if let windowID = AccessibilityWindowFrames.windowID(of: element),
           let frame = AccessibilityWindowFrames.frame(of: element) {
            onFrameChange?(windowID, frame)
        } else {
            onWindowsChange?()
        }
    }
}

private let windowEventCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let receiver = Unmanaged<WindowEventObserver>.fromOpaque(refcon).takeUnretainedValue()
    // The observer's source is on the main run loop, so this already runs on the main thread.
    nonisolated(unsafe) let element = element
    let name = notification as String
    MainActor.assumeIsolated {
        receiver.handle(element, name)
    }
}

