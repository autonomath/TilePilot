import AppKit
import Combine

/// A transient session for one real window. Nothing here changes a saved Work Set or its backdrop.
@MainActor
final class SoloWindowController {
    private struct Session {
        let window: WindowState
        let display: CGRect
        let screen: NSScreen
        let started = Date()
        var originalOrigin: CGPoint?
        var reservation: SoloTileReservation?
    }

    private unowned let model: AppModel
    private var session: Session?
    private var panels: [NSScreen: BackdropPanel] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private let events = WindowEventObserver()
    private let escapeMonitor = SoloEscapeMonitor()
    private var modifierMonitors: [Any] = []
    private var peekTask: Task<Void, Never>?
    private var peeking = false
    private var busy = false
    private var leaveRequested = false

    init(model: AppModel) {
        self.model = model
    }

    /// Begin the read before AppKit starts tracking the menu. Don't block menu opening
    /// on Accessibility, or ask a different app for its focused window after the click.
    func captureMenuTarget() -> Task<SoloMenuTarget?, Never> {
        let windows = model.workAreaSnapshot?.windows ?? []
        let pid = WindowServer.frontmostPID() ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Menu tracking can briefly make TilePilot frontmost without giving it a key window.
        let previous = windows.first(where: \.focused)
        let targetPID = pid == getpid() && NSApp.keyWindow == nil ? previous.map { pid_t($0.pid) } : pid
        return Task.detached(priority: .userInitiated) {
            guard let pid = targetPID, pid != getpid(), !LoginSession.screenIsLocked, AXIsProcessTrusted() else { return nil }
            if let id = SoloWindowPosition.focusedWindowID(pid: pid) {
                return SoloMenuTarget(windowID: id, pid: Int(pid))
            }
            guard let window = SoloWindowPlanner.focusedWindow(in: windows, frontPID: Int(pid)),
                  SoloWindowPlanner.eligible(window) else { return nil }
            return SoloMenuTarget(windowID: window.id, pid: window.pid)
        }
    }

    func toggle(menuTarget: SoloMenuTarget? = nil) {
        if busy || session != nil {
            leave()
        } else {
            transition(enter: true, menuTarget: menuTarget)
        }
    }

    func covers(_ badge: WindowBadgeState) -> Bool {
        guard let session else { return false }
        return model.soloWindowSettings.allDisplays ||
            session.display.contains(CGPoint(x: badge.frameX + badge.frameW / 2, y: badge.frameY + badge.frameH / 2))
    }

    func settingsChanged() {
        guard session != nil else { return }
        updatePeek(for: NSEvent.modifierFlags)
        showPanels()
        model.windowBadgeOverlayRefreshSubject.send()
    }

    func reconcile(_ snapshot: LiveStateSnapshot) {
        guard let session, !busy, snapshot.lastUpdatedAt >= session.started else { return }
        guard snapshot.source == .live, !LoginSession.screenIsLocked,
              snapshot.spaces.contains(where: { $0.index == session.window.space && $0.visible }) else {
            leave()
            return
        }
        switch SoloWindowPlanner.decision(current: session.window, windows: snapshot.windows,
                                         frontPID: Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
                                         followFocus: model.soloWindowSettings.followFocus) {
        case .stay:
            // Recover a release missed while another app held secure keyboard entry.
            updatePeek(for: NSEvent.modifierFlags)
            // An app can raise siblings without changing focus.
            if let panel = panels[session.screen],
               let stack = NSWindow.windowNumbers(options: [.allApplications])?.map(\.intValue),
               let index = stack.firstIndex(of: session.window.id),
               stack.indices.contains(index + 1), stack[index + 1] != panel.windowNumber {
                panel.order(.below, relativeTo: session.window.id)
            }
        case .leave: leave()
        case .follow(let next): transition(enter: true, next: next)
        }
    }

    private func leave() {
        if busy {
            leaveRequested = true
        } else if session != nil {
            transition(enter: false)
        }
    }

