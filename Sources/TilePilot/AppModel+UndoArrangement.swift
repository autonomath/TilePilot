import AppKit

/// Undo and Redo for whatever arranges a whole desktop.
@MainActor
extension AppModel {
    static let undoArrangementFeatureID: FeatureControlID = "screen.undo-arrangement"
    static let redoArrangementFeatureID: FeatureControlID = "screen.redo-arrangement"

    /// Enough to try several layouts and still get back to where it began.
    private static let undoLimit = 20

    /// Runs something that arranges a desktop and remembers how that was before.
    @discardableResult
    func undoably<Output>(_ name: String, desktop index: Int?, _ arrange: () async -> Output) async -> Output {
        await endSoloWindow()
        await tilingSettles()
        var before: WindowArrangement?
        if let index {
            // What it covers is about to move, too.
            backdrop.end(onDesktop: index)
            await endZoom(spaceIndex: index)
            if let state = await windowsNow() { before = await arrangement(name, desktop: index, in: state) }
        }
        let output = await arrange()
        guard var before, let state = await windowsNow() else { return output }
        before.noteFetched(state)
        if let desktop = state.spaces.first(where: { $0.macOSID == before.desktop }), !before.matches(state, surroundings: surroundings(of: desktop)) {
            arrangementsToUndo = Array((arrangementsToUndo + [before]).suffix(Self.undoLimit))
            arrangementsToRedo = []
        }
        return output
    }

    func undoArrangement() { arrange("Undo", everyTime: true) { await self.goBack(redoing: false) } }

    func redoArrangement() { arrange("Redo", everyTime: true) { await self.goBack(redoing: true) } }

    /// What Undo or Redo acts on next: the latest arrangement among the desktops in view.
    func nextArrangement(redoing: Bool) -> WindowArrangement? {
        guard let desktops = WindowServer.desktops() else { return nil }
        return (redoing ? arrangementsToRedo : arrangementsToUndo).last { arrangement in
            guard let desktop = desktops.spaces.first(where: { $0.id == arrangement.desktop && $0.isVisible }) else { return false }
            return desktops.displays.first { $0.index == desktop.displayIndex }?.frame == arrangement.display
        }
    }

