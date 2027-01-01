import Foundation

struct TemplateApplyRunResult {
    let assignedCount: Int
    let emptyConstrainedSlotCount: Int
    let extraWindowCount: Int
    let limitedCount: Int
    let failedCount: Int
    let errorMessage: String?
}

@MainActor
extension AppModel {
    func applyWindowLayoutTemplate(templateID: UUID) {
        arrange("Template \(templateID)") { await self.applyWindowLayoutTemplateInternal(templateID: templateID) }
    }

    private func applyWindowLayoutTemplateInternal(templateID: UUID) async {
        guard let template = windowLayoutTemplate(withID: templateID) else {
            self.lastErrorMessage = "Template no longer exists."
            self.lastActionMessage = nil
            return
        }

        if let disabledReason = templateApplyDisabledReason(template) {
            self.lastErrorMessage = disabledReason
            self.lastActionMessage = nil
            return
        }
        await endSoloWindow()

        guard !template.slots.isEmpty else {
            self.lastErrorMessage = "Template has no slots yet."
            self.lastActionMessage = nil
            return
        }

        guard let state = await currentDesktopVisibleWindowsForBulkLayout(template: template),
              let display = state.display else {
            return
        }

        let result = await undoably("Template “\(template.name)”", desktop: state.spaceIndex) {
            await performTemplateApply(
                template: template,
                candidateWindows: state.windows,
                display: display,
                spaceIndex: state.spaceIndex,
                requireMatchingDisplayShape: false,
                noMatchesMessage: "No windows matched this template on the current desktop."
            )
        }

        if let errorMessage = result.errorMessage {
            self.lastErrorMessage = errorMessage
            self.lastActionMessage = nil
            return
        }
        closeIntroAfterFirstUse(.templates)

        var issues: [String] = []
        let placement = placementFrame(for: display)
        if let fitNotice = template.displayShapeKey.fitNotice(width: placement.width, height: placement.height) {
            issues.append(fitNotice)
        }
        if result.emptyConstrainedSlotCount > 0 {
            issues.append("Left \(result.emptyConstrainedSlotCount) constrained slot(s) empty.")
        }
        if result.limitedCount > 0 {
            issues.append("Skipped \(result.limitedCount) limited window(s).")
        }
        let extraCount = max(0, result.extraWindowCount)
        if extraCount > 0 {
            issues.append("Left \(extraCount) extra eligible window(s) unchanged.")
        }
        let failedCount = result.failedCount
        if failedCount > 0 {
            issues.append("\(failedCount) window(s) could not be placed.")
        }

        self.lastActionMessage = "Applied template \(template.name) to \(result.assignedCount) window(s)."
        self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")
        await refreshLiveState()
    }

    func performTemplateApply(
        template: WindowLayoutTemplate,
        candidateWindows: [WindowState],
        display: DisplayState,
        spaceIndex: Int,
        requireMatchingDisplayShape: Bool,
        noMatchesMessage: String
    ) async -> TemplateApplyRunResult {
        if requireMatchingDisplayShape,
           !template.displayShapeKey.matches(width: display.frameW, height: display.frameH) {
            return TemplateApplyRunResult(
                assignedCount: 0,
                emptyConstrainedSlotCount: 0,
                extraWindowCount: 0,
                limitedCount: 0,
                failedCount: 0,
                errorMessage: "Linked template does not match this display shape."
            )
        }

        let eligibleWindows = candidateWindows.filter(\.isRuntimeManageable)
        let limitedCount = candidateWindows.filter { !$0.isRuntimeManageable }.count
        let assignment = assignTemplateWindows(
            for: template,
            from: eligibleWindows
        )
        let assignedWindows = assignment.assignments.map(\.window)

        guard !assignedWindows.isEmpty else {
            return TemplateApplyRunResult(
                assignedCount: 0,
                emptyConstrainedSlotCount: assignment.emptyConstrainedSlotCount,
                extraWindowCount: assignment.extraWindowCount,
                limitedCount: limitedCount,
                failedCount: 0,
                errorMessage: noMatchesMessage
            )
        }

        let floatResult = await setFloatingStateForWindows(
            assignedWindows.filter { !$0.floating },
            shouldFloat: true
        )
        if floatResult.updated > 0 {
            try? await Task.sleep(for: .milliseconds(120))
        }

        let frameResult = await applyTemplateFrames(
            assignments: assignment.assignments,
            template: template,
            display: display
        )
        let stackingResult = await applyTemplateStacking(
            assignments: assignment.assignments,
            spaceIndex: spaceIndex
        )

        return TemplateApplyRunResult(
            assignedCount: assignedWindows.count,
            emptyConstrainedSlotCount: assignment.emptyConstrainedSlotCount,
            extraWindowCount: assignment.extraWindowCount,
            limitedCount: limitedCount,
            failedCount: floatResult.failed + frameResult.failed + stackingResult.failed,
            errorMessage: nil
        )
    }