    /// Serialize toggles, focus changes and backdrop clicks, including clicks during an AX call.
    private func transition(enter: Bool, next: Int? = nil, menuTarget: SoloMenuTarget? = nil) {
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Solo Window")
            defer {
                ProcessInfo.processInfo.endActivity(activity)
                self.busy = false
                if self.leaveRequested {
                    self.leaveRequested = false
                    self.leave()
                }
            }
            if let old = self.session {
                let retiled = await old.reservation?.restore()
                if retiled == false {
                    self.model.lastErrorMessage = "The original tile changed or no longer fits. Solo Window left the window floating."
                }
                if retiled != true, let point = old.originalOrigin {
                    let restored = await Task.detached(priority: .userInitiated) { [window = old.window, display = old.display] in
                        SoloWindowPosition.move(window, to: point, on: display)
                    }.value
                    if !restored && self.model.workAreaSnapshot?.windows.contains(where: { $0.id == old.window.id && $0.isVisible }) == true {
                        self.model.lastErrorMessage = "Solo Window couldn’t restore the position of \(old.window.app)."
                    }
                }
                self.clearSession(keepingBackdrop: next != nil && !self.leaveRequested)
            }
            guard enter, !self.leaveRequested else { return }
            await self.enter(following: next, menuTarget: menuTarget)
            if self.session == nil { self.dismissBackdrop() }
        }
    }

    private func enter(following next: Int?, menuTarget: SoloMenuTarget?) async {
        func fail(_ reason: String) {
            // Nobody asked for Solo to follow just now, so nobody waits for an answer.
            if next == nil { model.reportFailure(reason) } else { model.lastErrorMessage = reason }
        }
        if let target = menuTarget {
            guard target.pid != getpid(), AXIsProcessTrusted(), !LoginSession.screenIsLocked,
                  let state = await model.liveStateService.pollLiveState(includingTiling: false).state,
                  let original = target.resolve(in: state.windows, spaces: state.spaces) else {
                fail("The window you chose is no longer available for Solo Window.")
                return
            }
            guard !leaveRequested else { return }
            if !original.focused || WindowServer.frontmostPID() != pid_t(target.pid) {
                let result = await WindowControl.focus(windowID: target.windowID, pid: target.pid)
                guard model.logged(result) else {
                    fail("Couldn’t return focus to \(original.app).")
                    return
                }
            }
        }
        // Read the current focus directly. A full app refresh may still be applying unrelated
        // desktop rules. Never center from the last published dashboard snapshot.
        guard AXIsProcessTrusted(), !LoginSession.screenIsLocked,
              let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier, frontPID != getpid() else {
            fail("Solo Window needs a focused app window and Accessibility access.")
            return
        }
        let focus = Task.detached(priority: .userInitiated) {
            SoloWindowPosition.focusedWindowID(pid: frontPID)
        }
        let state = await model.liveStateService.pollLiveState(includingTiling: RunningYabai.isRunning).state
        let focusedID = await focus.value
        guard !leaveRequested else { return }
        guard !LoginSession.screenIsLocked, let state,
              let window = SoloWindowPlanner.focusedWindow(in: state.windows, frontPID: Int(frontPID), accessibilityID: focusedID),
              next == nil || window.id == next, SoloWindowPlanner.eligible(window),
              menuTarget == nil || menuTarget == SoloMenuTarget(windowID: window.id, pid: window.pid),
              let display = state.displays.first(where: { $0.id == window.display }),
              let space = state.spaces.first(where: { $0.index == window.space && $0.visible }),
              let screen = NSScreen.screens.first(where: {
                  if let uuid = display.uuid, AppModel.workAreaScreenUUID($0) == uuid.uppercased() { return true }
                  return $0.displayID.map(CGDisplayBounds) == model.workAreaDisplayFrame(for: display)
              }) else {
            fail("Solo Window needs a focused, visible app window on this desktop.")
            return
        }
        let placement = await Task.detached(priority: .userInitiated) {
            SoloWindowPosition.placement(for: window)
        }.value
        guard !leaveRequested else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID else { return }
        guard let placement else {
            fail("Solo Window couldn’t verify the window’s position. Check Accessibility access.")
            return
        }
        let bounds = model.workAreaDisplayFrame(for: display)
        session = Session(window: window, display: bounds, screen: screen)
        model.soloWindowID = window.id
        model.lastErrorMessage = nil
        model.lastActionMessage = "Solo Window • \(window.app)"
        if !escapeMonitor.start(dismiss: { [weak self] in self?.leave() }) {
            model.lastErrorMessage = "Escape is unavailable. Click the backdrop to exit Solo Window."
        }
        observe(window)
        showPanels()
        guard case .center(let frame) = placement else {
            model.lastActionMessage = "Solo Window kept \(window.app) in place because its position couldn’t be verified."
            model.refreshLiveStateSoon()
            return
        }
        let area = model.resolvedWorkArea(for: display) ?? model.workAreaVisibleFrame(for: display) ?? bounds
        let point = SoloWindowPlanner.origin(for: frame.size, in: area)
        if frame.origin != point && !window.floating && window.hasAXReference && space.layout == "bsp" {
            let slot = SoloTileReservation(window: window)
            if await slot.reserve(on: screen, frame: frame) {
                session?.reservation = slot
            } else {
                model.lastActionMessage = "Solo Window kept \(window.app) in its tile to preserve the layout."
            }
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != frontPID {
            leaveRequested = true
        }
        if frame.origin != point && !leaveRequested &&
            (window.floating || space.layout == "float" || session?.reservation != nil) {
            let moved = await Task.detached(priority: .userInitiated) {
                SoloWindowPosition.move(window, to: point, on: bounds, expected: frame)
            }.value
            if moved {
                session?.originalOrigin = frame.origin
            } else {
                model.lastActionMessage = "Solo Window couldn’t center \(window.app)."
            }
        }
        model.refreshLiveStateSoon()
    }

    private func observe(_ window: WindowState) {
        events.onWindowClose = { [weak self] _ in self?.leave() }
        events.onWindowsChange = { [weak self] in self?.model.refreshLiveStateSoon() }
        events.observe(pids: [pid_t(window.pid)])
        events.watchClose(of: [pid_t(window.pid): [window.id]])
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.activeSpaceDidChangeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.model.refreshLiveStateSoon() }
            .store(in: &subscriptions)
        center.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.leave() }
            .store(in: &subscriptions)
        // Registering a regular app with the Dock can change visibleFrame momentarily.
        // Only a real display-layout change invalidates the saved coordinates.
        let geometry = NSScreen.screens.map(\.frame)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                if NSScreen.screens.map(\.frame) != geometry { self?.leave() }
            }
            .store(in: &subscriptions)
        let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.updatePeek(for: event.modifierFlags)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.updatePeek(for: event.modifierFlags)
            return event
        }
        modifierMonitors = [global, local].compactMap { $0 }
        // Control may already be up and Option still down by the time open -g delivers Solo.
        updatePeek(for: NSEvent.modifierFlags)
    }

    private func updatePeek(for flags: NSEvent.ModifierFlags) {
        if model.soloWindowSettings.shouldPeek(with: flags) {
            guard !peeking, peekTask == nil else { return }
            peekTask = Task { [weak self] in
                // Avoid a flash on quick shortcuts without letting App Nap stretch the delay.
                let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Solo Window peek")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, !Task.isCancelled else { return }
                self.peekTask = nil
                guard self.session != nil, self.model.soloWindowSettings.shouldPeek(with: NSEvent.modifierFlags) else { return }
                self.peeking = true
                self.updateOpacity()
            }
        } else {
            peekTask?.cancel()
            peekTask = nil
            guard peeking else { return }
            peeking = false
            updateOpacity()
        }
    }

    private func showPanels() {
        guard let session else { return }
        let settings = model.soloWindowSettings
        let screens = settings.allDisplays ? NSScreen.screens : [session.screen]
        for (screen, panel) in panels where !screens.contains(screen) {
            panel.close()
            panels[screen] = nil
        }
        for screen in screens {
            let panel = panels[screen] ?? BackdropPanel { [weak self] in self?.leave() }
            if panels[screen] == nil { panel.alphaValue = 0 }
            panels[screen] = panel
            panel.configure(frame: screen.frame, color: settings.color.nsColor.withAlphaComponent(1))
            if screen == session.screen {
                panel.order(.below, relativeTo: session.window.id)
            } else {
                panel.orderFront(nil)
            }
        }
        updateOpacity()
    }

    private func updateOpacity() {
        let alpha = peeking ? 0.04 : max(0.1, min(1, model.soloWindowSettings.opacity))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            for panel in panels.values { panel.animator().alphaValue = alpha }
        }
    }

    private func clearSession(keepingBackdrop: Bool) {
        peekTask?.cancel()
        peekTask = nil
        peeking = false
        for monitor in modifierMonitors { NSEvent.removeMonitor(monitor) }
        modifierMonitors.removeAll()
        subscriptions.removeAll()
        events.observe(pids: [])
        session = nil
        if !keepingBackdrop { dismissBackdrop() }
        model.lastActionMessage = "Exited Solo Window."
    }

    private func dismissBackdrop() {
        escapeMonitor.stop()
        for panel in panels.values { panel.close() }
        panels.removeAll()
        model.soloWindowID = nil
    }

    func prepareToQuit() -> Bool {
        guard busy || session != nil else { return false }
        Task {
            await end()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return true
    }

    /// Returns once the window is back in its place, or false when Solo Window was off.
    @discardableResult
    func end() async -> Bool {
        guard busy || session != nil else { return false }
        leave()
        while busy || session != nil { try? await Task.sleep(for: .milliseconds(20)) }
        return true
    }
}
