import Foundation

@MainActor
extension AppModel {
func runFeatureControl(_ featureID: FeatureControlID, appContext: String? = nil) {
    if lastActionMessage != nil { lastActionMessage = nil }
    Self.$notesFailures.withValue(true) { performFeatureControl(featureID, appContext: appContext) }
}

private func performFeatureControl(_ featureID: FeatureControlID, appContext: String?) {
    // Most actions go on after this returns, and in the background App Nap would slow every step.
    let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Action")
    Task {
        try? await Task.sleep(for: .seconds(10))
        ProcessInfo.processInfo.endActivity(activity)
    }
    let row = featureControlRow(forID: featureID)
    let definition = featureDefinitions.first(where: { $0.id == featureID })

    guard row != nil || definition != nil else {
        lastErrorMessage = "Feature is no longer available."
        lastActionMessage = nil
        return
    }

    if row == nil {
        rebuildShortcutPresentationCaches()
    }

    let resolvedRow = featureControlRow(forID: featureID)
    let disabledReason = resolvedRow?.disabledReason ?? definition.flatMap(featureDisabledReason(for:))
    if let disabledReason {
        lastErrorMessage = disabledReason
        lastActionMessage = nil
        return
    }
    if featureID == Self.soloWindowFeatureID {
        soloWindow.toggle()
        return
    }
    if featureID == Self.backdropFeatureID {
        backdrop.toggle()
        return
    }
    if featureID == Self.backdropBackFeatureID {
        backdrop.move(.back)
        return
    }
    if featureID == Self.backdropForwardFeatureID {
        backdrop.move(.forward)
        return
    }
    if featureID.rawValue == "app.keep-on-top-when-floating" {
        let selectedApp = appContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let focusedApp = focusedAppName
        let candidateApps = [selectedApp ?? "", focusedApp ?? ""]
        guard let appName = candidateApps.first(where: { !$0.isEmpty }) else {
            lastErrorMessage = "No app available to apply keep-on-top."
            lastActionMessage = nil
            return
        }
        toggleKeepFrontWhenFloating(for: appName)
        return
    }
    if featureID.rawValue == "app.never-auto-tile" {
        let selectedApp = appContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let focusedApp = focusedAppName
        let candidateApps = [selectedApp ?? "", focusedApp ?? ""]
        guard let appName = candidateApps.first(where: { !$0.isEmpty }) else {
            lastErrorMessage = "No app available to mark Never Auto-Tile."
            lastActionMessage = nil
            return
        }
        toggleNeverAutoTile(for: appName)
        return
    }
    if let templateID = templateID(from: featureID) {
        applyWindowLayoutTemplate(templateID: templateID)
        return
    }
    if let workSetID = workSetID(from: featureID) {
        activateWorkSet(workSetID: workSetID)
        return
    }
    if let workSetID = workSetIDForAssignWindowFeature(from: featureID) {
        assignFocusedWindowToWorkSet(workSetID)
        return
    }
    if featureID == Self.cycleWorkSetsFeatureID {
        cycleWorkSetsCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.bring-floating-front" {
        bringFloatingWindowsToFrontCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.set-floating-all-visible" {
        setVisibleWindowsFloatingCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.set-tiled-all-visible" {
        setVisibleWindowsTiledCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.grid-floating" {
        applyFloatingGridToCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.grid-auto-tiled" {
        rebuildTileLayoutCurrentDesktop()
        return
    }
    if featureID.rawValue == "screen.pick-windows-to-tile" {
        presentRecentWindowTiler()
        return
    }
    if featureID == Self.undoArrangementFeatureID {
        undoArrangement()
        return
    }
    if featureID == Self.redoArrangementFeatureID {
        redoArrangement()
        return
    }
    if featureID.rawValue == "app.open-megamap" {
        presentMegamap()
        return
    }
    if featureID.rawValue == "app.run-guided-setup" {
        presentSetupGuide()
        return
    }
    if featureID == Self.changeShortcutFeatureID {
        presentShortcutChange()
        return
    }
    if featureID.rawValue == "app.refresh-megamap" {
        refreshMegamap()
        return
    }
    if featureID == Self.workAreaFillFeatureID {
        performTilePilotAction(.fillWorkArea)
        return
    }
    if featureID == Self.workAreaToggleFeatureID {
        toggleAllWorkAreas()
        return
    }
    if featureID == Self.holdToMoveToggleFeatureID {
        toggleHoldToMoveFromShortcut()
        return
    }
    if let setting = QuickSetting(featureID) {
        toggle(setting)
        return
    }
    // A line that opens this feature's own link would only come back here; run the action instead.
    if let entry = resolvedRow?.shortcutEntry, !entry.command.contains(tilePilotFeatureURL(featureID)) {
        runShortcut(entry)
        return
    }
    if let actionID = resolvedRow?.actionID ?? definition?.actionID {
        performTilePilotAction(actionID)
        return
    }
    if let command = resolvedRow?.preferredCommand ?? definition?.preferredCommand {
        runShortcutCommand(command, shortcutLabel: resolvedRow?.title ?? definition?.title ?? "Feature")
        return
    }
    lastErrorMessage = "No shortcut assigned yet. Use Set Shortcut in Shortcuts."
    lastActionMessage = nil
}

func assignShortcut(combo: String, to featureID: FeatureControlID) {
    guard let definition = featureDefinitions.first(where: { $0.id == featureID }) else {
        lastErrorMessage = "Unknown feature."
        lastActionMessage = nil
        return
    }
    guard let preferredCommand = definition.preferredCommand else {
        lastErrorMessage = "This feature has no assignable command yet."
        lastActionMessage = nil
        return
    }
    let normalizedTarget = normalizedShortcutCombo(combo)
    guard !normalizedTarget.isEmpty else {
        lastErrorMessage = "Shortcut cannot be empty."
        lastActionMessage = nil
        return
    }

    if let conflict = shortcutEntries.first(where: {
        normalizedShortcutCombo($0.combo) == normalizedTarget &&
            (featureDefinition(for: $0)?.id != featureID)
    }) {
        let conflictName = featureDefinition(for: conflict)?.title ?? shortcutTitle(conflict)
        let suggestions = suggestShortcutAlternatives(for: combo)
        let suggestionText = suggestions.isEmpty ? "" : " Try: \(suggestions.joined(separator: ", "))."
        lastErrorMessage = "Shortcut already used by \(conflictName).\(suggestionText)"
        lastActionMessage = nil
        return
    }
    guard !keySenderUses(combo) else { return }

    let marker = ManagedShortcuts.featureMarker(featureID.rawValue)
    changeManagedShortcuts { body in
        // New keys keep the rest: pressed twice, and the apps it works in.
        var statement = ManagedShortcuts.statement(below: marker, in: body).flatMap { try? ShortcutStatement($0) }
            ?? ShortcutStatement(presses: [combo], elsewhere: .run(preferredCommand))
        statement.record(combo)
        statement.setMainAction(.run(preferredCommand))
        return ManagedShortcuts.setting(statement.text, below: marker, in: body)
    }
}

func assignShortcut(combo: String, to entry: ShortcutEntry) {
    let normalizedTarget = normalizedShortcutCombo(combo)
    guard !normalizedTarget.isEmpty else {
        lastErrorMessage = "Shortcut cannot be empty."
        lastActionMessage = nil
        return
    }

    if let conflict = shortcutEntries.first(where: {
        normalizedShortcutCombo($0.combo) == normalizedTarget && $0.stableKey != entry.stableKey
    }) {
        let conflictName = featureDefinition(for: conflict)?.title ?? shortcutTitle(conflict)
        let suggestions = suggestShortcutAlternatives(for: combo)
        let suggestionText = suggestions.isEmpty ? "" : " Try: \(suggestions.joined(separator: ", "))."
        lastErrorMessage = "Shortcut already used by \(conflictName).\(suggestionText)"
        lastActionMessage = nil
        return
    }

    guard !keySenderUses(combo) else { return }

    Task { await saveShortcutCombo(combo, for: entry) }
}

/// Gives the entry's own line in skhdrc new keys and listens for them. Returns whether it was saved.
@discardableResult
func saveShortcutCombo(_ combo: String, for entry: ShortcutEntry) async -> Bool {
    await changeShortcut(
        at: entry.sourceLine, keys: entry.combo, in: entry.sourceFile, saying: "Shortcut updated for \(shortcutTitle(entry))."
    ) { statement in
        var statement = statement
        statement.record(combo)
        return statement
    }
}

/// Changes one shortcut where it stands in skhdrc, or takes it out when "change" returns nil, then
/// listens for the result. Returns whether it was saved.
@discardableResult
func changeShortcut(
    at line: Int,
    keys: String,
    in file: String = ShortcutFile.path,
    saying message: String,
    _ change: (ShortcutStatement) -> ShortcutStatement?
) async -> Bool {
    let path = NSString(string: file).expandingTildeInPath
    do {
        let document = try await configFilesService.loadDocument(path: path)
        // The file may have changed since it was read; never rewrite some other line.
        guard let rewritten = ShortcutFile.changing(shortcutAt: line, keys: keys, in: document.content, change) else {
            lastErrorMessage = "Could not update shortcut: line \(line) of skhdrc has changed. Try again."
            lastActionMessage = nil
            await refreshShortcuts()
            return false
        }
        _ = try await configFilesService.saveFile(path: path, content: rewritten)
        await refreshShortcuts()
        // A later save from the Config tab starts from this file, not from an older draft.
        if !isManagedConfigDraftDirty { await reloadManagedConfigDraft() }
        await applySavedShortcuts(saying: message)
        return true
    } catch {
        lastErrorMessage = "Failed to update shortcut: \(error.localizedDescription)"
        lastActionMessage = nil
        return false
    }
}

func removeShortcut(for featureID: FeatureControlID) {
    changeManagedShortcuts { ManagedShortcuts.setting(nil, below: ManagedShortcuts.featureMarker(featureID.rawValue), in: $0) }
}

func suggestShortcutAlternatives(for combo: String) -> [String] {
    let used = Set(shortcutEntries.map { normalizedShortcutCombo($0.combo) })
    // Keys the release defaults leave free: Hyper + digit, then unused ⌃⇧⌥ letters.
    let pool = (1...9).map { "ctrl + shift + alt + cmd - \($0)" }
        + ["d", "e", "x", "y", "h", "q", "w"].map { "ctrl + shift + alt - \($0)" }
    let normalizedCurrent = normalizedShortcutCombo(combo)
    return pool.filter { candidate in
        let normalizedCandidate = normalizedShortcutCombo(candidate)
        return normalizedCandidate != normalizedCurrent && !used.contains(normalizedCandidate)
    }
    .prefix(4)
    .map { $0 }
}

private func toggle(_ setting: QuickSetting) {
    switch setting {
    case .tiling:
        toggleTiling()
    case .desktopScrub:
        setDesktopScrubEnabled(!desktopScrubEnabled)
        lastErrorMessage = desktopScrubStatusIsError ? desktopScrubStatusMessage : nil
        lastActionMessage = lastErrorMessage == nil ? "Desktop Scrub \(desktopScrubEnabled ? "on" : "off")." : nil
    case .hoverFocus:
        setHoverFocusMode(windowBehaviorPolicyDraft.hoverFocusMode == .off ? .autofocus : .off)
    case .pointerFollowsFocus:
        setMouseFollowsFocusEnabled(!windowBehaviorPolicyDraft.mouseFollowsFocusEnabled)
    case .windowBadges:
        toggleWindowBadgeOverlay()
    case .windowOutlines:
        toggleWindowOutlineOverlay()
    case .workAreaMenuBar:
        setSystemBarEnabledForAllWorkAreas(nil)
    }
}

/// Read when it's shown, because rows keep theirs until the next rebuild.
func disabledReason(for setting: QuickSetting) -> String? {
    switch setting {
    case .tiling: return tilingDisabledReason
    case .hoverFocus, .pointerFollowsFocus: return windowControlDisabledReason
    case .workAreaMenuBar: return workAreas.isEmpty ? "Set up a Work Area first." : nil
    case .desktopScrub, .windowBadges, .windowOutlines: return nil
    }
}

func featureDisabledReason(for gate: FeatureCapabilityGate) -> String? {
    switch gate {
    case .none:
        return nil
    case .windowControl:
        return windowControlDisabledReason
    }
}

func featureDisabledReason(for definition: FeatureDefinition) -> String? {
    if let templateID = templateID(from: definition.id) {
        guard let template = windowLayoutTemplate(withID: templateID) else {
            return "Template no longer exists."
        }
        return templateApplyDisabledReason(template)
    }
    if let workSetID = workSetID(from: definition.id) {
        guard let workSet = workSet(withID: workSetID) else {
            return "Work Set no longer exists."
        }
        return workSetActivationDisabledReason(workSet)
    }
    if let workSetID = workSetIDForAssignWindowFeature(from: definition.id) {
        guard workSet(withID: workSetID) != nil else {
            return "Work Set no longer exists."
        }
        return nil
    }
    if definition.id == Self.cycleWorkSetsFeatureID {
        return cycleWorkSetsDisabledReason()
    }
    return featureDisabledReason(for: definition.capabilityGate)
}

func normalizedShortcutCombo(_ combo: String) -> String {
    ShortcutComboIdentity.normalized(combo)
}
}
