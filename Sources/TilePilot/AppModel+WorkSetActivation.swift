import AppKit

private struct WorkSetLaunchMissingAppsResult {
    var launched: Int = 0
    var noWindow: Int = 0
    var failed: Int = 0
}

@MainActor
extension AppModel {
    func activateWorkSet(workSetID: UUID) {
        let previousTask = workSetActivationTask
        previousTask?.cancel()
        workSetActivationRequestID += 1
        let requestID = workSetActivationRequestID
        workSetActivationTask = Task { [weak self] in
            _ = await previousTask?.result
            guard let self else { return }
            guard self.workSetActivationRequestID == requestID else { return }
            let workSet = self.workSet(withID: workSetID)
            await self.undoably("Work Set “\(workSet?.name ?? "")”", desktop: workSet?.scopeKey.spaceIndex) {
                await self.activateWorkSetInternal(workSetID: workSetID, requestID: requestID)
            }
            if self.workSetActivationRequestID == requestID {
                self.workSetActivationTask = nil
            }
        }
    }

    func cycleWorkSetsCurrentDesktop() {
        guard let nextWorkSet = nextWorkSetForCurrentDesktopCycle() else {
            lastErrorMessage = cycleWorkSetsDisabledReason() ?? "No Work Sets are available on this desktop."
            lastActionMessage = nil
            return
        }
        activateWorkSet(workSetID: nextWorkSet.id)
    }

