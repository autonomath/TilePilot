import AppKit

@MainActor
extension AppModel {
    func beginShortcutRecording(for featureID: FeatureControlID) {
        guard !isSavingConfig else {
            lastErrorMessage = "Wait for the current shortcut to finish saving, then record again."
            lastActionMessage = nil
            return
        }
        stopShortcutRecording()
        recordingFeatureID = featureID
        recordingShortcutStableKey = nil
        startShortcutRecording { [weak self] combo in
            self?.assignShortcut(combo: combo, to: featureID)
        }
    }

    func beginShortcutRecording(for entry: ShortcutEntry) {
        guard !isSavingConfig else {
            lastErrorMessage = "Wait for the current shortcut to finish saving, then record again."
            lastActionMessage = nil
            return
        }
        stopShortcutRecording()
        recordingFeatureID = nil
        recordingShortcutStableKey = entry.stableKey
        startShortcutRecording { [weak self] combo in
            self?.assignShortcut(combo: combo, to: entry)
        }
    }

    /// Records keys for a field that isn't an action's shortcut. "id" names the field, which shows that
    /// it is recording. "anyKey" also takes keys that type.
    func recordKeys(for id: String, anyKey: Bool = false, assign: @escaping (String) -> Void) {
        guard !isSavingConfig else {
            lastErrorMessage = "Wait for the current shortcut to finish saving, then record again."
            lastActionMessage = nil
            return
        }
        stopShortcutRecording()
        recordingShortcutStableKey = id
        startShortcutRecording(anyKey: anyKey, assign: assign)
    }

    func stopShortcutRecording() {
        shortcutRecordingSession?.stop()
        shortcutRecordingSession = nil
        recordingFeatureID = nil
        recordingShortcutStableKey = nil
        keyboardLayerRecordingTarget = nil
        keyboardLayerEventTap.setSuspended(false)
        keyboardLayerEventTap.setEditsKeys(false)
        shortcutListener.setSuspended(false)
        // The Change a Shortcut window can't go on without its session.
        if shortcutChangeState?.isWaitingForKeys == true { shortcutChangeState = nil }
    }

    private func startShortcutRecording(anyKey: Bool = false, assign: @escaping (String) -> Void) {
        startKeyRecordingSession(takesMouseButtons: true) { [weak self] event in
            guard let self else { return }
            guard let combo = ShortcutRecordingKey.combo(for: event) else {
                self.lastErrorMessage = "That key cannot be recorded. Press another key combination, or Escape to cancel."
                self.lastActionMessage = nil
                return
            }
            if !anyKey, ShortcutRecordingKey.blocksTyping(event) {
                self.lastErrorMessage = "Add Control, Option, or Command. On its own, that key would stop typing in every app."
                self.lastActionMessage = nil
                return
            }
            // Stop intercepting before an asynchronous save or configuration
            // reload. The key release has already been consumed by the session.
            self.stopShortcutRecording()
            assign(combo)
        }
    }

    /// Records the next key pressed while TilePilot's window is key, or the next wheel or side
    /// button. Escape, or leaving the window, cancels.
    func startKeyRecordingSession(takesMouseButtons: Bool = false, onKey: @escaping (NSEvent) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let targetWindow = NSApp.keyWindow
            ?? NSApp.mainWindow
            ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey })
        targetWindow?.makeKeyAndOrderFront(nil)
        targetWindow?.makeFirstResponder(nil)
        guard let targetWindow else {
            stopShortcutRecording()
            lastErrorMessage = "Open the TilePilot window to record a shortcut."
            lastActionMessage = nil
            return
        }

        lastErrorMessage = nil
        lastActionMessage = nil
        // Keyboard layers and shortcuts would otherwise act on the keys being recorded.
        keyboardLayerEventTap.setSuspended(true)
        shortcutListener.setSuspended(true)
        let session = ShortcutRecordingSession()
        shortcutRecordingSession = session
        let capturesGlobalShortcuts = session.start(window: targetWindow, takesMouseButtons: takesMouseButtons) { [weak self] event in
            guard let self else { return }
            if ShortcutRecordingKey.cancelsRecording(event) {
                self.stopShortcutRecording()
                return
            }
            onKey(event)
        } onCancel: { [weak self] in
            self?.stopShortcutRecording()
        }
        if !capturesGlobalShortcuts {
            lastActionMessage = "Recording in TilePilot. Shortcuts already used by other apps may be intercepted; choose an unused combination."
        }
    }
}
