import AppKit

/// What the Change a Shortcut window shows.
struct ShortcutChangeState {
    enum Phase {
        /// Waiting for the shortcut to change.
        case choosing
        /// Waiting for its new keys.
        case recording
        case saving
        case saved
    }

    var phase: Phase = .choosing
    /// The shortcut being changed, once it has been pressed.
    var entry: ShortcutEntry?
    var title = ""
    var newCombo: String?
    /// Why the last key press changed nothing.
    var note: String?

    var isWaitingForKeys: Bool { phase == .choosing || phase == .recording }
}

/// Change a Shortcut: press the shortcut you want to change, then its new keys. A layer key
/// (trigger held + key) opens the key window for that key instead.
@MainActor
extension AppModel {
    static let changeShortcutFeatureID: FeatureControlID = "app.change-shortcut"

    func presentShortcutChange() {
        acknowledgeInitialStatusIfNeeded()
        guard !isSavingConfig else {
            lastErrorMessage = "Wait for the current shortcut to finish saving, then try again."
            lastActionMessage = nil
            return
        }
        dismissShortcutChange()
        stopShortcutRecording()
        shortcutChangeState = ShortcutChangeState()
        // skhdrc may have been edited outside TilePilot since it was last read.
        Task { await refreshShortcuts() }
    }

    func dismissShortcutChange() {
        guard let state = shortcutChangeState else { return }
        shortcutChangeCloseTask?.cancel()
        shortcutChangeCloseTask = nil
        shortcutChangeState = nil
        // After a save the recording session is already gone, and another may have started.
        if state.phase != .saved { stopShortcutRecording() }
    }

    /// Called once the window is key: catches keys ahead of skhd, without running them.
    func beginShortcutChangeCapture(in window: NSWindow) {
        guard shortcutChangeState?.phase == .choosing else { return }
        let session = ShortcutRecordingSession()
        shortcutRecordingSession = session
        let capturesGlobalShortcuts = session.start(
            window: window,
            requiresActiveApp: false,
            passesKey: { [weak self] event in self?.shortcutChangeLeavesKeyToLayers(event) ?? false },
            onRecord: { [weak self] event in self?.handleShortcutChangeKey(event) },
            onCancel: { [weak self] in self?.dismissShortcutChange() }
        )
        keyboardLayerEventTap.setEditsKeys(true)
        if !capturesGlobalShortcuts {
            shortcutChangeState?.note = "TilePilot needs Accessibility to catch shortcuts here."
        }
    }

    /// While choosing, a layer's trigger and the keys pressed with it go on to the layer, which
    /// opens the key window. The shortcut a Hyper layer presses is TilePilot's own event and is
    /// caught here like one typed by hand.
    private func shortcutChangeLeavesKeyToLayers(_ event: NSEvent) -> Bool {
        guard shortcutChangeState?.phase == .choosing else { return false }
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == KeyboardLayerEventTap.syntheticEventMarker {
            return false
        }
        return keyboardLayerEventTap.claimsKeyDown(event.keyCode, modifiers: KeyboardLayerModifiers(event.modifierFlags))
    }

    private func handleShortcutChangeKey(_ event: NSEvent) {
        guard let state = shortcutChangeState, state.isWaitingForKeys else { return }
        if ShortcutRecordingKey.cancelsRecording(keyCode: event.keyCode, modifiers: event.modifierFlags) {
            dismissShortcutChange()
            return
        }
        guard let combo = ShortcutRecordingKey.combo(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            unmodifiedCharacters: event.characters(byApplyingModifiers: [])
        ) else {
            shortcutChangeState?.note = "That key can't be a shortcut. Press another."
            return
        }
        if state.phase == .choosing {
            chooseShortcutToChange(combo)
        } else if let entry = state.entry {
            if ShortcutRecordingKey.blocksTyping(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                shortcutChangeState?.note = "Add Control, Option, or Command. On its own, that key would stop typing in every app."
                return
            }
            changeShortcut(entry, to: combo)
        }
    }

