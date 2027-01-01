import Foundation

@MainActor
extension AppModel {
    private static let toolPinsConvertedKey = "TilePilot.convertedFixedToolsToPins"
    private static let quickSettingPinsConvertedKey = "TilePilot.convertedQuickSettingsToPins"
    private static let backdropPinnedKey = "TilePilot.pinnedBackdropOnce"

    var releaseDefaultsResetButtonTitle: String {
        "Restore All Default Settings"
    }

    func ensureReleaseDefaultsInitializedIfNeeded() async {
        guard !hasAttemptedReleaseDefaultsInitialization else { return }
        hasAttemptedReleaseDefaultsInitialization = true

        removeOldDefaultsCopies()

        let profile = releaseDefaultsService.currentProfile()
        let defaults = UserDefaults.standard
        let initialized = defaults.bool(forKey: AppModel.releaseDefaultsInitializedDefaultsKey)
        if !initialized {
            let hasLegacyFootprint = await detectLegacySettingsFootprint()
            if hasLegacyFootprint {
                defaults.set(true, forKey: AppModel.releaseDefaultsInitializedDefaultsKey)
                convertFixedToolsToPins()
                convertQuickSettingsToPins()
                pinBackdropOnce()
                defaults.set(profile.profileVersion, forKey: AppModel.releaseDefaultsSeenVersionDefaultsKey)
                return
            }
            await applyReleaseDefaultsProfile(profile, mode: .firstInstall)
            return
        }

        convertFixedToolsToPins()
        convertQuickSettingsToPins()
        pinBackdropOnce()
        defaults.set(profile.profileVersion, forKey: AppModel.releaseDefaultsSeenVersionDefaultsKey)
    }

