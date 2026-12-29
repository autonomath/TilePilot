import AppKit

enum MegamapDesktopSwitchCapturePolicy {
    case none
    case incremental
}

@MainActor
extension AppModel {
    func bringFloatingWindowsToFrontCurrentDesktop() {
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, let desktop = activeSpaceIndex(in: snapshot),
              snapshot.windows.contains(where: { $0.space == desktop && !isTiled($0, in: snapshot.spaces) && !$0.isMinimized && !$0.isHidden }) else {
            lastErrorMessage = "There are no floating windows on this desktop."
            lastActionMessage = nil
            return
        }
        Task { [weak self] in
            guard let self else { return }
            await self.bringFloatingWindowsToFrontCurrentDesktop(
                flaggedOnly: false,
                reason: .manualAll,
                bypassCooldown: true
            )
        }
    }

    func bringFlaggedFloatingWindowsToFrontCurrentDesktop(reason: String = "manual") {
        Task { [weak self] in
            guard let self else { return }
            let internalReason: FloatingBringReason = reason == "auto" ? .autoTransition : .manualFlagged
            await self.bringFloatingWindowsToFrontCurrentDesktop(
                flaggedOnly: true,
                reason: internalReason,
                bypassCooldown: internalReason != .autoTransition
            )
        }
    }

    func focusWindow(windowID: Int) {
        guard let window = focusableWindow(windowID: windowID) else { return }
        Task { [weak self] in
            guard let self else { return }
            guard await self.focusWindowWithRestore(windowID: windowID, knownWindow: window) else {
                self.lastErrorMessage = "Could not focus \(window.app)."
                self.lastActionMessage = nil
                return
            }
            self.lastActionMessage = "Focused \(window.app)."
            self.lastErrorMessage = nil
            self.scheduleMegamapDestinationCaptureIfNeeded(
                spaceIndex: window.space,
                delayMilliseconds: 420,
                minimumAgeSeconds: 0.0
            )
            await self.refreshLiveState()
        }
    }

    func focusWindow(windowID: Int, desktopIndex: Int) {
        guard let window = focusableWindow(windowID: windowID) else { return }
        Task { [weak self] in
            guard let self else { return }

            if let currentSpace = self.activeDesktopIndex, currentSpace != desktopIndex {
                let switched = await self.focusDesktopInternal(
                    index: desktopIndex,
                    updateMessages: false,
                    megamapCapturePolicy: .incremental,
                    preferredWindowID: windowID
                )
                guard switched else {
                    self.lastErrorMessage = "Could not switch to Desktop \(desktopIndex)."
                    self.lastActionMessage = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(180))
            }

            guard await self.focusWindowWithRestore(windowID: windowID, knownWindow: window) else {
                self.lastErrorMessage = "Could not focus \(window.app)."
                self.lastActionMessage = nil
                return
            }

            self.lastActionMessage = "Focused \(window.app)."
            self.lastErrorMessage = nil
            self.scheduleMegamapDestinationCaptureIfNeeded(
                spaceIndex: desktopIndex,
                delayMilliseconds: 420,
                minimumAgeSeconds: 0.0
            )
            await self.refreshLiveState()
        }
    }

    func focusDesktop(index: Int) {
        if lastActionMessage != nil { lastActionMessage = nil }
        Self.$notesFailures.withValue(true) { switchToDesktop(index: index) }
    }