    private func orderedTemplateCandidateWindows(from windows: [WindowState]) -> [WindowState] {
        guard let focusedIndex = windows.firstIndex(where: \.focused) else {
            return windows
        }
        var ordered = windows
        let focused = ordered.remove(at: focusedIndex)
        ordered.insert(focused, at: 0)
        return ordered
    }

    private func assignTemplateWindows(
        for template: WindowLayoutTemplate,
        from eligibleWindows: [WindowState]
    ) -> (assignments: [(slot: WindowLayoutSlot, window: WindowState)], emptyConstrainedSlotCount: Int, extraWindowCount: Int) {
        let orderedSlots = WindowLayoutTemplate.sortedSlots(template.slots)
        let constrainedSlots = orderedSlots.filter { !$0.allowedApps.isEmpty }
        let unconstrainedSlots = orderedSlots.filter(\.allowedApps.isEmpty)
        let stableWindows = eligibleWindows
        var usedWindowIDs = Set<Int>()
        var assignments: [(slot: WindowLayoutSlot, window: WindowState)] = []
        var emptyConstrainedSlotCount = 0

        for slot in constrainedSlots {
            let allowedKeys = Set(slot.allowedApps.map(normalizedAppRuleKey).filter { !$0.isEmpty })
            guard !allowedKeys.isEmpty else { continue }
            guard let match = stableWindows.first(where: { window in
                !usedWindowIDs.contains(window.id) && allowedKeys.contains(normalizedAppRuleKey(window.app))
            }) else {
                emptyConstrainedSlotCount += 1
                continue
            }
            usedWindowIDs.insert(match.id)
            assignments.append((slot: slot, window: match))
        }

        let remainingWindows = orderedTemplateCandidateWindows(
            from: stableWindows.filter { !usedWindowIDs.contains($0.id) }
        )
        var remainingIterator = remainingWindows.makeIterator()
        for slot in unconstrainedSlots {
            guard let match = remainingIterator.next() else { break }
            usedWindowIDs.insert(match.id)
            assignments.append((slot: slot, window: match))
        }

        let orderedAssignments = assignments.sorted { lhs, rhs in
            let ordered = WindowLayoutTemplate.sortedSlots([lhs.slot, rhs.slot])
            return ordered.first?.id == lhs.slot.id
        }
        return (
            assignments: orderedAssignments,
            emptyConstrainedSlotCount: emptyConstrainedSlotCount,
            extraWindowCount: max(0, stableWindows.count - orderedAssignments.count)
        )
    }

    func applyTemplateFrames(
        assignments: [(slot: WindowLayoutSlot, window: WindowState)],
        template: WindowLayoutTemplate,
        display: DisplayState
    ) async -> (updated: Int, failed: Int) {
        await placeWindows(assignments.map {
            ($0.window, templateWindowFrame(for: $0.slot, template: template, display: display))
        })
    }

    private func templateWindowFrame(
        for slot: WindowLayoutSlot,
        template: WindowLayoutTemplate,
        display: DisplayState
    ) -> CGRect {
        RecentWindowTemplatePlanner.absoluteFrame(
            for: slot,
            sourceAspectRatio: template.displayShapeKey.aspectRatio,
            displayFrame: placementFrame(for: display),
            usableFrame: recentWindowGridUsableFrame(for: display)
        )
    }

    private func applyTemplateStacking(
        assignments: [(slot: WindowLayoutSlot, window: WindowState)],
        spaceIndex: Int
    ) async -> (updated: Int, failed: Int) {
        guard assignments.count > 1 else { return (0, 0) }

        let orderedAssignments = assignments.sorted { lhs, rhs in
            if lhs.slot.zIndex != rhs.slot.zIndex {
                return lhs.slot.zIndex < rhs.slot.zIndex
            }
            let geometric = WindowLayoutTemplate.sortedSlots([lhs.slot, rhs.slot])
            return geometric.first?.id == lhs.slot.id
        }

        var updated = 0
        var failed = 0

        for assignment in orderedAssignments {
            let raised = await raiseWindowOnly(
                windowID: assignment.window.id,
                targetSpace: spaceIndex,
                bypassCooldown: true,
                allowFocusFallback: false
            )
            if raised {
                updated += 1
            } else {
                failed += 1
            }
            try? await Task.sleep(for: .milliseconds(35))
        }

        return (updated, failed)
    }
}