    private func goBack(redoing: Bool) async {
        // Not every arrangement waits in this queue. None of those that don't may wait for it.
        _ = await windowCommandTask?.value
        await workSetActivationTask?.value
        await endSoloWindow()
        if let windowControlDisabledReason {
            lastErrorMessage = windowControlDisabledReason
            lastActionMessage = nil
            return
        }
        while let arrangement = nextArrangement(redoing: redoing) {
            // Without it, there would be no tiles to go back to. It says itself why it didn't start.
            if isTiledLayout(arrangement.layout) { guard await startYabai() else { return } }
            if let index = WindowServer.desktops()?.spaces.first(where: { $0.id == arrangement.desktop })?.index { await endZoom(spaceIndex: index) }
            guard let state = await windowsNow(), let desktop = state.spaces.first(where: { $0.macOSID == arrangement.desktop }) else {
                lastErrorMessage = "TilePilot can’t tell where the windows are right now. Try again in a moment."
                lastActionMessage = nil
                return
            }
            if redoing { arrangementsToRedo.removeAll { $0 == arrangement } } else { arrangementsToUndo.removeAll { $0 == arrangement } }
            // Someone who put the windows back by hand means the arrangement before.
            if arrangement.matches(state, surroundings: surroundings(of: desktop)) { continue }

            backdrop.end(onDesktop: desktop.index)
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Undo")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            if var now = await self.arrangement(arrangement.name, desktop: desktop.index, in: state) {
                now.fetched = arrangement.fetched
                if redoing { arrangementsToUndo.append(now) } else { arrangementsToRedo.append(now) }
            }
            let failed = await putBack(arrangement, on: desktop, from: state)
            await refreshLiveState()
            lastActionMessage = redoing ? "Did \(arrangement.name) again." : "Undid \(arrangement.name)."
            lastErrorMessage = failed > 0 ? "\(failed) window(s) could not be put back." : nil
            return
        }
        lastErrorMessage = redoing ? "There’s nothing to redo here." : "There’s nothing to undo here."
        lastActionMessage = nil
    }

    /// Returns how many windows didn't go back.
    private func putBack(_ arrangement: WindowArrangement, on desktop: SpaceState, from state: LiveStateService.State) async -> Int {
        let windows = arrangement.windows(in: state)
        let belongHere = windows.filter { $0.was.desktop == arrangement.desktop && !$0.was.isMinimized }
        let scope = WorkSetScopeKey(displayID: desktop.displayId, spaceIndex: desktop.index)
        let surroundings = arrangement.surroundings
        var failed = 0
        func count(_ result: CommandResult) { if !logged(result) { failed += 1 } }

        // The keyboard stays where it is, unless its window goes elsewhere or behind a backdrop.
        var focused = state.windows.first(where: \.focused)
        let outOfReach = Set(windows.map(\.now.id)).subtracting(belongHere.map(\.now.id)).union(arrangement.behindBackdrop)
        let keyboardIsFree = focused.map { outOfReach.contains($0.id) } ?? false
        if keyboardIsFree {
            focused = belongHere.map(\.now).first { !outOfReach.contains($0.id) }
                ?? state.windows.filter { $0.space == desktop.index && $0.hasWindowServerMatch && !outOfReach.contains($0.id) }
                .min { ($0.windowServerOrderIndex ?? .max) < ($1.windowServerOrderIndex ?? .max) }
        }

        // A backdrop would cover the windows on their way.
        if workSetBackdropPresentations[scope] != nil { workSetBackdropPresentations[scope] = nil }
        if recentWindowTilerBackdropPresentations[scope] != nil { recentWindowTilerBackdropPresentations[scope] = nil }
        if activeWorkSetID(for: scope) != surroundings.workSetID {
            setActiveWorkSetID(surroundings.workSetID.flatMap { workSet(withID: $0)?.id }, for: scope)
        }
        savedDesktopLayoutBeforeTiledWorkSetByScope[scope] = surroundings.borrowedLayout

        // To get a tile, a window has to be here and in view.
        for (_, now) in belongHere where now.isMinimized {
            count(await WindowControl.setMinimized(false, windowID: now.id, pid: now.pid))
        }
        for (_, now) in belongHere where now.space != desktop.index {
            count(await WindowControl.send(windowID: now.id, toDesktop: desktop.index))
        }
        /// Returns the windows that had a tile at home. This desktop has to float by then, because yabai pulls
        /// its tiles back when something else moves them. And the keyboard has to stay, because yabai tiles
        /// where that is.
        func sendHome() async -> [Int] {
            var tiledAtHome: [Int] = []
            var someLeft = false
            for (was, now) in windows where was.desktop != arrangement.desktop {
                guard let home = state.spaces.first(where: { $0.macOSID == was.desktop }), home.index != now.space else { continue }
                let sent = await WindowControl.send(windowID: now.id, toDesktop: home.index)
                count(sent)
                guard sent.isSuccess else { continue }
                someLeft = true
                if was.isTiled { tiledAtHome.append(now.id) }
            }
            guard someLeft, RunningYabai.isRunning else { return tiledAtHome }
            if let stays = belongHere.map(\.now).first(where: { !outOfReach.contains($0.id) }) {
                logged(await WindowControl.focus(windowID: stays.id, pid: stays.pid))
            } else if let display = WindowServer.desktops()?.displays.first(where: { $0.index == desktop.displayId }) {
                _ = WindowServer.focusEmptyDesktop(on: display)
            }
            return tiledAtHome
        }
        let remember = surroundings.borrowedLayout == nil
        if isTiledLayout(arrangement.layout) {
            failed += await restoreTiles(
                of: arrangement, present: Set(belongHere.map(\.now.id)), known: Set(windows.map(\.was.id)),
                on: desktop, remember: remember, sendHome: sendHome
            )
        } else {
            if isTiledLayout(desktop.layout), !(await setDesktopLayout("float", spaceIndex: desktop.index, remember: remember)) { failed += 1 }
            await letTileLater(await sendHome())
        }
        // yabai has placed the tiles. A window from a display that is gone can't go back to where that was.
        failed += await placeWindows(windows.filter { was, now in
            !(was.isTiled && was.desktop == arrangement.desktop) && state.displays.contains { workAreaDisplayFrame(for: $0).intersects(was.frame) }
                && !WindowControl.isClose(CGRect(x: now.frameX, y: now.frameY, width: now.frameW, height: now.frameH), was.frame, tolerance: 1)
        }.map { ($0.now, $0.was.frame) }).failed
        for (was, now) in windows where was.isMinimized && !now.isMinimized {
            count(await WindowControl.setMinimized(true, windowID: now.id, pid: now.pid))
        }

        // Windows that went home landed in front of those that stayed there.
        let moved = Set(windows.map(\.now.id))
        for home in state.spaces where home.visible && home.macOSID != arrangement.desktop && !isTiledLayout(home.layout) {
            guard windows.contains(where: { $0.was.desktop == home.macOSID && !$0.was.isMinimized }) else { continue }
            await restack(arrangement.windows.filter { $0.desktop == home.macOSID && !$0.isMinimized }.compactMap { was in
                state.windows.first { $0.id == was.id && (moved.contains($0.id) || $0.space == home.index && !$0.isMinimized && !$0.isHidden) }
            }, focused: nil)
        }

        // Tiles cover each other only when they are stacked.
        let corners = Set(belongHere.map { [$0.was.frame.minX.rounded(), $0.was.frame.minY.rounded()] })
        if belongHere.contains(where: { !$0.was.isTiled }) || corners.count < belongHere.count {
            await restack(belongHere.map(\.now), focused: focused)
        }
        await showBackdrops(of: arrangement, on: desktop, inFront: belongHere.map(\.now).filter { !outOfReach.contains($0.id) }, from: state)
        if let focused {
            logged(await WindowControl.focus(windowID: focused.id, pid: focused.pid))
            // A slow app may come forward only now, after it was asked to for a moment.
            try? await Task.sleep(for: .milliseconds(200))
            if WindowServer.frontmostPID().map(Int.init) != focused.pid { logged(await WindowControl.focus(windowID: focused.id, pid: focused.pid)) }
        } else if keyboardIsFree, let display = WindowServer.desktops()?.displays.first(where: { $0.index == desktop.displayId }) {
            // Otherwise typing would go on in the window that just left.
            _ = WindowServer.focusEmptyDesktop(on: display)
        }
        return failed
    }

    /// Puts windows in front of each other in this order, front to back. The one in use stays in front.
    private func restack(_ windows: [WindowState], focused: WindowState?) async {
        var wanted = windows
        if let turn = wanted.firstIndex(where: { $0.id == focused?.id }) { wanted.insert(wanted.remove(at: turn), at: 0) }
        let ids = wanted.map(\.id)
        func isStacked() -> Bool {
            guard let desktops = WindowServer.desktops() else { return true }
            return WindowServer.windows(on: desktops).filter { $0.orderIndex != nil && ids.contains($0.id) }.map(\.id) == ids
        }
        guard !isStacked() else { return }
        for window in wanted.reversed() { logged(await WindowControl.raise(windowID: window.id, pid: window.pid)) }
        // Some apps raise a window no further than the app in front. Focus takes it all the way. An app
        // that is slow to come forward puts its window in front of the next ones, so look again.
        for _ in 0..<3 {
            guard !isStacked() else { return }
            for window in wanted.reversed() {
                // TilePilot's own windows need no focus for that, and it would come late.
                logged(window.pid == Int(getpid())
                    ? await WindowControl.raise(windowID: window.id, pid: window.pid)
                    : await WindowControl.focus(windowID: window.id, pid: window.pid, waits: false))
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Shows the backdrops again, in front of the windows that were behind them.
    private func showBackdrops(
        of arrangement: WindowArrangement, on desktop: SpaceState, inFront windows: [WindowState], from state: LiveStateService.State
    ) async {
        let surroundings = arrangement.surroundings
        let scope = WorkSetScopeKey(displayID: desktop.displayId, spaceIndex: desktop.index)
        guard let display = state.displays.first(where: { $0.id == desktop.displayId }) else { return }
        let anchor = arrangement.behindBackdrop.lazy.compactMap { id in
            state.windows.first { $0.id == id && $0.space == desktop.index && $0.hasWindowServerMatch }
        }.first
        if surroundings.workSetBackdrop != nil, let workSet = surroundings.workSetID.flatMap(workSet(withID:)), workSet.backdropEnabled {
            workSetBackdropPresentations[scope] = .init(workSetID: workSet.id, display: display, color: workSet.backdropColor, anchorWindow: anchor)
        }
        if let color = surroundings.pickerBackdrop {
            recentWindowTilerBackdropPresentations[scope] = .init(workSetID: UUID(), display: display, color: color, anchorWindow: anchor)
        }
        // With no window behind it, it went to the very front.
        guard anchor == nil, workSetBackdropPresentations[scope] != nil || recentWindowTilerBackdropPresentations[scope] != nil else { return }
        for window in windows.reversed() { logged(await WindowControl.focus(windowID: window.id, pid: window.pid, waits: false)) }
    }

    private func arrangement(_ name: String, desktop index: Int, in state: LiveStateService.State) async -> WindowArrangement? {
        guard let desktop = state.spaces.first(where: { $0.index == index }) else { return nil }
        // While yabai starts, everything seems to float, and Undo would turn off tiling for good.
        if !isTiledLayout(desktop.layout) {
            guard desktopTilingPreferencesBySpaceIndex[index] != true else { return nil }
            if RunningYabai.processExists { guard await yabaiIsReadyToTile() else { return nil } }
        }
        let scope = WorkSetScopeKey(displayID: desktop.displayId, spaceIndex: desktop.index)
        var behind: [Int] = []
        if let backdrop = backdropWindowNumbers[scope] {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let numbers = list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }
            let here = Set(state.windows.filter { $0.space == index }.map(\.id))
            behind = numbers.firstIndex(of: backdrop).map { numbers[($0 + 1)...].filter(here.contains) } ?? []
        }
        return WindowArrangement(
            name, desktop: index, in: state, surroundings: surroundings(of: desktop), behindBackdrop: behind,
            tileRoom: isTiledLayout(desktop.layout) ? await tileRoom(on: desktop, in: state) : nil
        )
    }

    private func surroundings(of desktop: SpaceState) -> WindowArrangement.Surroundings {
        let scope = WorkSetScopeKey(displayID: desktop.displayId, spaceIndex: desktop.index)
        return .init(
            workSetID: activeWorkSetID(for: scope),
            workSetBackdrop: workSetBackdropPresentations[scope]?.color,
            pickerBackdrop: recentWindowTilerBackdropPresentations[scope]?.color,
            borrowedLayout: savedDesktopLayoutBeforeTiledWorkSetByScope[scope]
        )
    }

    /// Straight from macOS, so a window that was dragged just now is where it was dropped. Nil also while
    /// yabai doesn't say what is tiled.
    private func windowsNow() async -> LiveStateService.State? {
        let yabaiRuns = RunningYabai.isRunning
        guard let state = await liveStateService.pollLiveState(includingTiling: yabaiRuns).state else { return nil }
        return state.tilingIsLive || !yabaiRuns ? state : nil
    }
}
