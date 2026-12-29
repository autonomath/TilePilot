import Foundation

enum DesktopArrangement: String {
    case floatAll = "Float All Windows"
    case tileAll = "Tile All Windows"
    case gridFloating = "Floating Grid"
    case rebuildTileLayout = "Retile & Balance"
}

@MainActor
extension AppModel {
    func setVisibleWindowsFloatingCurrentDesktop() { arrangeCurrentDesktop(.floatAll) }

    func setVisibleWindowsTiledCurrentDesktop() { arrangeCurrentDesktop(.tileAll) }

    func applyFloatingGridToCurrentDesktop() { arrangeCurrentDesktop(.gridFloating) }

    func rebuildTileLayoutCurrentDesktop() { arrangeCurrentDesktop(.rebuildTileLayout) }

    private func arrangeCurrentDesktop(_ operation: DesktopArrangement) {
        arrange(operation.rawValue) { await self.applyVisibleWindowsLayoutOperation(operation) }
    }

    /// One arrangement after the other, each starting from what the last one left. Asking again for the
    /// one under way does nothing, because holding the keys keeps asking. `everyTime` is for those that
    /// say themselves which desktop they mean, and that count each time.
    func arrange(_ name: String, everyTime: Bool = false, _ work: @escaping () async -> Void) {
        let desktop = activeDesktopIndex
        guard everyTime || arrangement?.name != name || arrangement?.desktop != desktop else { return }
        let previous = arrangement?.task
        let id = UUID()
        arrangement = (id, name, desktop, Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if previous != nil { await self.refreshLiveState() }
            // Whoever has gone to another desktop since didn't mean that one.
            if previous == nil || everyTime || self.activeDesktopIndex == desktop { await work() }
            if self.arrangement?.id == id { self.arrangement = nil }
        })
    }

    /// Solo Window ends before anything arranges the windows. The invisible tile it keeps would take
    /// part, and later it would put its window back where that one was.
    func endSoloWindow() async {
        if await soloWindow.end() { await refreshLiveState() }
    }

    private func applyVisibleWindowsLayoutOperation(_ operation: DesktopArrangement) async {
        if let windowControlDisabledReason {
            lastErrorMessage = windowControlDisabledReason
            lastActionMessage = nil
            return
        }

        // Started from a shortcut, this runs in the background, where App Nap would make each of its
        // many steps several times slower.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Arrange windows")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        await endSoloWindow()
        guard let state = await currentDesktopVisibleWindowsForBulkLayout() else { return }
        await undoably(operation.rawValue, desktop: state.spaceIndex) { await arrangeWindows(operation, state) }
    }

    private func arrangeWindows(
        _ operation: DesktopArrangement, _ desktop: (spaceIndex: Int, display: DisplayState?, windows: [WindowState])
    ) async {
        var state = desktop
        if operation == .tileAll || operation == .rebuildTileLayout, !RunningYabai.isRunning {
            // yabai knows which windows it tiles, so look again once it runs.
            guard await startYabai() else { return }
            await refreshLiveState()
            guard let refreshed = await currentDesktopVisibleWindowsForBulkLayout() else { return }
            guard refreshed.spaceIndex == state.spaceIndex else {
                lastErrorMessage = "Desktop \(state.spaceIndex) wasn’t tiled, because you went to another one meanwhile."
                lastActionMessage = nil
                return
            }
            state = refreshed
        }
        let totalVisibleCount = state.windows.count
        let limitedCount = state.windows.filter { !$0.isRuntimeManageable }.count
        let neverAutoTileWindows = bulkLayoutNeverAutoTileWindows(from: state.windows)
        let tilingEligibleWindows = bulkLayoutTilingEligibleWindows(from: state.windows)

        if totalVisibleCount == 0 {
            self.lastErrorMessage = "No visible windows on the current desktop."
            self.lastActionMessage = nil
            return
        }

        switch operation {
        case .floatAll:
            let result = await stopTilingDesktop(state.spaceIndex, windows: state.windows)
            if result.updated > 0 {
                await bringArrangedWindowsToFront()
            }
            await finishVisibleWindowsLayoutOperation(
                operation,
                totalVisibleCount: totalVisibleCount,
                updatedCount: result.updated,
                ruleExceptionCount: 0,
                limitedCount: limitedCount,
                failedCount: result.failed
            )

        case .gridFloating:
            let floatResult = await stopTilingDesktop(state.spaceIndex, windows: state.windows)
            await refreshLiveState()
            guard let refreshed = await currentDesktopVisibleWindowsForBulkLayout(), refreshed.spaceIndex == state.spaceIndex else { return }
            state = refreshed
            let gridResult = await applyGridFrames(
                to: state.windows.filter { $0.isRuntimeManageable },
                display: state.display
            )
            await bringArrangedWindowsToFront()
            await finishVisibleWindowsLayoutOperation(
                operation,
                totalVisibleCount: totalVisibleCount,
                updatedCount: floatResult.updated + gridResult.updated,
                ruleExceptionCount: 0,
                limitedCount: limitedCount,
                failedCount: floatResult.failed + gridResult.failed
            )

        case .tileAll, .rebuildTileLayout:
            // yabai never tiles TilePilot's own windows.
            if operation == .tileAll, !tilingEligibleWindows.contains(where: { $0.isRuntimeManageable && $0.pid != Int(getpid()) }) {
                // Windows that open later tile.
                guard await setDesktopLayout("bsp", spaceIndex: state.spaceIndex) else { return }
            }
            let neverTiled = Set(neverAutoTileWindows.map(\.id))
            let result = await rebuildBalancedTileLayout(spaceIndex: state.spaceIndex, windows: tilingEligibleWindows) {
                neverTiled.contains($0.id)
            }
            await finishVisibleWindowsLayoutOperation(
                operation,
                totalVisibleCount: totalVisibleCount,
                updatedCount: result.updated,
                ruleExceptionCount: neverAutoTileWindows.count,
                limitedCount: limitedCount,
                failedCount: result.failed
            )
        }

        await refreshLiveState()
        await refreshDoctor()
    }

    /// The keyboard stays with the window in use. Arranged windows hardly cover each other, so none of
    /// them needs it to be seen.
    private func bringArrangedWindowsToFront() async {
        await refreshLiveState()
        let focused = latestLiveStateSnapshot?.windows.first(where: \.focused)
        await bringFloatingWindowsToFrontCurrentDesktop(flaggedOnly: false, reason: .manualAll, bypassCooldown: true, mayFocus: false)
        // Raising another window of the app in front hands the keyboard to that one.
        if let focused, WindowServer.frontmostPID().map(Int.init) == focused.pid {
            logged(await WindowControl.focus(windowID: focused.id, pid: focused.pid))
        }
    }

    /// Turns a desktop's tiling off, which lets go of all its windows at once and of new ones too.
    private func stopTilingDesktop(_ spaceIndex: Int, windows: [WindowState]) async -> (updated: Int, failed: Int) {
        guard desktopTilingEnabled(spaceIndex: spaceIndex) == true else { return (0, 0) }
        let tiledCount = windows.filter { $0.isRuntimeManageable && !$0.floating }.count
        return await setDesktopLayout("float", spaceIndex: spaceIndex) ? (tiledCount, 0) : (0, tiledCount)
    }

    func currentDesktopVisibleWindowsForBulkLayout(template: WindowLayoutTemplate? = nil) async -> (spaceIndex: Int, display: DisplayState?, windows: [WindowState])? {
        var snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        if snapshot?.source != .live {
            await refreshLiveState()
            snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        }

        let resolvedTarget: (space: SpaceState, display: DisplayState)?
        if let snapshot, let template {
            resolvedTarget = preferredTemplateTarget(for: template, in: snapshot)
        } else {
            resolvedTarget = nil
        }

        guard let snapshot,
              snapshot.source == .live,
              let spaceIndex = resolvedTarget?.space.index ?? activeSpaceIndex(in: snapshot) else {
            self.lastErrorMessage = "Current desktop data is unavailable right now."
            self.lastActionMessage = nil
            return nil
        }

        let spaceDisplay = resolvedTarget?.display ?? snapshot.spaces.first(where: { $0.index == spaceIndex }).flatMap { space in
            snapshot.displays.first(where: { $0.id == space.displayId })
        }

        let windows = snapshot.windows.filter {
            $0.space == spaceIndex &&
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
        .sorted { lhs, rhs in
            if abs(lhs.frameY - rhs.frameY) > 8 { return lhs.frameY < rhs.frameY }
            if abs(lhs.frameX - rhs.frameX) > 8 { return lhs.frameX < rhs.frameX }
            if lhs.focused != rhs.focused { return lhs.focused && !rhs.focused }
            return lhs.id < rhs.id
        }
        return (spaceIndex, spaceDisplay, windows)
    }

    private func bulkLayoutNeverAutoTileWindows(from windows: [WindowState]) -> [WindowState] {
        windows.filter { isNeverAutoTileEnabled(for: $0.app) }
    }

    private func bulkLayoutTilingEligibleWindows(from windows: [WindowState]) -> [WindowState] {
        windows.filter { !isNeverAutoTileEnabled(for: $0.app) }
    }

    func applyGridFrames(
        to windows: [WindowState],
        display: DisplayState?
    ) async -> (updated: Int, failed: Int) {
        guard !windows.isEmpty else { return (0, 0) }

        let grid = recentWindowGridDimensions(windowCount: windows.count, display: display)
        let cells = RecentWindowGridPlanner.placements(
            windowCount: windows.count,
            rows: grid.rows,
            cols: grid.cols
        )
        let placements = zip(windows, cells).compactMap { window, cell in
            recentWindowGridFrame(placement: cell, rows: grid.rows, cols: grid.cols, display: display).map { (window, $0) }
        }
        let result = await placeWindows(placements)
        return (result.updated, result.failed + windows.count - placements.count)
    }

    private func recentWindowGridDimensions(windowCount count: Int, display: DisplayState?) -> (rows: Int, cols: Int) {
        let aspectRatio = recentWindowGridAspectRatio(display: display)
        return RecentWindowGridPlanner.dimensions(windowCount: count, displayAspectRatio: aspectRatio)
    }

    func recentWindowGridAspectRatio(display: DisplayState?) -> Double {
        guard let display, display.frameH > 1 else { return 1.6 }
        let placement = placementFrame(for: display)
        guard placement.height > 1 else { return 1.6 }
        return max(placement.width / placement.height, 0.5)
    }

    private func recentWindowGridFrame(
        placement: RecentWindowGridPlacement,
        rows: Int,
        cols: Int,
        display: DisplayState?
    ) -> CGRect? {
        guard let display else { return nil }
        let bounds = recentWindowGridUsableFrame(for: display)
        return placement.windowFrame(in: bounds, rows: rows, cols: cols, gap: floatingGridGap)
    }

    /// Where a layout may put windows: the display without its menu bar and Dock, inside the Work Area.
    func recentWindowGridUsableFrame(for display: DisplayState) -> CGRect {
        let displayFrame = workAreaDisplayFrame(for: display)
        var usableFrame = displayFrame
        for limit in [workAreaVisibleFrame(for: display), resolvedWorkArea(for: display)].compactMap({ $0 })
        where !usableFrame.intersection(limit).isEmpty {
            usableFrame = usableFrame.intersection(limit)
        }

        // AX window placement is clamped by macOS near the top of every display. If
        // we request the raw display top, macOS moves the top row down but preserves
        // the requested height, which makes it overlap the row below.
        let minimumTopInset = 30.0
        let currentTopInset = usableFrame.minY - displayFrame.minY
        if currentTopInset < minimumTopInset {
            let insetDelta = min(minimumTopInset - currentTopInset, max(0, usableFrame.height - 80))
            usableFrame.origin.y += insetDelta
            usableFrame.size.height -= insetDelta
        }
        return usableFrame
    }

    private func finishVisibleWindowsLayoutOperation(
        _ operation: DesktopArrangement,
        totalVisibleCount: Int,
        updatedCount: Int,
        ruleExceptionCount: Int,
        limitedCount: Int,
        failedCount: Int
    ) async {
        let actionMessage: String
        switch operation {
        case .floatAll:
            actionMessage = updatedCount == 0
                ? "All visible windows are already floating."
                : "Set \(updatedCount) visible window(s) to floating."
        case .tileAll:
            actionMessage = updatedCount == 0
                ? "No eligible windows were tiled on this desktop."
                : "Tiled eligible windows on this desktop."
        case .gridFloating:
            actionMessage = updatedCount == 0
                ? "No windows on this desktop could be placed."
                : "Packed \(totalVisibleCount - limitedCount) controllable window(s) into a floating grid."
        case .rebuildTileLayout:
            actionMessage = updatedCount == 0
                ? "No eligible windows were retiled on this desktop."
                : "Retiled eligible windows into a balanced tiled layout."
        }

        var issues: [String] = []
        if ruleExceptionCount > 0 {
            issues.append("Skipped \(ruleExceptionCount) Never Auto-Tile window(s).")
        }
        if limitedCount > 0 {
            issues.append("Skipped \(limitedCount) limited window(s).")
        }
        if failedCount > 0 {
            issues.append("\(failedCount) window(s) could not be updated.")
        }

        self.lastActionMessage = actionMessage
        self.lastErrorMessage = issues.isEmpty ? nil : issues.joined(separator: " ")
        if updatedCount == 0, Self.notesFailures { showWhyNothingHappened(([actionMessage] + issues).joined(separator: " ")) }
    }
}