    private func switchToDesktop(index: Int) {
        // The last press counts. The switch before it stops where it is.
        let previous = desktopSwitchTask
        previous?.cancel()
        desktopSwitchTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            // A key press waits on this; App Nap would make every step several times slower.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Switch desktop")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let switched = await self.focusDesktopInternal(
                index: index,
                updateMessages: true,
                megamapCapturePolicy: .incremental
            )
            // The next press may stop a switch, but not this.
            if switched, !Task.isCancelled { Task { await self.refreshLiveState() } }
        }
    }

    private struct MissionControlDesktopBinding {
        let keyCode: CGKeyCode
        let flags: CGEventFlags
    }

    /// The desktop with the keyboard, straight from macOS.
    var activeDesktopIndex: Int? { WindowServer.desktops()?.activeSpace?.index }

    /// Goes to a desktop and gives it the keyboard. `preferredWindowID` is the window about to get
    /// focus, when there is one.
    func focusDesktopInternal(
        index: Int,
        updateMessages: Bool,
        megamapCapturePolicy: MegamapDesktopSwitchCapturePolicy,
        preferredWindowID: Int? = nil
    ) async -> Bool {
        // On the lock screen, the key press below would land in the password field.
        guard !LoginSession.screenIsLocked else { return false }
        let desktops = WindowServer.desktops()
        guard let desktops, let target = desktops.spaces.first(where: { $0.index == index }) else {
            if updateMessages {
                lastActionMessage = nil
                lastErrorMessage = desktops == nil ? "Could not switch to Desktop \(index)." : "There’s no Desktop \(index)."
            }
            return false
        }
        if megamapCapturePolicy == .incremental, !target.isVisible, let current = desktops.activeSpace?.index {
            await captureMegamapDesktopIfNeeded(spaceIndex: current)
        }

        var isInView = target.isVisible
        // macOS's own Switch to Desktop N shortcut, when it's on, switches the right display natively.
        if !isInView, let binding = missionControlDesktopBinding(for: target, in: desktops), postMissionControlShortcut(binding) {
            isInView = await desktop(index, becomes: \.isVisible, attempts: 16)
        }
        // macOS follows focus to the window's desktop.
        if !isInView, !Task.isCancelled, await focusAnyWindowOnDesktop(index: index, preferredWindowID: preferredWindowID) {
            // A swipe on top of a slide that is still under way would go one desktop too far.
            isInView = await desktop(index, becomes: \.isVisible, attempts: 16)
        }
        // An empty desktop has no window to lead there.
        if !isInView, !Task.isCancelled, DesktopSwipe.post(toDesktop: index) {
            isInView = await desktop(index, becomes: \.isVisible, attempts: 16)
        }
        // With several displays, a desktop can be in view while another one has the keyboard. macOS's
        // shortcut does nothing then.
        var switched = false
        if target.isActive {
            switched = await desktopWithKeyboard(in: desktops)?.id == target.id
        } else if isInView, !target.isVisible {
            switched = await desktop(index, becomes: \.isActive, attempts: 3)
        }
        if !switched, isInView, !Task.isCancelled {
            if await !focusAnyWindowOnDesktop(index: index, preferredWindowID: preferredWindowID),
               let display = desktops.displays.first(where: { $0.index == target.displayIndex }) {
                _ = WindowServer.focusEmptyDesktop(on: display)
            }
            switched = await desktop(index, becomes: \.isActive)
        }

        if updateMessages, !Task.isCancelled {
            lastActionMessage = switched ? "Switched to Desktop \(index)." : nil
            lastErrorMessage = switched ? nil : "Could not switch to Desktop \(index)."
        }
        return switched
    }

    /// An app without a menu bar, such as TilePilot, can have the keyboard on one display while macOS
    /// still counts another as the active one.
    func desktopWithKeyboard(in desktops: WindowServer.Desktops) async -> WindowServer.Space? {
        guard let pid = WindowServer.frontmostPID(), Self.hasNoMenuBar(pid) else { return desktops.activeSpace }
        let focused = pid == getpid()
            ? NSApp.keyWindow?.windowNumber
            : await Task.detached(priority: .userInitiated) { SoloWindowPosition.focusedWindowID(pid: pid) }.value
        return Self.desktop(showing: focused, in: desktops)
    }

    /// Menu construction is synchronous. Use the last focused window of an accessory
    /// app here, then verify against Accessibility on selection before changing the layout.
    func desktopForQuickMenu() -> WindowServer.Space? {
        guard let desktops = WindowServer.desktops() else { return nil }
        guard let pid = WindowServer.frontmostPID(), Self.hasNoMenuBar(pid) else { return desktops.activeSpace }
        let focused = pid == getpid() ? NSApp.keyWindow?.windowNumber
            : (focusedWindowState?.pid == Int(pid) ? focusedWindowState?.id : nil)
        return Self.desktop(showing: focused, in: desktops)
    }

    private static func desktop(showing windowID: Int?, in desktops: WindowServer.Desktops) -> WindowServer.Space? {
        let ids = windowID.map(WindowServer.spaceIDs(ofWindow:)) ?? []
        let shownOn = desktops.spaces.filter { ids.contains($0.id) }
        let active = desktops.activeSpace
        return shownOn.contains { $0.id == active?.id } ? active : shownOn.first ?? active
    }

    private static func hasNoMenuBar(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map { $0.activationPolicy != .regular } ?? false
    }

    /// Waits even when cancelled. macOS counts the old desktop as the one in view until its slide ends,
    /// and the next switch would take it for already there.
    private func desktop(_ index: Int, becomes state: KeyPath<WindowServer.Space, Bool>, attempts: Int = 8) async -> Bool {
        for attempt in 0..<attempts {
            if attempt > 0 {
                await Task.detached(priority: .userInitiated) { try? await Task.sleep(for: .milliseconds(50)) }.value
            }
            if WindowServer.desktops()?.spaces.first(where: { $0.index == index })?[keyPath: state] == true { return true }
        }
        return false
    }

    /// Only brings the desktop into view, which is all a capture needs.
    func showDesktopForMegamapCapture(index: Int) async -> Bool {
        if await desktop(index, becomes: \.isVisible, attempts: 1) { return true }
        guard await focusDesktopInternal(index: index, updateMessages: false, megamapCapturePolicy: .none) else { return false }
        // The macOS shortcut animates, so allow it about a second.
        return await desktop(index, becomes: \.isVisible, attempts: 20)
    }

    private func focusAnyWindowOnDesktop(index: Int, preferredWindowID: Int?) async -> Bool {
        guard let desktops = WindowServer.desktops(),
              let desktop = desktops.spaces.first(where: { $0.index == index }) else {
            return false
        }
        // A window that shows on every desktop would take focus without switching.
        let windows = WindowServer.windows(on: desktops).filter {
            $0.spaceIDs == [desktop.id] && $0.marks.isStandardOrDialog && !$0.marks.isMinimized && !$0.marks.isHiddenWithApp
                // Notification Center keeps an invisible window on a desktop.
                && $0.alpha > 0.01
                // TilePilot's outlines and backdrops take no keyboard. Its main window follows to the
                // desktop in view, so it leads to no other.
                && ($0.pid != Int(getpid()) || desktop.isVisible && NSApp.window(withWindowNumber: $0.id)?.canBecomeMain == true)
        }
        guard let window = windows.first(where: { $0.id == preferredWindowID }) ?? windows.first else { return false }
        if desktop.isVisible, !desktop.isActive, Self.hasNoMenuBar(pid_t(window.pid)),
           let display = desktops.displays.first(where: { $0.index == desktop.displayIndex }) {
            // Focusing it wouldn't make this display the active one, so Finder does that first.
            _ = WindowServer.focusEmptyDesktop(on: display)
            _ = await self.desktop(index, becomes: \.isActive)
        }
        return logged(await WindowControl.focus(windowID: window.id, pid: window.pid, waits: false))
    }

    private func postMissionControlShortcut(_ binding: MissionControlDesktopBinding) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: binding.keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: binding.keyCode, keyDown: false) else {
            return false
        }
        keyDown.flags = binding.flags
        keyUp.flags = binding.flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private func missionControlDesktopBinding(
        for target: WindowServer.Space, in desktops: WindowServer.Desktops
    ) -> MissionControlDesktopBinding? {
        // macOS leaves full-screen apps out when it numbers desktops.
        guard let position = desktops.spaces.filter({ !$0.isFullScreen }).firstIndex(of: target), position < 16 else { return nil }
        let actionID = String(118 + position)

        guard let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys"),
              let allHotKeys = domain["AppleSymbolicHotKeys"] as? [String: Any],
              let entry = allHotKeys[actionID] as? [String: Any] else {
            return nil
        }

        guard boolFromAny(entry["enabled"]) == true else { return nil }
        guard let value = entry["value"] as? [String: Any],
              let parameters = value["parameters"] as? [Any],
              parameters.count >= 3,
              let keyCodeInt = intFromAny(parameters[1]),
              let modifierInt = intFromAny(parameters[2]),
              (0..<128).contains(keyCodeInt) else {
            return nil
        }

        let flags = CGEventFlags(rawValue: UInt64(modifierInt))
        // With the same keys in skhdrc, TilePilot would hear itself press them and start over.
        let chord = ShortcutChord(trigger: .key(UInt16(keyCodeInt)), modifiers: KeyboardLayerModifiers(flags))
        guard !shortcutsUse(chord) else { return nil }
        return MissionControlDesktopBinding(keyCode: CGKeyCode(keyCodeInt), flags: flags)
    }

    private func boolFromAny(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    private func intFromAny(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    private func focusableWindow(windowID: Int) -> WindowState? {
        if let windowControlDisabledReason {
            lastErrorMessage = windowControlDisabledReason
            lastActionMessage = nil
            return nil
        }
        guard let window = (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.first(where: { $0.id == windowID }) else {
            lastErrorMessage = "Window is no longer available."
            lastActionMessage = nil
            return nil
        }
        return window
    }

    /// Focuses a window, restoring it first when it's minimized or its app is hidden.
    func focusWindowWithRestore(windowID: Int, knownWindow: WindowState) async -> Bool {
        if logged(await WindowControl.focus(windowID: windowID, pid: knownWindow.pid)) { return true }
        if await focusWindowUsingAppScriptFallback(knownWindow) { return true }
        return await focusWindowUsingAppActivationFallback(knownWindow)
    }

    private func focusWindowUsingAppScriptFallback(_ window: WindowState) async -> Bool {
        let scriptLines: [String]
        switch window.app {
        case "iTerm2":
            scriptLines = [
                "tell application \"iTerm2\" to activate",
                "tell application \"iTerm2\" to select (first window whose id is \(window.id))"
            ]
        case "Notes":
            scriptLines = [
                "tell application \"Notes\" to activate",
                "tell application \"Notes\" to set index of window id \(window.id) to 1"
            ]
        default:
            return false
        }

        var args: [String] = []
        for line in scriptLines {
            args.append("-e")
            args.append(line)
        }

        let result = await doctorService.runSupportCommand(
            ShellCommand("/usr/bin/osascript", args, timeout: 2.0)
        )
        appendCommandLog(from: result)

        guard result.isSuccess else {
            return false
        }

        try? await Task.sleep(for: .milliseconds(120))
        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName
        return frontApp == window.app
    }

    private func focusWindowUsingAppActivationFallback(_ window: WindowState) async -> Bool {
        guard !window.isVisible || window.isHidden || !window.hasAXReference else {
            return false
        }

        let appPID = pid_t(window.pid)
        let runningApp = NSRunningApplication(processIdentifier: appPID)
        runningApp?.unhide()
        _ = runningApp?.activate(options: [.activateIgnoringOtherApps])

        try? await Task.sleep(for: .milliseconds(140))

        let frontmostPID = Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
        if frontmostPID == Int(window.pid) {
            return true
        }

        let escapedAppName = window.app
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let result = await doctorService.runSupportCommand(
            ShellCommand("/usr/bin/osascript", ["-e", "tell application \"\(escapedAppName)\" to activate"], timeout: 2.0)
        )
        appendCommandLog(from: result)

        guard result.isSuccess else {
            return false
        }

        try? await Task.sleep(for: .milliseconds(180))
        return Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0) == Int(window.pid)
    }
}