    private func activateWorkSetInternal(workSetID: UUID, requestID: Int) async {
        guard let workSet = workSet(withID: workSetID) else {
            self.lastErrorMessage = "Work Set no longer exists."
            self.lastActionMessage = nil
            return
        }
        guard isCurrentWorkSetActivation(requestID) else { return }

        await endSoloWindow()

        let targetScopeVisible = await prepareWorkSetActivationScope(workSet.scopeKey)
        guard isCurrentWorkSetActivation(requestID) else { return }
        guard targetScopeVisible else {
            self.lastErrorMessage = "Make Desktop \(workSet.scopeKey.spaceIndex) on \(workSet.sourceDisplayName) visible to activate this Work Set."
            self.lastActionMessage = nil
            return
        }

        if let disabledReason = workSetActivationDisabledReason(workSet) {
            self.lastErrorMessage = disabledReason
            self.lastActionMessage = nil
            return
        }

        guard visibleWorkSetContexts.contains(where: { $0.scopeKey == workSet.scopeKey }) else {
            self.lastErrorMessage = "Make Desktop \(workSet.scopeKey.spaceIndex) on \(workSet.sourceDisplayName) visible to activate this Work Set."
            self.lastActionMessage = nil
            return
        }

        var restoreMinimizedResult = await restoreMinimizedWorkSetMembers(
            resolveWorkSetMembers(
                workSet.members,
                in: workSetActivationCandidateWindows(in: latestLiveStateSnapshot ?? liveStateSnapshot)
            )
        )
        guard isCurrentWorkSetActivation(requestID) else { return }
        if restoreMinimizedResult.restored > 0 {
            await refreshLiveState()
            guard isCurrentWorkSetActivation(requestID) else { return }
        }

        let launchMissingAppsResult: WorkSetLaunchMissingAppsResult
        if workSet.launchMissingApps {
            launchMissingAppsResult = await launchMissingAppsForWorkSet(workSet)
            guard isCurrentWorkSetActivation(requestID) else { return }
        } else {
            launchMissingAppsResult = WorkSetLaunchMissingAppsResult()
        }

        let globalEligibleWindows = workSetActivationCandidateWindows(in: latestLiveStateSnapshot ?? liveStateSnapshot)
        let globallyResolvedMembers = resolveWorkSetMembers(workSet.members, in: globalEligibleWindows)
        let moveResult = await moveWorkSetWindowsIntoScope(
            globallyResolvedMembers.compactMap(\.matchedWindow),
            scopeKey: workSet.scopeKey
        )
        guard isCurrentWorkSetActivation(requestID) else { return }

        if moveResult.moved > 0 {
            await refreshLiveState()
            guard isCurrentWorkSetActivation(requestID) else { return }
        }

        if moveResult.moved > 0 {
            let movedRestoreResult = await restoreMinimizedWorkSetMembers(
                resolveWorkSetMembers(
                    workSet.members,
                    in: workSetActivationCandidateWindows(in: latestLiveStateSnapshot ?? liveStateSnapshot)
                )
            )
            restoreMinimizedResult = mergeWorkSetRestoreResults(restoreMinimizedResult, movedRestoreResult)
            guard isCurrentWorkSetActivation(requestID) else { return }
            if movedRestoreResult.restored > 0 {
                await refreshLiveState()
                guard isCurrentWorkSetActivation(requestID) else { return }
            }
        }

        guard let refreshedContext = workSetContext(for: workSet.scopeKey) else {
            self.lastErrorMessage = "Current desktop data is unavailable right now."
            self.lastActionMessage = nil
            return
        }

        let scopeWindows = workSetActivationCandidateWindows(
            in: latestLiveStateSnapshot ?? liveStateSnapshot,
            scopeKey: workSet.scopeKey
        )
        let resolvedMembers = resolveWorkSetMembers(workSet.members, in: scopeWindows)
        let manageableResolvedMembers = resolvedMembers.filter {
            guard let matchedWindow = $0.matchedWindow else { return false }
            return matchedWindow.isRuntimeManageable && !matchedWindow.isMinimized
        }
        let limitedResolvedMembers = resolvedMembers.filter { resolved in
            guard let matchedWindow = resolved.matchedWindow else { return false }
            return !matchedWindow.isRuntimeManageable
        }
        let sameAppCount = resolvedMembers.filter { $0.status == .sameApp }.count
        let missingCount = resolvedMembers.filter { $0.status == .missing }.count
        let activeWindowIDs = Set(manageableResolvedMembers.compactMap { $0.matchedWindow?.id })
        let recoveryMessages = workSetActivationRecoveryMessages(
            restoredMinimized: restoreMinimizedResult.restored,
            failedMinimizedRestore: restoreMinimizedResult.failed,
            launchResult: launchMissingAppsResult
        )

        switch workSet.layoutMode {
        case .stackOnly:
            guard !manageableResolvedMembers.isEmpty else {
                let baseMessage = limitedResolvedMembers.isEmpty
                    ? "No saved windows from this Work Set are available on the current desktop."
                    : "No saved windows from this Work Set can be managed on the current desktop."
                self.lastErrorMessage = ([baseMessage] + recoveryMessages).joined(separator: " ")
                self.lastActionMessage = nil
                return
            }

            if workSet.backdropEnabled {
                updateWorkSetBackdropPresentation(
                    for: workSet,
                    context: refreshedContext,
                    activeWindowIDs: activeWindowIDs,
                    resetDismissal: true
                )
            }

            let transitionReset = await resetWorkSetScopeForActivation(
                scopeKey: workSet.scopeKey,
                incomingWorkSetID: workSet.id,
                incomingLayoutMode: workSet.layoutMode,
                preserveBackdrop: workSet.backdropEnabled
            )
            guard isCurrentWorkSetActivation(requestID) else { return }

            if workSet.backdropEnabled {
                updateWorkSetBackdropPresentation(
                    for: workSet,
                    context: refreshedContext,
                    activeWindowIDs: activeWindowIDs,
                    resetDismissal: false
                )
            }

            let activeStackResult = await stackWorkSetWindows(
                manageableResolvedMembers.compactMap(\.matchedWindow).reversed(),
                primaryWindowID: manageableResolvedMembers.first?.matchedWindow?.id,
                requiresBackdropClearance: workSet.backdropEnabled
            )
            guard isCurrentWorkSetActivation(requestID) else { return }
            let scopeFloatCleanup: (updated: Int, failed: Int)
            if transitionReset.layoutResetAttempted && transitionReset.layoutResetSucceeded {
                scopeFloatCleanup = (0, 0)
            } else {
                scopeFloatCleanup = await normalizeWorkSetScopeToFloatingIfNeeded(scopeKey: workSet.scopeKey)
            }

            self.setActiveWorkSetID(workSet.id, for: workSet.scopeKey)

            var issues = recoveryMessages
            if sameAppCount > 0 {
                issues.append("Used \(sameAppCount) same-app fallback window(s).")
            }
            if moveResult.moved > 0 {
                issues.append("Pulled \(moveResult.moved) window(s) in from another desktop or display.")
            }
            if limitedResolvedMembers.count > 0 {
                issues.append("Skipped \(limitedResolvedMembers.count) limited member window(s).")
            }
            if missingCount > 0 {
                issues.append("\(missingCount) member(s) were missing.")
            }
            if transitionReset.failed > 0 {
                issues.append("Could not fully clear \(transitionReset.failed) leftover tiled window(s).")
            }
            if transitionReset.layoutResetAttempted && !transitionReset.layoutResetSucceeded {
                issues.append("Could not fully leave tiled desktop mode.")
            }
            let failedCount = moveResult.failed
                + activeStackResult.failed
                + scopeFloatCleanup.failed
                + (activeStackResult.primaryFocused ? 0 : 1)
            if failedCount > 0 {
                issues.append("\(failedCount) window operation(s) failed.")
            }

            self.lastActionMessage = "Activated Work Set \(workSet.name)."
            self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")

        case .tiled:
            guard !manageableResolvedMembers.isEmpty else {
                let baseMessage = limitedResolvedMembers.isEmpty
                    ? "No saved windows from this Work Set are available on the current desktop."
                    : "No saved windows from this Work Set can be tiled on the current desktop."
                self.lastErrorMessage = ([baseMessage] + recoveryMessages).joined(separator: " ")
                self.lastActionMessage = nil
                return
            }
            guard await startYabai() else { return }
            guard isCurrentWorkSetActivation(requestID) else { return }

            setActiveWorkSetID(workSet.id, for: workSet.scopeKey)

            rememberOriginalDesktopLayoutBeforeTiledWorkSetOverrideIfNeeded(
                scopeKey: workSet.scopeKey,
                snapshot: latestLiveStateSnapshot ?? liveStateSnapshot
            )

            if workSet.backdropEnabled {
                updateWorkSetBackdropPresentation(
                    for: workSet,
                    context: refreshedContext,
                    activeWindowIDs: activeWindowIDs,
                    resetDismissal: true
                )
            }

            let transitionReset = await resetWorkSetScopeForActivation(
                scopeKey: workSet.scopeKey,
                incomingWorkSetID: workSet.id,
                incomingLayoutMode: workSet.layoutMode,
                preserveBackdrop: workSet.backdropEnabled
            )
            guard isCurrentWorkSetActivation(requestID) else { return }

            if workSet.backdropEnabled {
                updateWorkSetBackdropPresentation(
                    for: workSet,
                    context: refreshedContext,
                    activeWindowIDs: activeWindowIDs,
                    resetDismissal: false
                )
            }

            let tiledResult = await applyTiledWorkSetLayout(
                scopeKey: workSet.scopeKey,
                scopeWindows: visibleWindowsForWorkSetScope(workSet.scopeKey, in: latestLiveStateSnapshot ?? liveStateSnapshot),
                activeWindows: manageableResolvedMembers.compactMap(\.matchedWindow),
                focusPrimary: true
            )
            guard isCurrentWorkSetActivation(requestID) else { return }

            self.setActiveWorkSetID(workSet.id, for: workSet.scopeKey)

            var issues = recoveryMessages
            if sameAppCount > 0 {
                issues.append("Used \(sameAppCount) same-app fallback window(s).")
            }
            if moveResult.moved > 0 {
                issues.append("Pulled \(moveResult.moved) window(s) in from another desktop or display.")
            }
            if limitedResolvedMembers.count > 0 {
                issues.append("Skipped \(limitedResolvedMembers.count) limited member window(s).")
            }
            if missingCount > 0 {
                issues.append("\(missingCount) member(s) were missing.")
            }
            if transitionReset.failed > 0 {
                issues.append("Could not fully clear \(transitionReset.failed) leftover tiled window(s).")
            }
            let failedCount = moveResult.failed
                + (transitionReset.layoutResetAttempted && !transitionReset.layoutResetSucceeded ? 1 : 0)
                + tiledResult.failed
                + (tiledResult.primaryFocused ? 0 : 1)
            if failedCount > 0 {
                issues.append("\(failedCount) window operation(s) failed.")
            }

            self.lastActionMessage = "Activated Work Set \(workSet.name)."
            self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")

        case .template:
            guard let linkedTemplateID = workSet.linkedTemplateID else {
                self.lastErrorMessage = "Choose a linked template for this Work Set first."
                self.lastActionMessage = nil
                return
            }
            guard let template = windowLayoutTemplate(withID: linkedTemplateID) else {
                self.lastErrorMessage = "Linked template is missing."
                self.lastActionMessage = nil
                return
            }

            let transitionReset = await resetWorkSetScopeForActivation(
                scopeKey: workSet.scopeKey,
                incomingWorkSetID: workSet.id,
                incomingLayoutMode: workSet.layoutMode,
                preserveBackdrop: false
            )
            guard isCurrentWorkSetActivation(requestID) else { return }

            let templateResult = await performTemplateApply(
                template: template,
                candidateWindows: manageableResolvedMembers.compactMap(\.matchedWindow),
                display: refreshedContext.display,
                spaceIndex: refreshedContext.scopeKey.spaceIndex,
                requireMatchingDisplayShape: true,
                noMatchesMessage: "No saved windows from this Work Set matched the linked template on this desktop."
            )
            guard isCurrentWorkSetActivation(requestID) else { return }

            if let errorMessage = templateResult.errorMessage {
                self.lastErrorMessage = errorMessage
                self.lastActionMessage = nil
                return
            }

            updateWorkSetBackdropPresentation(
                for: workSet,
                context: refreshedContext,
                activeWindowIDs: activeWindowIDs,
                resetDismissal: true
            )

            let primaryFocused: Bool
            if let primaryWindow = manageableResolvedMembers.first?.matchedWindow {
                primaryFocused = await focusWindowWithRestore(
                    windowID: primaryWindow.id,
                    knownWindow: primaryWindow
                )
            } else {
                primaryFocused = false
            }
            guard isCurrentWorkSetActivation(requestID) else { return }
            let scopeFloatCleanup: (updated: Int, failed: Int)
            if transitionReset.layoutResetAttempted && transitionReset.layoutResetSucceeded {
                scopeFloatCleanup = (0, 0)
            } else {
                scopeFloatCleanup = await normalizeWorkSetScopeToFloatingIfNeeded(scopeKey: workSet.scopeKey)
            }

            self.setActiveWorkSetID(workSet.id, for: workSet.scopeKey)

            var issues = recoveryMessages
            if sameAppCount > 0 {
                issues.append("Used \(sameAppCount) same-app fallback window(s).")
            }
            if moveResult.moved > 0 {
                issues.append("Pulled \(moveResult.moved) window(s) in from another desktop or display.")
            }
            if templateResult.emptyConstrainedSlotCount > 0 {
                issues.append("Left \(templateResult.emptyConstrainedSlotCount) constrained slot(s) empty.")
            }
            if templateResult.extraWindowCount > 0 {
                issues.append("Left \(templateResult.extraWindowCount) extra eligible window(s) unchanged.")
            }
            if templateResult.limitedCount > 0 {
                issues.append("Skipped \(templateResult.limitedCount) limited member window(s).")
            }
            if missingCount > 0 {
                issues.append("\(missingCount) member(s) were missing.")
            }
            if transitionReset.failed > 0 {
                issues.append("Could not fully clear \(transitionReset.failed) leftover tiled window(s).")
            }
            if transitionReset.layoutResetAttempted && !transitionReset.layoutResetSucceeded {
                issues.append("Could not fully leave tiled desktop mode.")
            }
            let failedCount = moveResult.failed
                + templateResult.failedCount
                + scopeFloatCleanup.failed
                + (primaryFocused ? 0 : 1)
            if failedCount > 0 {
                issues.append("\(failedCount) window operation(s) failed.")
            }

            self.lastActionMessage = "Activated Work Set \(workSet.name)."
            self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")
        }

        await refreshLiveState()
    }

