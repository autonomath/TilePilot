import AppKit

private struct RecentWindowTilerDesktopState {
    let spaceIndex: Int
    let display: DisplayState?
    let windows: [WindowState]
    let primaryWindowIDs: Set<Int>
    let tilingEnabledBySpaceIndex: [Int: Bool]
    let targetOptions: [RecentWindowTilerTargetOption]
}

private struct RecentWindowTilerTemplateApplyResult {
    let assignedCount: Int
    let ignoredSelectedCount: Int
    let emptyConstrainedSlotCount: Int
    let missingAssignedCount: Int
    let updated: Int
    let failed: Int
    let primaryFocused: Bool
}

@MainActor
extension AppModel {
    func presentRecentWindowTiler() {
        acknowledgeInitialStatusIfNeeded()
        if let windowControlDisabledReason {
            lastErrorMessage = windowControlDisabledReason
            lastActionMessage = nil
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshLiveState()
            guard let state = await self.currentDesktopWindowsForRecentWindowTiler() else { return }
            let candidates = self.recentWindowTilerCandidates(
                from: state.windows,
                primaryWindowIDs: state.primaryWindowIDs,
                tilingEnabledBySpaceIndex: state.tilingEnabledBySpaceIndex
            )
            guard !candidates.isEmpty else {
                self.lastErrorMessage = "No controllable windows on the current desktop."
                self.lastActionMessage = nil
                self.recentWindowTilerState = nil
                return
            }

            let displayFrame = self.recentWindowTilerDisplayFrame(display: state.display)
            let templateOptions = self.recentWindowTilerTemplateOptions(display: state.display)
            let defaultMode = self.recentWindowTilerDefaultMode(templateOptions: templateOptions)
            let selectedTemplateID = self.recentWindowTilerDefaultTemplateID(templateOptions: templateOptions)
            let backdropEnabled = UserDefaults.standard.bool(
                forKey: AppModel.recentWindowTilerBackdropEnabledDefaultsKey
            )
            let backdropColor = self.recentWindowTilerBackdropColor()
            let prepared = self.preparedRecentWindowTilerCandidates(
                candidates,
                mode: defaultMode,
                selectedTemplateID: selectedTemplateID,
                templateOptions: templateOptions,
                displayFrame: displayFrame
            )
            self.recentWindowTilerState = RecentWindowTilerPresentationState(
                candidates: prepared.candidates,
                selectedWindowIDs: prepared.selectedWindowIDs,
                mode: defaultMode,
                backdropEnabled: backdropEnabled,
                backdropColor: backdropColor,
                targetSpaceIndex: state.spaceIndex,
                targetDisplayID: state.display?.id,
                targetOptions: state.targetOptions,
                displayAspectRatio: self.recentWindowGridAspectRatio(display: state.display),
                displayFrame: displayFrame,
                tilingArea: self.tilingAreaSize(spaceIndex: state.spaceIndex),
                templateOptions: templateOptions,
                selectedTemplateID: selectedTemplateID,
                templateSlotWindowIDs: prepared.templateSlotWindowIDs
            )
            self.lastErrorMessage = nil
        }
    }

    func dismissRecentWindowTiler() {
        recentWindowTilerState = nil
    }