    private func chooseShortcutToChange(_ combo: String) {
        guard let entry = ShortcutChangePlanner.entry(pressed: combo, in: shortcutEntries) else {
            shortcutChangeState?.note = "Nothing uses \(displayShortcutComboSymbols(from: combo)). Press the shortcut you want to change."
            return
        }
        shortcutChangeState?.entry = entry
        shortcutChangeState?.title = featureDefinition(for: entry)?.title ?? shortcutTitle(entry)
        shortcutChangeState?.note = nil
        shortcutChangeState?.phase = .recording
        // From here every key is part of the new shortcut, layer triggers included.
        keyboardLayerEventTap.setEditsKeys(false)
        keyboardLayerEventTap.setSuspended(true)
    }

    private func changeShortcut(_ entry: ShortcutEntry, to combo: String) {
        switch ShortcutChangePlanner.verdict(newCombo: combo, for: entry, in: shortcutEntries) {
        case .unchanged:
            dismissShortcutChange()
        case .taken(let other):
            let otherTitle = featureDefinition(for: other)?.title ?? shortcutTitle(other)
            shortcutChangeState?.note = "\(displayShortcutComboSymbols(from: combo)) already runs \(otherTitle). Press another shortcut."
        case .free:
            shortcutChangeState?.note = nil
            shortcutChangeState?.newCombo = combo
            shortcutChangeState?.phase = .saving
            let session = shortcutRecordingSession
            Task { [weak self] in
                guard let self else { return }
                let saved = await self.saveShortcutCombo(combo, for: entry)
                self.finishShortcutChange(saved: saved, session: session)
            }
        }
    }

    private func finishShortcutChange(saved: Bool, session: ShortcutRecordingSession?) {
        guard shortcutChangeState?.phase == .saving else { return }
        guard saved else {
            // The session is still catching keys unless another recorder took over meanwhile.
            guard let session, session === shortcutRecordingSession else {
                dismissShortcutChange()
                return
            }
            // The shortcut list was reread, so start again from the shortcut to change.
            var state = ShortcutChangeState()
            state.note = lastErrorMessage ?? "The shortcut couldn't be saved."
            shortcutChangeState = state
            keyboardLayerEventTap.setSuspended(false)
            keyboardLayerEventTap.setEditsKeys(true)
            return
        }
        shortcutChangeState?.phase = .saved
        stopShortcutRecording()
        shortcutChangeCloseTask?.cancel()
        shortcutChangeCloseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled, let self, self.shortcutChangeState?.phase == .saved else { return }
            self.shortcutChangeState = nil
        }
    }
}

/// Which shortcut a key press means, and whether new keys are free for it.
enum ShortcutChangePlanner {
    enum Verdict: Equatable {
        case free
        case unchanged
        case taken(by: ShortcutEntry)

        static func == (lhs: Verdict, rhs: Verdict) -> Bool {
            switch (lhs, rhs) {
            case (.free, .free), (.unchanged, .unchanged): return true
            case (.taken(let left), .taken(let right)): return left.stableKey == right.stableKey
            default: return false
            }
        }
    }

    /// The skhd line these keys run; the first in the file when several lines use them.
    static func entry(pressed combo: String, in entries: [ShortcutEntry]) -> ShortcutEntry? {
        let pressed = ShortcutComboIdentity.normalized(combo)
        return entries
            .filter { ShortcutComboIdentity.normalized($0.combo) == pressed }
            .min { $0.sourceLine < $1.sourceLine }
    }

    static func verdict(newCombo: String, for entry: ShortcutEntry, in entries: [ShortcutEntry]) -> Verdict {
        let target = ShortcutComboIdentity.normalized(newCombo)
        if target == ShortcutComboIdentity.normalized(entry.combo) { return .unchanged }
        if let other = entries.first(where: {
            ShortcutComboIdentity.normalized($0.combo) == target && $0.stableKey != entry.stableKey
        }) {
            return .taken(by: other)
        }
        return .free
    }
}