    private func isCurrentWorkSetActivation(_ requestID: Int) -> Bool {
        !Task.isCancelled && workSetActivationRequestID == requestID
    }

    private func workSetActivationCandidateWindows(
        in snapshot: LiveStateSnapshot?,
        scopeKey: WorkSetScopeKey? = nil
    ) -> [WindowState] {
        guard let snapshot else { return [] }
        return snapshot.windows.filter { window in
            if let scopeKey,
               (window.space != scopeKey.spaceIndex || window.display != scopeKey.displayID) {
                return false
            }
            guard !window.isHidden,
                  window.isVisible || window.isMinimized else {
                return false
            }
            return !isBackdropSurfaceWindow(
                window,
                normalizedTitle: window.title.trimmingCharacters(in: .whitespacesAndNewlines),
                normalizedRole: window.role.trimmingCharacters(in: .whitespacesAndNewlines),
                normalizedSubrole: window.subrole.trimmingCharacters(in: .whitespacesAndNewlines),
                in: snapshot
            )
        }
        .sorted(by: workSetWindowSort)
    }

    private func restoreMinimizedWorkSetMembers(
        _ resolvedMembers: [WorkSetResolvedMember]
    ) async -> (restored: Int, failed: Int) {
        var seenWindowIDs = Set<Int>()
        let minimizedWindows = resolvedMembers.compactMap(\.matchedWindow).filter { window in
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

    private func mergeWorkSetRestoreResults(
        _ lhs: (restored: Int, failed: Int),
        _ rhs: (restored: Int, failed: Int)
    ) -> (restored: Int, failed: Int) {
        (lhs.restored + rhs.restored, lhs.failed + rhs.failed)
    }

    func restoreMinimizedWorkSetWindow(_ window: WindowState) async -> Bool {
        logged(await WindowControl.setMinimized(false, windowID: window.id, pid: window.pid))
    }

    private func launchMissingAppsForWorkSet(_ workSet: WorkSet) async -> WorkSetLaunchMissingAppsResult {
        let candidates = workSetActivationCandidateWindows(in: latestLiveStateSnapshot ?? liveStateSnapshot)
        let resolvedMembers = resolveWorkSetMembers(workSet.members, in: candidates)
        let missingMembers = resolvedMembers.compactMap { resolved -> WorkSetMember? in
            resolved.matchedWindow == nil ? resolved.member : nil
        }
        guard !missingMembers.isEmpty else { return WorkSetLaunchMissingAppsResult() }

        var result = WorkSetLaunchMissingAppsResult()
        var launchedMembersByKey: [String: WorkSetMember] = [:]

        for member in missingMembers {
            guard !Task.isCancelled else { break }
            guard let launchKey = workSetLaunchKey(for: member),
                  launchedMembersByKey[launchKey] == nil,
                  !workSetMemberAppIsRunning(member) else {
                continue
            }

            let launched = await launchWorkSetMemberApp(member)
            if launched {
                launchedMembersByKey[launchKey] = member
                result.launched += 1
            } else {
                result.failed += 1
            }
        }

        guard !launchedMembersByKey.isEmpty else { return result }

        var unresolvedLaunchKeys = Set(launchedMembersByKey.keys)
        for attempt in 0..<16 {
            guard !Task.isCancelled else { break }
            try? await Task.sleep(for: .milliseconds(250))
            await refreshLiveState()

            let refreshedCandidates = workSetActivationCandidateWindows(in: latestLiveStateSnapshot ?? liveStateSnapshot)
            let refreshedResolvedMembers = resolveWorkSetMembers(workSet.members, in: refreshedCandidates)
            for resolved in refreshedResolvedMembers where resolved.matchedWindow != nil {
                if let launchKey = workSetLaunchKey(for: resolved.member) {
                    unresolvedLaunchKeys.remove(launchKey)
                }
            }

            if unresolvedLaunchKeys.isEmpty || attempt == 15 {
                break
            }
        }

        result.noWindow = unresolvedLaunchKeys.count
        return result
    }

    private func workSetLaunchKey(for member: WorkSetMember) -> String? {
        if let bundleIdentifier = member.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty {
            return "bundle:\(bundleIdentifier.lowercased())"
        }
        let appName = normalizedAppRuleKey(member.appName)
        return appName.isEmpty ? nil : "app:\(appName)"
    }

    private func workSetMemberAppIsRunning(_ member: WorkSetMember) -> Bool {
        if let bundleIdentifier = member.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleIdentifier.isEmpty,
           !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
            return true
        }

        let appName = normalizedAppRuleKey(member.appName)
        guard !appName.isEmpty else { return false }
        return NSWorkspace.shared.runningApplications.contains { runningApp in
            normalizedAppRuleKey(runningApp.localizedName ?? "") == appName
        }
    }

    private func launchWorkSetMemberApp(_ member: WorkSetMember) async -> Bool {
        let command: ShellCommand
        if let bundleURLPath = member.bundleURLPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleURLPath.isEmpty,
           FileManager.default.fileExists(atPath: bundleURLPath) {
            command = ShellCommand("/usr/bin/open", [bundleURLPath], timeout: 3.0)
        } else if let bundleIdentifier = member.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundleIdentifier.isEmpty {
            command = ShellCommand("/usr/bin/open", ["-b", bundleIdentifier], timeout: 3.0)
        } else {
            let appName = member.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appName.isEmpty else { return false }
            command = ShellCommand("/usr/bin/open", ["-a", appName], timeout: 3.0)
        }

        let launch = await doctorService.runSupportCommand(command)
        appendCommandLog(from: launch)
        return launch.isSuccess
    }

    private func workSetActivationRecoveryMessages(
        restoredMinimized: Int,
        failedMinimizedRestore: Int,
        launchResult: WorkSetLaunchMissingAppsResult
    ) -> [String] {
        var messages: [String] = []
        if restoredMinimized > 0 {
            messages.append("Restored \(restoredMinimized) minimized window(s).")
        }
        if failedMinimizedRestore > 0 {
            messages.append("Could not restore \(failedMinimizedRestore) minimized window(s).")
        }
        if launchResult.launched > 0 {
            messages.append("Launched \(launchResult.launched) app(s).")
        }
        if launchResult.noWindow > 0 {
            messages.append("\(launchResult.noWindow) launched app(s) opened no window.")
        }
        if launchResult.failed > 0 {
            messages.append("\(launchResult.failed) app launch(es) failed.")
        }
        return messages
    }

    private func resetWorkSetScopeForActivation(
        scopeKey: WorkSetScopeKey,
        incomingWorkSetID: UUID,
        incomingLayoutMode: WorkSetLayoutMode,
        preserveBackdrop: Bool
    ) async -> (updated: Int, failed: Int, layoutResetAttempted: Bool, layoutResetSucceeded: Bool) {
        guard let activeID = activeWorkSetID(for: scopeKey),
              activeID != incomingWorkSetID,
              let activeWorkSet = workSet(withID: activeID),
              activeWorkSet.layoutMode == .tiled else {
            return (0, 0, false, true)
        }

        if !preserveBackdrop {
            hideWorkSetBackdrop(for: scopeKey)
        }

        if incomingLayoutMode == .tiled {
            return (0, 0, false, true)
        }

        let switchedToFloat = await setDesktopLayout("float", spaceIndex: scopeKey.spaceIndex, remember: false)
        if switchedToFloat {
            savedDesktopLayoutBeforeTiledWorkSetByScope.removeValue(forKey: scopeKey)
        }

        return (0, 0, true, switchedToFloat)
    }

    private func updateWorkSetBackdropPresentation(
        for workSet: WorkSet,
        context: WorkSetDesktopContext,
        activeWindowIDs: Set<Int>,
        resetDismissal: Bool
    ) {
        if resetDismissal {
            clearDismissedWorkSetBackdrop(for: workSet.scopeKey)
        }
        if workSet.backdropEnabled {
            let anchorWindow = workSetBackdropAnchorWindow(
                scopeKey: workSet.scopeKey,
                excluding: activeWindowIDs
            )
            showWorkSetBackdrop(for: workSet, display: context.display, anchorWindow: anchorWindow)
        } else {
            hideWorkSetBackdrop(for: workSet.scopeKey)
        }
    }

    private func visibleWindowsForWorkSetScope(
        _ scopeKey: WorkSetScopeKey,
        in snapshot: LiveStateSnapshot?
    ) -> [WindowState] {
        guard let snapshot else { return [] }
        return snapshot.windows.filter {
            $0.space == scopeKey.spaceIndex &&
            $0.isVisible &&
            !$0.isMinimized &&
            !$0.isHidden &&
            !isBackdropSurfaceWindow(
                $0,
                normalizedTitle: $0.title.trimmingCharacters(in: .whitespacesAndNewlines),
                normalizedRole: $0.role.trimmingCharacters(in: .whitespacesAndNewlines),
                normalizedSubrole: $0.subrole.trimmingCharacters(in: .whitespacesAndNewlines),
                in: snapshot
            )
        }
        .sorted(by: workSetWindowSort)
    }

    private func rememberOriginalDesktopLayoutBeforeTiledWorkSetOverrideIfNeeded(
        scopeKey: WorkSetScopeKey,
        snapshot: LiveStateSnapshot?
    ) {
        guard savedDesktopLayoutBeforeTiledWorkSetByScope[scopeKey] == nil,
              let layout = snapshot?.spaces.first(where: { $0.index == scopeKey.spaceIndex && $0.displayId == scopeKey.displayID })?.layout?.lowercased(),
              !layout.isEmpty else {
            return
        }
        savedDesktopLayoutBeforeTiledWorkSetByScope[scopeKey] = layout
    }

    func restoreSavedTiledWorkSetDesktopLayoutIfNeeded(scopeKey: WorkSetScopeKey) async -> Bool {
        guard let savedLayout = savedDesktopLayoutBeforeTiledWorkSetByScope[scopeKey] else {
            return true
        }
        let restored = await setDesktopLayout(savedLayout, spaceIndex: scopeKey.spaceIndex, remember: false)
        if restored {
            savedDesktopLayoutBeforeTiledWorkSetByScope.removeValue(forKey: scopeKey)
        }
        return restored
    }

    private func normalizeWorkSetScopeToFloatingIfNeeded(
        scopeKey: WorkSetScopeKey
    ) async -> (updated: Int, failed: Int) {
        var snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        if snapshot == nil {
            await refreshLiveState()
            snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        }
        let windows = visibleWindowsForWorkSetScope(scopeKey, in: snapshot)
            .filter { $0.isRuntimeManageable && !$0.floating }
        guard !windows.isEmpty else { return (0, 0) }

        let result = await setFloatingStateForWindows(windows, shouldFloat: true)
        if result.updated > 0 {
            try? await Task.sleep(for: .milliseconds(60))
            await refreshLiveState()
        }
        return result
    }

    private func applyTiledWorkSetLayout(
        scopeKey: WorkSetScopeKey,
        scopeWindows: [WindowState],
        activeWindows: [WindowState],
        focusPrimary: Bool
    ) async -> (updated: Int, failed: Int, primaryFocused: Bool) {
        guard !activeWindows.isEmpty else { return (0, 0, false) }

        guard await startYabai() else { return (0, activeWindows.count, false) }
        let activeWindowIDs = Set(activeWindows.map(\.id))
        let nonMembers = scopeWindows.filter {
            !activeWindowIDs.contains($0.id) && $0.isRuntimeManageable
        }

        let nonMemberIDs = Set(nonMembers.map(\.id))
        let rebuildResult = await rebuildBalancedTileLayout(
            spaceIndex: scopeKey.spaceIndex, windows: activeWindows, rememberLayout: false
        ) { nonMemberIDs.contains($0.id) }

        let restackResult = await restackTiledWorkSetWindowsAboveBackdrop(
            activeWindows.reversed(),
            primaryWindow: focusPrimary ? activeWindows.first : nil
        )

        return (
            updated: rebuildResult.updated + restackResult.updated,
            failed: rebuildResult.failed + restackResult.failed,
            primaryFocused: restackResult.primaryFocused
        )
    }

    private func restackTiledWorkSetWindowsAboveBackdrop<S: Sequence>(
        _ windows: S,
        primaryWindow: WindowState?
    ) async -> (updated: Int, failed: Int, primaryFocused: Bool) where S.Element == WindowState {
        var updated = 0
        var failed = 0

        for window in windows {
            guard !Task.isCancelled else { break }
            let raised = await focusWorkSetStackWindow(window)
            if raised {
                updated += 1
            } else {
                failed += 1
            }
            try? await Task.sleep(for: .milliseconds(4))
        }

        let primaryFocused: Bool
        if let primaryWindow {
            primaryFocused = await focusWindowWithRestore(
                windowID: primaryWindow.id,
                knownWindow: primaryWindow
            )
        } else {
            primaryFocused = true
        }

        return (updated, failed, primaryFocused)
    }

    private func prepareWorkSetActivationScope(_ scopeKey: WorkSetScopeKey) async -> Bool {
        for attempt in 0..<6 {
            await refreshLiveState()
            if visibleWorkSetContexts.contains(where: { $0.scopeKey == scopeKey }) {
                return true
            }
            if attempt < 5 {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        return visibleWorkSetContexts.contains(where: { $0.scopeKey == scopeKey })
    }

    private func moveWorkSetWindowsIntoScope(
        _ windows: [WindowState],
        scopeKey: WorkSetScopeKey
    ) async -> (moved: Int, failed: Int) {
        guard !windows.isEmpty else { return (0, 0) }

        var moved = 0
        var failed = 0
        let targetDisplay = workSetContext(for: scopeKey)?.display

        for window in windows {
            guard !Task.isCancelled else { break }
            guard !workSetWindowMatchesScope(window, scopeKey: scopeKey, targetDisplay: targetDisplay) else {
                continue
            }

            let movedIntoScope = await moveWindowIntoWorkSetScope(
                window: window,
                scopeKey: scopeKey,
                targetDisplay: targetDisplay
            )
            if movedIntoScope {
                moved += 1
            } else {
                failed += 1
            }
        }

        return (moved, failed)
    }

    func moveWindowIntoWorkSetScope(
        window: WindowState,
        scopeKey: WorkSetScopeKey,
        targetDisplay: DisplayState?
    ) async -> Bool {
        // yabai pulls its tiles back when something else moves them.
        if isTiled(window, in: (latestLiveStateSnapshot ?? liveStateSnapshot)?.spaces ?? []) {
            _ = await setFloatingStateForWindows([window], shouldFloat: true)
        }
        let sent = logged(await WindowControl.send(windowID: window.id, toDesktop: scopeKey.spaceIndex))
        if sent, await workSetWindowIsInScope(windowID: window.id, scopeKey: scopeKey, targetDisplay: targetDisplay) {
            return true
        }

        // macOS lets some windows move only by position, which reaches a desktop in view.
        guard let targetDisplay,
              window.hasAXReference,
              window.canMove else {
            return false
        }

        return await moveWindowIntoWorkSetScopeUsingAccessibility(
            window: window,
            scopeKey: scopeKey,
            targetDisplay: targetDisplay
        )
    }

    private func workSetWindowIsInScope(
        windowID: Int,
        scopeKey: WorkSetScopeKey,
        targetDisplay: DisplayState?
    ) async -> Bool {
        try? await Task.sleep(for: .milliseconds(140))
        await refreshLiveState()
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot,
              let updated = snapshot.windows.first(where: { $0.id == windowID }) else {
            return false
        }
        let resolvedTargetDisplay = snapshot.displays.first(where: { $0.id == scopeKey.displayID }) ?? targetDisplay
        return workSetWindowMatchesScope(updated, scopeKey: scopeKey, targetDisplay: resolvedTargetDisplay)
    }

    private func moveWindowIntoWorkSetScopeUsingAccessibility(
        window: WindowState,
        scopeKey: WorkSetScopeKey,
        targetDisplay: DisplayState
    ) async -> Bool {
        if window.isMinimized {
            _ = await restoreMinimizedWorkSetWindow(window)
        }
        let target = workSetAccessibilityTargetPoint(for: window, targetDisplay: targetDisplay)
        let frame = CGRect(x: target.x, y: target.y, width: window.frameW, height: window.frameH)
        guard await placeWindow(window, at: frame) else { return false }

        return await workSetWindowIsInScope(
            windowID: window.id,
            scopeKey: scopeKey,
            targetDisplay: targetDisplay
        )
    }

    private func workSetAccessibilityTargetPoint(
        for window: WindowState,
        targetDisplay: DisplayState
    ) -> CGPoint {
        let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        let sourceDisplay = snapshot?.displays.first(where: { $0.id == window.display })
        let bounds = placementFrame(for: targetDisplay)

        let horizontalInset = min(max(bounds.width * 0.04, 28), 84)
        let verticalInset = min(max(bounds.height * 0.05, 42), 108)
        let fallbackX = bounds.minX + horizontalInset
        let fallbackY = bounds.minY + verticalInset

        let desiredX: Double
        let desiredY: Double
        if let sourceDisplay {
            desiredX = bounds.minX + (window.frameX - sourceDisplay.frameX)
            desiredY = bounds.minY + (window.frameY - sourceDisplay.frameY)
        } else {
            desiredX = fallbackX
            desiredY = fallbackY
        }

        let maxX = max(fallbackX, bounds.maxX - max(window.frameW, 180) - horizontalInset)
        let maxY = max(fallbackY, bounds.maxY - max(window.frameH, 140) - verticalInset)

        return CGPoint(
            x: min(max(desiredX, fallbackX), maxX),
            y: min(max(desiredY, fallbackY), maxY)
        )
    }

    func workSetWindowMatchesScope(
        _ window: WindowState,
        scopeKey: WorkSetScopeKey,
        targetDisplay: DisplayState?
    ) -> Bool {
        guard window.space == scopeKey.spaceIndex,
              window.display == scopeKey.displayID else {
            return false
        }
        guard let targetDisplay else {
            return true
        }
        return workSetWindowAppearsOnDisplay(window, display: targetDisplay)
    }

    private func workSetWindowAppearsOnDisplay(_ window: WindowState, display: DisplayState) -> Bool {
        let displayRect = workAreaDisplayFrame(for: display)
        let windowRect = CGRect(
            x: window.frameX,
            y: window.frameY,
            width: window.frameW,
            height: window.frameH
        )
        guard !displayRect.isEmpty, !windowRect.isEmpty else {
            return false
        }

        let center = CGPoint(x: windowRect.midX, y: windowRect.midY)
        if displayRect.contains(center) {
            return true
        }

        let intersection = displayRect.intersection(windowRect)
        guard !intersection.isNull, !intersection.isEmpty else {
            return false
        }

        let windowArea = max(windowRect.width * windowRect.height, 1)
        let visibleShare = (intersection.width * intersection.height) / windowArea
        return visibleShare >= 0.35
    }

    func stackWorkSetWindows<S: Sequence>(
        _ windows: S,
        primaryWindowID: Int?,
        requiresBackdropClearance: Bool
    ) async -> (updated: Int, failed: Int, primaryFocused: Bool) where S.Element == WindowState {
        let orderedWindows = Array(windows)
        var updated = 0
        var failed = 0

        for window in orderedWindows {
            guard !Task.isCancelled else { break }
            let raised = requiresBackdropClearance && window.isRuntimeManageable
                ? await focusWorkSetStackWindow(window)
                : logged(await WindowControl.raise(windowID: window.id, pid: window.pid))
            if raised {
                updated += 1
            } else {
                failed += 1
            }
            try? await Task.sleep(for: .milliseconds(2))
        }

        let primaryFocused: Bool
        if let primaryWindowID,
           let primaryWindow = orderedWindows.first(where: { $0.id == primaryWindowID }) {
            primaryFocused = await focusWindowWithRestore(windowID: primaryWindowID, knownWindow: primaryWindow)
        } else {
            primaryFocused = true
        }

        return (updated, failed, primaryFocused)
    }

    /// Focus is what lifts a window over a backdrop. The next window is waiting, so don't wait for the app.
    private func focusWorkSetStackWindow(_ window: WindowState) async -> Bool {
        logged(await WindowControl.focus(windowID: window.id, pid: window.pid, waits: false))
    }
}