    /// Previously these tools were visible even without a pin. Keep them once on upgrade,
    /// retaining the relative order of every existing pin. Subsequent launches use only saved pins.
    func convertFixedToolsToPins() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.toolPinsConvertedKey) else { return }
        let additions = ReleaseDefaultsService.defaultToolPins.filter { !pinnedFeatureControlIDs.contains($0) }
        if !additions.isEmpty {
            pinnedFeatureControlIDs.insert(contentsOf: additions, at: 0)
            let order = additions.map { "feature.\($0)" }
            shortcutsCustomOrderIDs = order + shortcutsCustomOrderIDs.filter { !order.contains($0) }
            persistPinnedFeatureControlIDs()
            persistShortcutsCustomOrderIDs()
            rebuildShortcutPresentationCaches()
        }
        defaults.set(true, forKey: Self.toolPinsConvertedKey)
    }

    /// Up to 0.6.0, these switches had a part of the menu of their own, below the pins. Once, they
    /// become pins and stay there, after the ones already in the list.
    func convertQuickSettingsToPins() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.quickSettingPinsConvertedKey) else { return }
        let additions = ReleaseDefaultsService.defaultSettingPins.filter { !pinnedFeatureControlIDs.contains($0) }
        let earlierPins = pinnedFeatureControlIDs.map { "feature.\($0)" } + pinnedDirectionalGroupIDs.map { "directional.\($0)" }
            + pinnedShortcutKeys.map { "shortcut.\($0)" }
        let order = additions.map { "feature.\($0)" }
        let saved = shortcutsCustomOrderIDs.filter { !order.contains($0) }
        pinnedFeatureControlIDs += additions
        shortcutsCustomOrderIDs = saved + earlierPins.filter { !saved.contains($0) } + order
        persistPinnedFeatureControlIDs()
        persistShortcutsCustomOrderIDs()
        rebuildShortcutPresentationCaches()
        defaults.set(true, forKey: Self.quickSettingPinsConvertedKey)
    }

    /// Tools start pinned, and this one is newer than most saved pins. It joins the others once, right after
    /// Solo Window or else at the end. A menu that has no tools left stays that way.
    func pinBackdropOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.backdropPinnedKey) else { return }
        defaults.set(true, forKey: Self.backdropPinnedKey)
        guard !isFeaturePinned(Self.backdropFeatureID), pinnedFeatureControlIDs.contains(where: { TilePilotTool(rawValue: $0) != nil }) else { return }
        let id = "feature.\(Self.backdropFeatureID.rawValue)", solo = "feature.\(Self.soloWindowFeatureID.rawValue)"
        let pins = Set(pinnedFeatureControlIDs.map { "feature.\($0)" } + pinnedDirectionalGroupIDs.map { "directional.\($0)" }
            + pinnedShortcutKeys.map { "shortcut.\($0)" })
        var order = shortcutsCustomOrderIDs.filter { $0 != id }
        let neighbor = pins.contains(solo) ? order.firstIndex(of: solo) : order.lastIndex(where: pins.contains)
        order.insert(id, at: neighbor.map { $0 + 1 } ?? order.count)
        pinnedFeatureControlIDs.append(Self.backdropFeatureID.rawValue)
        shortcutsCustomOrderIDs = order
        persistPinnedFeatureControlIDs()
        persistShortcutsCustomOrderIDs()
        rebuildShortcutPresentationCaches()
    }

    /// Up to 0.5.0, every version left a copy of its defaults on disk, which nothing read.
    private func removeOldDefaultsCopies() {
        let folder = URL(fileURLWithPath: NSString(string: "~/Library/Application Support/TilePilot/Defaults").expandingTildeInPath)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("release-defaults-") { try? FileManager.default.removeItem(at: file) }
        // Leaves the folder alone if anything else is in it.
        rmdir(folder.path)
    }

    func resetToReleaseDefaults() {
        Task { [weak self] in
            guard let self else { return }
            await self.applyReleaseDefaultsProfile(self.releaseDefaultsService.currentProfile(), mode: .manualReset)
        }
    }

    private func detectLegacySettingsFootprint() async -> Bool {
        if releaseDefaultsService.hasLegacyUserDefaultsFootprint() {
            return true
        }
        if let state = try? await configService.loadConfigDocument() {
            if state.hasManagedSection {
                return true
            }
            if state.fileExists && !state.fullContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        if let state = try? await yabaiRulesConfigService.loadConfigDocument() {
            if state.hasManagedSection {
                return true
            }
            if state.fileExists && !state.fullContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        if !(await ManagedHelperService.shared.detectExistingExternalHelpers()).isEmpty {
            return true
        }
        return false
    }

    private func applyReleaseDefaultsProfile(_ profile: ReleaseDefaultsProfile, mode: ReleaseDefaultsApplyMode) async {
        if isSavingConfig || isSavingYabaiConfig || isRestoringConfig || isRestoringYabaiConfig {
            lastErrorMessage = "Please wait for current save/restore operations to finish."
            lastActionMessage = nil
            return
        }

        let previousPolicy = (try? await yabaiRulesConfigService.loadConfigDocument())?.policy ?? originalWindowBehaviorPolicy

        do {
            try await configService.saveManagedSection(body: profile.configState.managedShortcuts)
        } catch {
            lastErrorMessage = "Applying release defaults failed while saving skhdrc: \(error.localizedDescription)"
            lastActionMessage = nil
            return
        }

        do {
            try await yabaiRulesConfigService.saveWindowBehaviorPolicy(profile.configState.windowBehaviorPolicy)
        } catch {
            lastErrorMessage = "Applying release defaults failed while saving yabairc: \(error.localizedDescription)"
            lastActionMessage = nil
            return
        }

        applyReleaseDefaultsUserState(profile.userState)

        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Self.toolPinsConvertedKey)
        defaults.set(true, forKey: Self.quickSettingPinsConvertedKey)
        defaults.set(true, forKey: Self.backdropPinnedKey)
        defaults.set(true, forKey: AppModel.releaseDefaultsInitializedDefaultsKey)
        defaults.set(profile.profileVersion, forKey: AppModel.releaseDefaultsAppliedVersionDefaultsKey)
        defaults.set(profile.profileVersion, forKey: AppModel.releaseDefaultsSeenVersionDefaultsKey)

        await applySavedShortcuts()
        if RunningYabai.isRunning {
            await applyWindowBehaviorRuntime(previous: previousPolicy, current: profile.configState.windowBehaviorPolicy)
        } else {
            await refreshWindowBehaviorConfig()
        }
        await refreshConfig()
        await refreshShortcuts()
        await refreshLiveState()
        await refreshDoctor()
        await refreshBootstrapSetup()

        switch mode {
        case .firstInstall:
            lastActionMessage = "Applied release defaults \(profile.profileVersion) on first launch."
        case .manualReset:
            lastActionMessage = "Applied release defaults \(profile.profileVersion)."
        }
        lastErrorMessage = nil
    }

    private func applyReleaseDefaultsUserState(_ state: ReleaseDefaultsUserState) {
        pinnedFeatureControlIDs = Array(NSOrderedSet(array: state.pinnedFeatureControlIDs)) as? [String] ?? state.pinnedFeatureControlIDs
        pinnedDirectionalGroupIDs = Array(NSOrderedSet(array: state.pinnedDirectionalGroupIDs)) as? [String] ?? state.pinnedDirectionalGroupIDs
        shortcutsCustomOrderIDs = Array(NSOrderedSet(array: state.shortcutsCustomOrderIDs)) as? [String] ?? state.shortcutsCustomOrderIDs
        windowLayoutTemplates = state.windowLayoutTemplates
        floatingGridGap = state.floatingGridGap
        workSets = state.workSets
        activeWorkSetIDsByScope = state.activeWorkSetIDsByScope
        pinnedShortcutKeys = []
        persistPinnedFeatureControlIDs()
        persistPinnedDirectionalGroupIDs()
        persistPinnedShortcutKeys()
        persistShortcutsCustomOrderIDs()
        persistWindowLayoutTemplates()
        persistWorkSets()

        showWindowBadgeOverlay = state.showWindowBadgeOverlay
        UserDefaults.standard.set(showWindowBadgeOverlay, forKey: AppModel.showWindowBadgeOverlayDefaultsKey)
        showWindowOutlineOverlay = state.showWindowOutlineOverlay
        UserDefaults.standard.set(showWindowOutlineOverlay, forKey: AppModel.showWindowOutlineOverlayDefaultsKey)
        windowOutlineOverlayBaseWidth = state.windowOutlineOverlayBaseWidth
        UserDefaults.standard.set(windowOutlineOverlayBaseWidth, forKey: AppModel.windowOutlineOverlayBaseWidthDefaultsKey)
        tiledOverlayAccentColor = state.tiledOverlayAccentColor
        UserDefaults.standard.set(state.tiledOverlayAccentColor.userDefaultsArray, forKey: AppModel.tiledOverlayAccentColorDefaultsKey)
        floatingOverlayAccentColor = state.floatingOverlayAccentColor
        UserDefaults.standard.set(state.floatingOverlayAccentColor.userDefaultsArray, forKey: AppModel.floatingOverlayAccentColorDefaultsKey)
        desktopScrubEnabled = state.desktopScrubEnabled
        desktopScrubTriggerModifiers = DesktopScrubModifier.normalize(state.desktopScrubTriggerModifiers)
        desktopScrubTriggerCharacter = state.desktopScrubTriggerCharacter
        desktopScrubSensitivity = state.desktopScrubSensitivity
        desktopScrubInvertDirection = state.desktopScrubInvertDirection
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
        applyHoldToMoveSettings(state.holdToMove)
        coverColor = state.coverColor
        soloWindowSettings = state.soloWindow
        backdropSettings = state.backdrop
        raiseOnFloatToggleEnabled = state.raiseOnFloatToggleEnabled
        UserDefaults.standard.set(raiseOnFloatToggleEnabled, forKey: AppModel.raiseOnFloatToggleDefaultsKey)
        performancePreset = state.performanceSettings.preset
        performanceForegroundPollingSeconds = state.performanceSettings.foregroundPollingSeconds
        performanceBackgroundPollingSeconds = state.performanceSettings.backgroundPollingSeconds
        performanceKeepOnTopEnforcementSeconds = state.performanceSettings.keepOnTopEnforcementSeconds
        miniMapHoverTitlesEnabled = state.performanceSettings.miniMapHoverTitlesEnabled
        hideMinimizedHelperWindowsInMaps = state.performanceSettings.hideMinimizedHelperWindowsInMaps
        performanceFastLiveRefreshEnabled = state.performanceSettings.fastLiveRefreshEnabled
        keepOnTopEnforcementEnabled = state.performanceSettings.keepOnTopEnforcementEnabled
        persistPerformanceSettings()

        appForegroundPolicyByName = state.appForegroundPolicyByName
        persistAppForegroundPolicies()
        workAreas = state.workAreas
        persistWorkAreas()
        workAreaSessionAllowedWindowIDs = []
        workAreaUnfitWindows = []
        resetIntros()
        reconcileShortcutsCustomOrderIDsToCurrentItems()
        refreshWindowBadges()
    }
}