    func refreshRecentWindowTiler() {
        guard let state = recentWindowTilerState else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshRecentWindowTilerSnapshot(preserving: state)
        }
    }

    func setRecentWindowTilerTargetDisplay(_ displayID: Int) {
        guard let state = recentWindowTilerState,
              let target = state.targetOptions.first(where: { $0.displayID == displayID }),
              state.targetDisplayID != target.displayID else {
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshRecentWindowTilerSnapshot(
                preserving: state,
                targetSpaceIndex: target.spaceIndex,
                targetDisplayID: target.displayID,
                resetSelection: true
            )
        }
    }

    func focusRecentWindowTilerCandidate(windowID: Int) {
        focusWindow(windowID: windowID)
    }

    func closeRecentWindowTilerCandidate(windowID: Int) {
        guard let state = recentWindowTilerState,
              let candidate = state.candidates.first(where: { $0.windowID == windowID }) else {
            return
        }
        let knownWindow = (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.first(where: { $0.id == windowID })

        Task { @MainActor [weak self] in
            guard let self else { return }
            let closeRequested = await self.closeRecentWindowTilerWindow(windowID: windowID, knownWindow: knownWindow)
            guard closeRequested else {
                self.lastErrorMessage = "Could not close \(candidate.app)."
                self.lastActionMessage = nil
                return
            }

            self.removeRecentWindowTilerCandidate(windowID: windowID)
            self.lastActionMessage = "Close requested for \(candidate.app)."
            self.lastErrorMessage = nil

            try? await Task.sleep(for: .milliseconds(260))
            if let updatedState = self.recentWindowTilerState {
                await self.refreshRecentWindowTilerSnapshot(preserving: updatedState, keepsOrder: true)
            }
        }
    }

    func toggleRecentWindowTilerSelection(windowID: Int) {
        guard var state = recentWindowTilerState,
              state.candidates.contains(where: { $0.windowID == windowID }) else {
            return
        }
        state.highlightedWindowID = windowID
        if state.selectedWindowIDs.contains(windowID) {
            state.selectedWindowIDs.remove(windowID)
            if state.mode == .template {
                state.templateSlotWindowIDs = state.templateSlotWindowIDs.map { $0 == windowID ? nil : $0 }
            }
        } else {
            state.selectedWindowIDs.insert(windowID)
            if state.mode == .template {
                state.templateSlotWindowIDs = recentWindowTilerTemplateSlotWindowIDs(for: state)
            }
        }
        persistRecentWindowTilerPreferredSelectionCount(state.selectedCount)
        recentWindowTilerState = state
    }

    func moveRecentWindowTilerHighlight(by offset: Int) {
        guard var state = recentWindowTilerState else { return }
        let listed = state.listedCandidates
        guard let index = listed.firstIndex(where: { $0.windowID == state.currentHighlightedWindowID }) else { return }
        state.highlightedWindowID = listed[min(max(index + offset, 0), listed.count - 1)].windowID
        recentWindowTilerState = state
    }

    func toggleRecentWindowTilerHighlightedSelection() {
        guard let windowID = recentWindowTilerState?.currentHighlightedWindowID else { return }
        toggleRecentWindowTilerSelection(windowID: windowID)
    }

    private func removeRecentWindowTilerCandidate(windowID: Int) {
        guard var state = recentWindowTilerState else { return }
        state.candidates.removeAll { $0.windowID == windowID }
        state.selectedWindowIDs.remove(windowID)
        state.templateSlotWindowIDs = state.templateSlotWindowIDs.map { $0 == windowID ? nil : $0 }
        recentWindowTilerState = state.candidates.isEmpty ? nil : state
    }

    private func refreshRecentWindowTilerSnapshot(
        preserving existingState: RecentWindowTilerPresentationState,
        targetSpaceIndex: Int? = nil,
        targetDisplayID: Int? = nil,
        resetSelection: Bool = false,
        keepsOrder: Bool = false
    ) async {
        await refreshLiveState()
        guard let targetState = await currentDesktopWindowsForRecentWindowTiler(
            targetSpaceIndex: targetSpaceIndex ?? existingState.targetSpaceIndex,
            targetDisplayID: targetDisplayID ?? existingState.targetDisplayID
        ) else {
            return
        }

        let freshCandidates = recentWindowTilerCandidates(
            from: targetState.windows,
            primaryWindowIDs: targetState.primaryWindowIDs,
            tilingEnabledBySpaceIndex: targetState.tilingEnabledBySpaceIndex
        )
        guard !freshCandidates.isEmpty else {
            recentWindowTilerState = nil
            lastErrorMessage = "No controllable windows on this desktop."
            lastActionMessage = nil
            return
        }

        let displayFrame = recentWindowTilerDisplayFrame(display: targetState.display)
        let templateOptions = recentWindowTilerTemplateOptions(display: targetState.display)
        let mode: RecentWindowTilerMode = existingState.mode == .template && templateOptions.isEmpty ? .floatingGrid : existingState.mode
        let selectedTemplateID: UUID? = {
            guard !templateOptions.isEmpty else { return nil }
            if let existingID = existingState.selectedTemplateID,
               templateOptions.contains(where: { $0.id == existingID }) {
                return existingID
            }
            return recentWindowTilerDefaultTemplateID(templateOptions: templateOptions)
        }()

        var candidates = freshCandidates
        if keepsOrder {
            // Someone may have dragged them into place.
            let places = Dictionary(existingState.candidates.enumerated().map { ($0.element.windowID, $0.offset) }) { one, _ in one }
            candidates = candidates.enumerated().sorted { one, other in
                (places[one.element.windowID] ?? .max, one.offset) < (places[other.element.windowID] ?? .max, other.offset)
            }.map(\.element)
        }

        var selectedWindowIDs = resetSelection ? [] : existingState.selectedWindowIDs.intersection(Set(candidates.map(\.windowID)))

        var templateSlotWindowIDs: [Int?] = []
        if mode == .template,
           let selectedTemplateID,
           let template = templateOptions.first(where: { $0.id == selectedTemplateID }) {
            let slotCount = WindowLayoutTemplate.sortedSlots(template.slots).count
            templateSlotWindowIDs = Array(existingState.templateSlotWindowIDs.prefix(slotCount)).map { windowID in
                windowID.flatMap { selectedWindowIDs.contains($0) ? $0 : nil }
            }
            if templateSlotWindowIDs.count < slotCount {
                templateSlotWindowIDs += Array(repeating: nil, count: slotCount - templateSlotWindowIDs.count)
            }
        }

        if selectedWindowIDs.isEmpty {
            let prepared = preparedRecentWindowTilerCandidates(
                candidates,
                mode: mode,
                selectedTemplateID: selectedTemplateID,
                templateOptions: templateOptions,
                displayFrame: displayFrame
            )
            selectedWindowIDs = prepared.selectedWindowIDs
            templateSlotWindowIDs = prepared.templateSlotWindowIDs
        }

        recentWindowTilerState = RecentWindowTilerPresentationState(
            candidates: candidates,
            selectedWindowIDs: selectedWindowIDs,
            mode: mode,
            backdropEnabled: existingState.backdropEnabled,
            backdropColor: existingState.backdropColor,
            targetSpaceIndex: targetState.spaceIndex,
            targetDisplayID: targetState.display?.id,
            targetOptions: targetState.targetOptions,
            displayAspectRatio: recentWindowGridAspectRatio(display: targetState.display),
            displayFrame: displayFrame,
            tilingArea: tilingAreaSize(spaceIndex: targetState.spaceIndex),
            templateOptions: templateOptions,
            selectedTemplateID: selectedTemplateID,
            templateSlotWindowIDs: templateSlotWindowIDs,
            highlightedWindowID: existingState.highlightedWindowID
        )
        lastErrorMessage = nil
    }

    func setRecentWindowTilerMode(_ mode: RecentWindowTilerMode) {
        guard var state = recentWindowTilerState, state.mode != mode else { return }
        guard mode != .template || state.canUseTemplateMode else { return }

        if mode == .template, let selectedTemplateID = state.selectedTemplateID {
            state.mode = mode
            let prepared = preparedRecentWindowTilerCandidates(
                state.candidates,
                mode: mode,
                selectedTemplateID: selectedTemplateID,
                templateOptions: state.templateOptions,
                displayFrame: state.displayFrame
            )
            state.candidates = prepared.candidates
            state.selectedWindowIDs = prepared.selectedWindowIDs
            state.templateSlotWindowIDs = prepared.templateSlotWindowIDs
        } else {
            state.switchMode(to: mode)
        }
        persistRecentWindowTilerLastMode(mode)
        persistRecentWindowTilerPreferredSelectionCount(state.selectedCount)
        recentWindowTilerState = state
    }

    func setRecentWindowTilerBackdropEnabled(_ enabled: Bool) {
        guard var state = recentWindowTilerState, state.backdropEnabled != enabled else { return }
        state.backdropEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppModel.recentWindowTilerBackdropEnabledDefaultsKey)
        recentWindowTilerState = state
    }

    func setRecentWindowTilerBackdropColor(_ color: OverlayAccentColor) {
        guard var state = recentWindowTilerState, state.backdropColor != color else { return }
        state.backdropColor = color
        UserDefaults.standard.set(
            color.userDefaultsArray,
            forKey: AppModel.recentWindowTilerBackdropColorDefaultsKey
        )
        recentWindowTilerState = state
    }

    func setRecentWindowTilerTemplate(_ templateID: UUID) {
        guard var state = recentWindowTilerState,
              state.templateOptions.contains(where: { $0.id == templateID }),
              state.selectedTemplateID != templateID else {
            return
        }

        state.selectedTemplateID = templateID
        if state.mode == .template {
            let prepared = preparedRecentWindowTilerCandidates(
                state.candidates,
                mode: .template,
                selectedTemplateID: templateID,
                templateOptions: state.templateOptions,
                displayFrame: state.displayFrame
            )
            state.candidates = prepared.candidates
            state.selectedWindowIDs = prepared.selectedWindowIDs
            state.templateSlotWindowIDs = prepared.templateSlotWindowIDs
        }
        persistRecentWindowTilerLastTemplateID(templateID)
        recentWindowTilerState = state
    }

    func reorderRecentWindowTilerCandidate(draggedWindowID: Int, targetWindowID: Int) {
        guard var state = recentWindowTilerState,
              draggedWindowID != targetWindowID,
              let sourceIndex = state.candidates.firstIndex(where: { $0.windowID == draggedWindowID }),
              let targetIndex = state.candidates.firstIndex(where: { $0.windowID == targetWindowID }) else {
            return
        }

        let candidate = state.candidates.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex ? targetIndex : targetIndex
        state.candidates.insert(candidate, at: insertionIndex)
        if state.mode == .template,
           let sourceSlotIndex = state.templateSlotWindowIDs.firstIndex(where: { $0 == draggedWindowID }),
           let targetSlotIndex = state.templateSlotWindowIDs.firstIndex(where: { $0 == targetWindowID }) {
            state.templateSlotWindowIDs.swapAt(sourceSlotIndex, targetSlotIndex)
        }
        recentWindowTilerState = state
    }

    func applyRecentWindowTilerSelection() {
        guard let state = recentWindowTilerState else { return }
        applyRecentWindowTilerSelection(
            orderedWindowIDs: state.orderedSelectedWindowIDs,
            mode: state.mode,
            backdropEnabled: state.backdropEnabled,
            backdropColor: state.backdropColor,
            templateID: state.selectedTemplateID,
            templateSlotWindowIDs: state.mode == .template ? state.templateSlotWindowIDs : [],
            targetSpaceIndex: state.targetSpaceIndex,
            targetDisplayID: state.targetDisplayID
        )
    }

    func applyRecentWindowTilerSelection(
        orderedWindowIDs: [Int],
        mode: RecentWindowTilerMode,
        backdropEnabled: Bool = false,
        backdropColor: OverlayAccentColor = .workSetBackdropDefault,
        templateID: UUID? = nil,
        templateSlotWindowIDs: [Int?] = [],
        targetSpaceIndex: Int? = nil,
        targetDisplayID: Int? = nil
    ) {
        guard !orderedWindowIDs.isEmpty else {
            lastErrorMessage = "Select at least one window."
            lastActionMessage = nil
            return
        }
        if mode == .template, templateID == nil {
            lastErrorMessage = "Choose a template first."
            lastActionMessage = nil
            return
        }

        persistRecentWindowTilerPreferredSelectionCount(orderedWindowIDs.count)
        persistRecentWindowTilerLastMode(mode)
        if let templateID {
            persistRecentWindowTilerLastTemplateID(templateID)
        }
        recentWindowTilerState = nil
        lastActionMessage = nil
        // With the picker gone, only a note on screen can say what went wrong.
        Self.$notesFailures.withValue(true) {
            arrange("Pick Windows to Tile", everyTime: true) {
                await self.undoably("Pick Windows to Tile", desktop: targetSpaceIndex ?? self.activeDesktopIndex) {
                    await self.applyRecentWindowTilerSelectionInternal(
                        orderedWindowIDs: orderedWindowIDs,
                        mode: mode,
                        backdropEnabled: backdropEnabled,
                        backdropColor: backdropColor,
                        templateID: templateID,
                        templateSlotWindowIDs: templateSlotWindowIDs,
                        targetSpaceIndex: targetSpaceIndex,
                        targetDisplayID: targetDisplayID
                    )
                }
            }
        }
    }

    private func recentWindowTilerCandidates(
        from windows: [WindowState],
        primaryWindowIDs: Set<Int>,
        tilingEnabledBySpaceIndex: [Int: Bool]
    ) -> [RecentWindowTilerCandidate] {
        windows
            .enumerated()
            .compactMap {
                recentWindowTilerCandidate(
                    from: $0.element,
                    frontToBackOrder: $0.offset,
                    isOnTargetDisplay: primaryWindowIDs.contains($0.element.id),
                    tilingEnabled: tilingEnabledBySpaceIndex[$0.element.space]
                )
            }
    }

    private func recentWindowTilerDisplayFrame(display: DisplayState?) -> CGRect? {
        guard let display else { return nil }
        return placementFrame(for: display)
    }

    private func recentWindowTilerTemplateOptions(display: DisplayState?) -> [RecentWindowTilerTemplateOption] {
        guard let display else { return [] }
        let usableFrame = recentWindowGridUsableFrame(for: display)
        return windowLayoutTemplates
            .filter {
                !$0.slots.isEmpty &&
                $0.displayShapeKey.matches(width: display.frameW, height: display.frameH)
            }
            .map {
                RecentWindowTilerTemplateOption(
                    id: $0.id,
                    name: $0.name,
                    slots: $0.slots,
                    displayShapeKey: $0.displayShapeKey,
                    usableFrame: usableFrame
                )
            }
    }

    private func recentWindowTilerDefaultMode(
        templateOptions: [RecentWindowTilerTemplateOption]
    ) -> RecentWindowTilerMode {
        let stored = UserDefaults.standard.string(forKey: AppModel.recentWindowTilerLastModeDefaultsKey)
            .flatMap(RecentWindowTilerMode.init(rawValue:))
        return stored == .template && templateOptions.isEmpty ? .floatingGrid : stored ?? .floatingGrid
    }

    private func recentWindowTilerDefaultTemplateID(
        templateOptions: [RecentWindowTilerTemplateOption]
    ) -> UUID? {
        guard !templateOptions.isEmpty else { return nil }
        if let raw = UserDefaults.standard.string(forKey: AppModel.recentWindowTilerLastTemplateIDDefaultsKey),
           let id = UUID(uuidString: raw),
           templateOptions.contains(where: { $0.id == id }) {
            return id
        }
        return templateOptions.first?.id
    }

    private func persistRecentWindowTilerLastMode(_ mode: RecentWindowTilerMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: AppModel.recentWindowTilerLastModeDefaultsKey)
    }

    private func persistRecentWindowTilerLastTemplateID(_ templateID: UUID) {
        UserDefaults.standard.set(templateID.uuidString, forKey: AppModel.recentWindowTilerLastTemplateIDDefaultsKey)
    }

    private func recentWindowTilerBackdropColor() -> OverlayAccentColor {
        OverlayAccentColor.from(
            userDefaultsArray: UserDefaults.standard.array(
                forKey: AppModel.recentWindowTilerBackdropColorDefaultsKey
            ) as? [Double]
        ) ?? .workSetBackdropDefault
    }

    private func recentWindowTilerPreferredSelectionCount() -> Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: AppModel.recentWindowTilerPreferredSelectionCountDefaultsKey) != nil else {
            return 4
        }
        return max(1, min(defaults.integer(forKey: AppModel.recentWindowTilerPreferredSelectionCountDefaultsKey), 32))
    }

    private func persistRecentWindowTilerPreferredSelectionCount(_ count: Int) {
        guard count > 0 else { return }
        UserDefaults.standard.set(
            max(1, min(count, 32)),
            forKey: AppModel.recentWindowTilerPreferredSelectionCountDefaultsKey
        )
    }

    private func preparedRecentWindowTilerCandidates(
        _ candidates: [RecentWindowTilerCandidate],
        mode: RecentWindowTilerMode,
        selectedTemplateID: UUID?,
        templateOptions: [RecentWindowTilerTemplateOption],
        displayFrame: CGRect?
    ) -> (candidates: [RecentWindowTilerCandidate], selectedWindowIDs: Set<Int>, templateSlotWindowIDs: [Int?]) {
        if mode == .template,
           let selectedTemplateID,
           let template = templateOptions.first(where: { $0.id == selectedTemplateID }) {
            let stableCandidates = candidates.sorted {
                if $0.frontToBackOrder != $1.frontToBackOrder {
                    return $0.frontToBackOrder < $1.frontToBackOrder
                }
                return $0.windowID < $1.windowID
            }
            let templateSlotWindowIDs = RecentWindowTemplatePlanner.slotWindowIDs(
                for: template,
                candidates: stableCandidates,
                displayFrame: displayFrame
            )
            let reordered = RecentWindowTemplatePlanner.reorderedCandidates(
                for: template,
                candidates: stableCandidates,
                displayFrame: displayFrame
            )
            let selectedIDs = Set(templateSlotWindowIDs.compactMap { $0 })
            return (reordered, selectedIDs, templateSlotWindowIDs)
        }

        let preferredSelectionCount = recentWindowTilerPreferredSelectionCount()
        let suited = RecentWindowTilerPresentationState.suited(candidates, for: mode)
        return (candidates, Set(suited.prefix(preferredSelectionCount).map(\.windowID)), [])
    }

    private func recentWindowTilerTemplateSlotWindowIDs(for state: RecentWindowTilerPresentationState) -> [Int?] {
        guard state.mode == .template,
              let selectedTemplateID = state.selectedTemplateID,
              let template = state.templateOptions.first(where: { $0.id == selectedTemplateID }) else {
            return []
        }
        return RecentWindowTemplatePlanner.slotWindowIDs(
            for: template,
            candidates: state.candidates.filter { state.selectedWindowIDs.contains($0.windowID) },
            displayFrame: state.displayFrame
        )
    }

    private func recentWindowTilerCandidate(
        from window: WindowState,
        frontToBackOrder: Int,
        isOnTargetDisplay: Bool,
        tilingEnabled: Bool?
    ) -> RecentWindowTilerCandidate? {
        guard RecentWindowTilerInventoryPolicy.supportsRole(role: window.role, subrole: window.subrole) else {
            return nil
        }
        guard window.isRuntimeManageable, !isFinderPanel(window) else { return nil }
        let effectiveFloating = tilingEnabled == false || window.floating

        return RecentWindowTilerCandidate(
            windowID: window.id,
            pid: window.pid,
            app: window.app,
            title: window.title,
            focused: window.focused,
            floating: effectiveFloating,
            minimized: window.isMinimized,
            isOnTargetDisplay: isOnTargetDisplay,
            canTile: NSRunningApplication(processIdentifier: pid_t(window.pid))?.activationPolicy == .regular,
            avoidsTiles: isNeverAutoTileEnabled(for: window.app),
            frame: CGRect(x: window.frameX, y: window.frameY, width: window.frameW, height: window.frameH),
            frontToBackOrder: frontToBackOrder
        )
    }

    private func applyRecentWindowTilerSelectionInternal(
        orderedWindowIDs: [Int],
        mode: RecentWindowTilerMode,
        backdropEnabled: Bool,
        backdropColor: OverlayAccentColor,
        templateID: UUID?,
        templateSlotWindowIDs: [Int?],
        targetSpaceIndex: Int?,
        targetDisplayID: Int?
    ) async {
        await endSoloWindow()
        if let windowControlDisabledReason {
            lastErrorMessage = windowControlDisabledReason
            lastActionMessage = nil
            return
        }
        if mode == .tiled, !RunningYabai.isRunning {
            // yabai knows which windows it tiles, so look once it runs.
            guard await startYabai() else { return }
            await refreshLiveState()
        }

        guard let state = await currentDesktopWindowsForRecentWindowTiler(
            targetSpaceIndex: targetSpaceIndex,
            targetDisplayID: targetDisplayID
        ) else { return }
        let candidates = recentWindowTilerCandidates(
            from: state.windows,
            primaryWindowIDs: state.primaryWindowIDs,
            tilingEnabledBySpaceIndex: state.tilingEnabledBySpaceIndex
        )
        let allowedWindowIDs = Set(candidates.filter { mode != .tiled || $0.canTile }.map(\.windowID))
        let explicitTemplateSlotWindowIDs = mode == .template && !templateSlotWindowIDs.isEmpty
            ? templateSlotWindowIDs
            : []
        let requestedWindowIDs = explicitTemplateSlotWindowIDs.isEmpty
            ? orderedWindowIDs
            : explicitTemplateSlotWindowIDs.compactMap { $0 }
        let selectedWindowIDs = requestedWindowIDs.filter { allowedWindowIDs.contains($0) }
        let windowsByID = Dictionary(uniqueKeysWithValues: state.windows.map { ($0.id, $0) })
        var selectedWindows = selectedWindowIDs.compactMap { windowsByID[$0] }

        guard !selectedWindows.isEmpty || !explicitTemplateSlotWindowIDs.isEmpty else {
            self.lastErrorMessage = "Selected windows are no longer available on this desktop."
            self.lastActionMessage = nil
            return
        }

        var movedIntoPrimaryScope = 0
        var failedMoveIntoPrimaryScope = 0
        var restoredMinimizedCount = 0
        var failedMinimizedRestoreCount = 0
        if let display = state.display {
            let primaryScope = WorkSetScopeKey(displayID: display.id, spaceIndex: state.spaceIndex)
            let outOfScopeSelectedWindows = selectedWindows.filter {
                !workSetWindowMatchesScope($0, scopeKey: primaryScope, targetDisplay: display)
            }

            if !outOfScopeSelectedWindows.isEmpty {
                let moveResult = await moveRecentWindowTilerWindowsIntoPrimaryScope(
                    outOfScopeSelectedWindows,
                    scopeKey: primaryScope,
                    display: display
                )
                movedIntoPrimaryScope = moveResult.moved
                failedMoveIntoPrimaryScope = moveResult.failed

                await refreshLiveState()
                let refreshedByID = Dictionary(
                    uniqueKeysWithValues: (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.map { ($0.id, $0) } ?? []
                )
                selectedWindows = selectedWindowIDs.compactMap { refreshedByID[$0] ?? windowsByID[$0] }
            }
            if mode == .tiled {
                // One that didn't come over can't have a tile here.
                selectedWindows = selectedWindows.filter {
                    workSetWindowMatchesScope($0, scopeKey: primaryScope, targetDisplay: display)
                }
            }
        }

        let minimizedSelectedWindows = selectedWindows.filter(\.isMinimized)
        if !minimizedSelectedWindows.isEmpty {
            let restoreResult = await restoreMinimizedRecentWindowTilerWindows(minimizedSelectedWindows)
            restoredMinimizedCount = restoreResult.restored
            failedMinimizedRestoreCount = restoreResult.failed

            await refreshLiveState()
            let refreshedByID = Dictionary(
                uniqueKeysWithValues: (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.map { ($0.id, $0) } ?? []
            )
            selectedWindows = selectedWindows.map { refreshedByID[$0.id] ?? $0 }.filter { !$0.isMinimized }
        }

        guard !selectedWindows.isEmpty || !explicitTemplateSlotWindowIDs.isEmpty else {
            self.lastErrorMessage = "Selected windows could not be moved to this display."
            self.lastActionMessage = nil
            return
        }

        if !backdropEnabled, let display = state.display {
            hideRecentWindowTilerBackdrop(
                for: WorkSetScopeKey(displayID: display.id, spaceIndex: state.spaceIndex)
            )
        }

        let result: (updated: Int, failed: Int, primaryFocused: Bool)
        var ignoredSelectedCount = 0
        var emptyConstrainedSlotCount = 0
        var missingAssignedCount = 0
        var appliedWindowCount = selectedWindows.count
        var appliedTemplateName: String?
        switch mode {
        case .tiled:
            showRecentWindowTilerBackdropIfEnabled(
                backdropEnabled,
                color: backdropColor,
                display: state.display,
                spaceIndex: state.spaceIndex,
                selectedWindows: selectedWindows
            )
            result = await applyRecentTiledLayout(
                spaceIndex: state.spaceIndex,
                selectedWindows: selectedWindows,
                requiresBackdropClearance: backdropEnabled
            )
        case .floatingGrid:
            showRecentWindowTilerBackdropIfEnabled(
                backdropEnabled,
                color: backdropColor,
                display: state.display,
                spaceIndex: state.spaceIndex,
                selectedWindows: selectedWindows
            )
            result = await applyRecentFloatingGridLayout(
                display: state.display,
                selectedWindows: selectedWindows,
                requiresBackdropClearance: backdropEnabled
            )
        case .template:
            guard let templateID,
                  let template = windowLayoutTemplate(withID: templateID) else {
                self.lastErrorMessage = "Template no longer exists."
                self.lastActionMessage = nil
                return
            }
            guard let display = state.display else {
                self.lastErrorMessage = "Current desktop display is unavailable."
                self.lastActionMessage = nil
                return
            }
            guard template.displayShapeKey.matches(width: display.frameW, height: display.frameH) else {
                self.lastErrorMessage = "Template does not match this display shape."
                self.lastActionMessage = nil
                return
            }

            showRecentWindowTilerBackdropIfEnabled(
                backdropEnabled,
                color: backdropColor,
                display: display,
                spaceIndex: state.spaceIndex,
                selectedWindows: selectedWindows
            )
            let slots = WindowLayoutTemplate.sortedSlots(template.slots)
            appliedTemplateName = template.name
            let templateResult = await applyRecentTemplateLayout(
                template: template,
                slots: slots,
                display: display,
                selectedWindows: selectedWindows,
                templateSlotWindowIDs: explicitTemplateSlotWindowIDs,
                requestedSelectedCount: orderedWindowIDs.count,
                requiresBackdropClearance: backdropEnabled
            )
            ignoredSelectedCount = templateResult.ignoredSelectedCount
            emptyConstrainedSlotCount = templateResult.emptyConstrainedSlotCount
            missingAssignedCount = templateResult.missingAssignedCount
            appliedWindowCount = templateResult.assignedCount
            result = (
                updated: templateResult.updated,
                failed: templateResult.failed,
                primaryFocused: templateResult.primaryFocused
            )
        }

        await refreshLiveState()
        await refreshDoctor()

        var issues: [String] = []
        if movedIntoPrimaryScope > 0 {
            issues.append("Pulled \(movedIntoPrimaryScope) selected window(s) in from another display.")
        }
        if failedMoveIntoPrimaryScope > 0 {
            issues.append("Could not pull \(failedMoveIntoPrimaryScope) selected window(s) in from another display.")
        }
        if restoredMinimizedCount > 0 {
            issues.append("Restored \(restoredMinimizedCount) minimized window(s).")
        }
        if failedMinimizedRestoreCount > 0 {
            issues.append("Could not restore \(failedMinimizedRestoreCount) minimized window(s).")
        }
        if result.failed > 0 {
            issues.append("\(result.failed) window operation(s) failed.")
        }
        if ignoredSelectedCount > 0 {
            issues.append("Ignored \(ignoredSelectedCount) extra selected window(s).")
        }
        if emptyConstrainedSlotCount > 0 {
            issues.append("Left \(emptyConstrainedSlotCount) constrained slot(s) empty.")
        }
        if missingAssignedCount > 0 {
            issues.append("\(missingAssignedCount) assigned window(s) disappeared before apply.")
        }
        if !result.primaryFocused {
            issues.append("Could not focus the first selected window.")
        }

        switch mode {
        case .tiled:
            self.lastActionMessage = result.updated > 0 ? "Tiled \(result.updated) selected window(s)." : nil
        case .floatingGrid:
            self.lastActionMessage = "Arranged \(selectedWindows.count) selected window(s) into a floating grid."
        case .template:
            self.lastActionMessage = "Applied \(appliedTemplateName ?? "template") to \(appliedWindowCount) selected window(s)."
        }
        self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")
    }

    private func showRecentWindowTilerBackdropIfEnabled(
        _ enabled: Bool,
        color: OverlayAccentColor,
        display: DisplayState?,
        spaceIndex: Int,
        selectedWindows: [WindowState]
    ) {
        guard enabled, let display else { return }
        showRecentWindowTilerBackdrop(
            scopeKey: WorkSetScopeKey(displayID: display.id, spaceIndex: spaceIndex),
            display: display,
            color: color,
            excluding: Set(selectedWindows.map(\.id))
        )
    }

    /// Tiles these windows in this order. The others on the desktop float where they are.
    private func applyRecentTiledLayout(
        spaceIndex: Int,
        selectedWindows: [WindowState],
        requiresBackdropClearance: Bool
    ) async -> (updated: Int, failed: Int, primaryFocused: Bool) {
        let tiles = Set(selectedWindows.map(\.id))
        let rebuild = await rebuildBalancedTileLayout(spaceIndex: spaceIndex, windows: selectedWindows, keepsOrder: true) {
            !tiles.contains($0.id)
        }
        // Those others may be in front.
        let stack = await stackWorkSetWindows(
            selectedWindows.reversed(),
            primaryWindowID: selectedWindows.first?.id,
            requiresBackdropClearance: requiresBackdropClearance
        )
        return (rebuild.updated, rebuild.failed + stack.failed, stack.primaryFocused)
    }

    private func applyRecentFloatingGridLayout(
        display: DisplayState?,
        selectedWindows: [WindowState],
        requiresBackdropClearance: Bool
    ) async -> (updated: Int, failed: Int, primaryFocused: Bool) {
        let floatSelected = await setFloatingStateForWindows(
            selectedWindows.filter { $0.isRuntimeManageable && !$0.floating },
            shouldFloat: true
        )
        if floatSelected.updated > 0 {
            try? await Task.sleep(for: .milliseconds(60))
            await refreshLiveState()
        }

        let refreshedByID = Dictionary(
            uniqueKeysWithValues: (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.map { ($0.id, $0) } ?? []
        )
        let refreshedSelected = selectedWindows.map { refreshedByID[$0.id] ?? $0 }
        let grid = await applyGridFrames(to: refreshedSelected, display: display)
        let windowsToStack = requiresBackdropClearance
            ? refreshedSelected
            : refreshedSelected.filter(\.isRuntimeManageable)
        let stack = await stackWorkSetWindows(
            windowsToStack.reversed(),
            primaryWindowID: refreshedSelected.first?.id,
            requiresBackdropClearance: requiresBackdropClearance
        )
        let primaryFocused: Bool
        if let primaryWindow = refreshedSelected.first, !primaryWindow.isRuntimeManageable {
            primaryFocused = await focusWindowWithRestore(windowID: primaryWindow.id, knownWindow: primaryWindow)
        } else {
            primaryFocused = stack.primaryFocused
        }

        return (
            updated: floatSelected.updated + grid.updated + stack.updated,
            failed: floatSelected.failed + grid.failed + stack.failed,
            primaryFocused: primaryFocused
        )
    }

    private func applyRecentTemplateLayout(
        template: WindowLayoutTemplate,
        slots: [WindowLayoutSlot],
        display: DisplayState,
        selectedWindows: [WindowState],
        templateSlotWindowIDs: [Int?],
        requestedSelectedCount: Int,
        requiresBackdropClearance: Bool
    ) async -> RecentWindowTilerTemplateApplyResult {
        guard !selectedWindows.isEmpty || !templateSlotWindowIDs.isEmpty else {
            return RecentWindowTilerTemplateApplyResult(
                assignedCount: 0,
                ignoredSelectedCount: 0,
                emptyConstrainedSlotCount: 0,
                missingAssignedCount: 0,
                updated: 0,
                failed: 0,
                primaryFocused: true
            )
        }

        let assignment = assignExplicitRecentTemplateWindows(
            slots: slots,
            templateSlotWindowIDs: templateSlotWindowIDs,
            selectedWindows: selectedWindows
        )
        let assignedWindows = assignment.assignments.map(\.window)
        guard !assignedWindows.isEmpty else {
            return RecentWindowTilerTemplateApplyResult(
                assignedCount: 0,
                ignoredSelectedCount: max(0, requestedSelectedCount - assignment.missingAssignedCount),
                emptyConstrainedSlotCount: assignment.emptyConstrainedSlotCount,
                missingAssignedCount: assignment.missingAssignedCount,
                updated: 0,
                failed: 0,
                primaryFocused: true
            )
        }

        let floatSelected = await setFloatingStateForWindows(
            assignedWindows.filter { $0.isRuntimeManageable && !$0.floating },
            shouldFloat: true
        )
        if floatSelected.updated > 0 {
            try? await Task.sleep(for: .milliseconds(60))
            await refreshLiveState()
        }

        let refreshedByID = Dictionary(
            uniqueKeysWithValues: (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.map { ($0.id, $0) } ?? []
        )
        let assignments = assignment.assignments.map {
            (slot: $0.slot, window: refreshedByID[$0.window.id] ?? $0.window)
        }
        let frames = await applyTemplateFrames(
            assignments: assignments,
            template: template,
            display: display
        )
        let stackOrder = assignments
            .sorted { lhs, rhs in
                if lhs.slot.zIndex != rhs.slot.zIndex {
                    return lhs.slot.zIndex < rhs.slot.zIndex
                }
                let geometric = WindowLayoutTemplate.sortedSlots([lhs.slot, rhs.slot])
                return geometric.first?.id == lhs.slot.id
            }
            .map(\.window)
        let stack = await stackWorkSetWindows(
            stackOrder,
            primaryWindowID: nil,
            requiresBackdropClearance: requiresBackdropClearance
        )

        return RecentWindowTilerTemplateApplyResult(
            assignedCount: assignedWindows.count,
            ignoredSelectedCount: max(0, requestedSelectedCount - assignedWindows.count - assignment.missingAssignedCount),
            emptyConstrainedSlotCount: assignment.emptyConstrainedSlotCount,
            missingAssignedCount: assignment.missingAssignedCount,
            updated: floatSelected.updated + frames.updated + stack.updated,
            failed: floatSelected.failed + frames.failed + stack.failed,
            primaryFocused: true
        )
    }

    private func assignExplicitRecentTemplateWindows(
        slots: [WindowLayoutSlot],
        templateSlotWindowIDs: [Int?],
        selectedWindows: [WindowState]
    ) -> (
        assignments: [(slot: WindowLayoutSlot, window: WindowState)],
        emptyConstrainedSlotCount: Int,
        missingAssignedCount: Int
    ) {
        let selectedWindowsByID = Dictionary(uniqueKeysWithValues: selectedWindows.map { ($0.id, $0) })
        let normalizedSlotWindowIDs = slots.indices.map { index -> Int? in
            guard templateSlotWindowIDs.indices.contains(index) else { return nil }
            return templateSlotWindowIDs[index]
        }
        var assignments: [(slot: WindowLayoutSlot, window: WindowState)] = []
        var emptyConstrainedSlotCount = 0
        var missingAssignedCount = 0

        for (index, slot) in slots.enumerated() {
            guard let windowID = normalizedSlotWindowIDs[index] else {
                if !slot.allowedApps.isEmpty {
                    emptyConstrainedSlotCount += 1
                }
                continue
            }

            guard let window = selectedWindowsByID[windowID] else {
                missingAssignedCount += 1
                if !slot.allowedApps.isEmpty {
                    emptyConstrainedSlotCount += 1
                }
                continue
            }

            guard recentTemplateSlot(slot, allows: window) else {
                emptyConstrainedSlotCount += 1
                continue
            }

            assignments.append((slot: slot, window: window))
        }

        return (
            assignments: assignments,
            emptyConstrainedSlotCount: emptyConstrainedSlotCount,
            missingAssignedCount: missingAssignedCount
        )
    }

    private func recentTemplateSlot(_ slot: WindowLayoutSlot, allows window: WindowState) -> Bool {
        guard !slot.allowedApps.isEmpty else { return true }
        let allowedKeys = Set(slot.allowedApps.map(normalizedAppRuleKey).filter { !$0.isEmpty })
        return allowedKeys.contains(normalizedAppRuleKey(window.app))
    }

    private func currentDesktopWindowsForRecentWindowTiler(
        targetSpaceIndex: Int? = nil,
        targetDisplayID: Int? = nil
    ) async -> RecentWindowTilerDesktopState? {
        var snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        if snapshot?.source != .live {
            await refreshLiveState()
            snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        }

        guard let snapshot,
              snapshot.source == .live,
              let target = recentWindowTilerTargetSpace(
                in: snapshot,
                targetSpaceIndex: targetSpaceIndex,
                targetDisplayID: targetDisplayID
              ) else {
            self.lastErrorMessage = "Current desktop data is unavailable right now."
            self.lastActionMessage = nil
            return nil
        }

        let spaceIndex = target.space.index
        let spaceDisplay = target.display
        let primaryDisplayID = spaceDisplay?.id
        let visibleOtherSpaceIndexes = Set(snapshot.spaces
            .filter { space in
                guard space.visible, space.index != spaceIndex else { return false }
                if let primaryDisplayID {
                    return space.displayId != primaryDisplayID
                }
                return true
            }
            .map(\.index)
        )

        let primaryWindows = snapshot.windows
            .filter { window in
                guard window.space == spaceIndex else { return false }
                if let primaryDisplayID, window.display != primaryDisplayID {
                    return false
                }
                return recentWindowTilerCanUseWindow(window, in: snapshot)
            }
            .sorted(by: workSetWindowSort)
        let primaryWindowIDs = Set(primaryWindows.map(\.id))

        let secondaryWindows = snapshot.windows
            .filter { window in
                guard visibleOtherSpaceIndexes.contains(window.space),
                      !primaryWindowIDs.contains(window.id) else {
                    return false
                }
                if let primaryDisplayID, window.display == primaryDisplayID {
                    return false
                }
                return recentWindowTilerCanUseWindow(window, in: snapshot)
            }
            .sorted(by: workSetWindowSort)
        let tilingEnabledBySpaceIndex = Dictionary(uniqueKeysWithValues: snapshot.spaces.compactMap { space -> (Int, Bool)? in
            guard let enabled = tilingEnabled(forSpaceLayout: space.layout) else { return nil }
            return (space.index, enabled)
        })

        return RecentWindowTilerDesktopState(
            spaceIndex: spaceIndex,
            display: spaceDisplay,
            windows: primaryWindows + secondaryWindows,
            primaryWindowIDs: primaryWindowIDs,
            tilingEnabledBySpaceIndex: tilingEnabledBySpaceIndex,
            targetOptions: recentWindowTilerTargetOptions(in: snapshot)
        )
    }

    private func recentWindowTilerTargetOptions(in snapshot: LiveStateSnapshot) -> [RecentWindowTilerTargetOption] {
        let displaysByID = Dictionary(uniqueKeysWithValues: snapshot.displays.map { ($0.id, $0) })
        let visibleSpaces = snapshot.spaces
            .filter(\.visible)
            .compactMap { space -> RecentWindowTilerTargetOption? in
                guard let display = displaysByID[space.displayId] else { return nil }
                return RecentWindowTilerTargetOption(
                    displayID: display.id,
                    displayName: display.name,
                    spaceIndex: space.index
                )
            }

        let uniqueByDisplay = Dictionary(visibleSpaces.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        return uniqueByDisplay.values.sorted { lhs, rhs in
            guard let lhsDisplay = displaysByID[lhs.displayID],
                  let rhsDisplay = displaysByID[rhs.displayID] else {
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            if abs(lhsDisplay.frameY - rhsDisplay.frameY) > 8 {
                return lhsDisplay.frameY < rhsDisplay.frameY
            }
            if abs(lhsDisplay.frameX - rhsDisplay.frameX) > 8 {
                return lhsDisplay.frameX < rhsDisplay.frameX
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func recentWindowTilerTargetSpace(
        in snapshot: LiveStateSnapshot,
        targetSpaceIndex: Int?,
        targetDisplayID: Int?
    ) -> (space: SpaceState, display: DisplayState?)? {
        if let targetSpaceIndex,
           let space = snapshot.spaces.first(where: { space in
               space.index == targetSpaceIndex &&
                   targetDisplayID.map { space.displayId == $0 } ?? true
           }) {
            return (space, snapshot.displays.first(where: { $0.id == space.displayId }))
        }

        if let pointer = CGEvent(source: nil)?.location,
           let display = snapshot.displays.first(where: { workAreaDisplayFrame(for: $0).contains(pointer) }),
           let space = snapshot.spaces.first(where: { $0.displayId == display.id && $0.visible }) {
            return (space, display)
        }

        guard let activeSpaceIndex = activeSpaceIndex(in: snapshot),
              let activeSpace = snapshot.spaces.first(where: { $0.index == activeSpaceIndex }) else {
            return nil
        }
        return (activeSpace, snapshot.displays.first(where: { $0.id == activeSpace.displayId }))
    }

    private func recentWindowTilerCanUseWindow(_ window: WindowState, in snapshot: LiveStateSnapshot) -> Bool {
        guard !window.isHidden,
              RecentWindowTilerInventoryPolicy.supportsRole(role: window.role, subrole: window.subrole) else {
            return false
        }
        guard !isBackdropSurfaceWindow(
            window,
            normalizedTitle: window.title.trimmingCharacters(in: .whitespacesAndNewlines),
            normalizedRole: window.role.trimmingCharacters(in: .whitespacesAndNewlines),
            normalizedSubrole: window.subrole.trimmingCharacters(in: .whitespacesAndNewlines),
            in: snapshot
        ) else {
            return false
        }

        return window.isMinimized ? window.hasAXReference : window.isVisible || window.isRuntimeManageable
    }

    private func restoreMinimizedRecentWindowTilerWindows(_ windows: [WindowState]) async -> (restored: Int, failed: Int) {
        var seenWindowIDs = Set<Int>()
        let minimizedWindows = windows.filter { window in
            window.isMinimized && seenWindowIDs.insert(window.id).inserted
        }
        guard !minimizedWindows.isEmpty else { return (0, 0) }

        var restored = 0
        var failed = 0
        for window in minimizedWindows {
            guard !Task.isCancelled else { break }
            if await restoreMinimizedWorkSetWindow(window) {
                restored += 1
            } else {
                failed += 1
            }
        }
        return (restored, failed)
    }

    private func moveRecentWindowTilerWindowsIntoPrimaryScope(
        _ windows: [WindowState],
        scopeKey: WorkSetScopeKey,
        display: DisplayState
    ) async -> (moved: Int, failed: Int) {
        var moved = 0
        var failed = 0

        for window in windows {
            guard !Task.isCancelled else { break }
            let movedIntoScope = await moveWindowIntoWorkSetScope(
                window: window,
                scopeKey: scopeKey,
                targetDisplay: display
            )
            if movedIntoScope {
                moved += 1
            } else {
                failed += 1
            }
        }

        return (moved, failed)
    }

    private func closeRecentWindowTilerWindow(windowID: Int, knownWindow: WindowState?) async -> Bool {
        guard let pid = knownWindow?.pid ?? WindowServer.ownerPID(ofWindow: windowID) else { return false }
        return logged(await WindowControl.close(windowID: windowID, pid: pid))
    }

    /// Get Info panels and copy progress look like Finder windows but have no place in a layout.
    private func isFinderPanel(_ window: WindowState) -> Bool {
        window.app == "Finder" && WindowControl.accessibilityIdentifier(windowID: window.id, pid: window.pid) != "FinderWindow"
    }
}
