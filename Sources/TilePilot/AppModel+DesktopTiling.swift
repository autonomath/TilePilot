import Foundation

struct RuntimeLayoutWindow: Decodable {
    struct Frame: Decodable {
        let x: Double
        let y: Double
    }

    let id: Int
    let frame: Frame
    let isFloating: Bool
    let isMinimized: Bool
    let isHidden: Bool
    let hasFocus: Bool
    /// yabai's name for how it is zoomed, if it is.
    let zoom: String?
    /// Empty or "none" for a window without a tile, and for one that has the desktop to itself.
    let splitType: String

    var hasNeighborTile: Bool { !splitType.isEmpty && splitType != "none" }
    var frameX: Double { frame.x }
    var frameY: Double { frame.y }

    private enum CodingKeys: String, CodingKey {
        case id
        case frame
        case isFloating = "is-floating"
        case isMinimized = "is-minimized"
        case isHidden = "is-hidden"
        case hasFocus = "has-focus"
        case hasFullscreenZoom = "has-fullscreen-zoom"
        case hasParentZoom = "has-parent-zoom"
        case splitType = "split-type"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        frame = try container.decode(Frame.self, forKey: .frame)
        isFloating = try container.decodeIfPresent(Bool.self, forKey: .isFloating) ?? false
        isMinimized = try container.decodeIfPresent(Bool.self, forKey: .isMinimized) ?? false
        isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        hasFocus = try container.decodeIfPresent(Bool.self, forKey: .hasFocus) ?? false
        zoom = try container.decodeIfPresent(Bool.self, forKey: .hasFullscreenZoom) == true ? "zoom-fullscreen"
            : try container.decodeIfPresent(Bool.self, forKey: .hasParentZoom) == true ? "zoom-parent" : nil
        splitType = try container.decodeIfPresent(String.self, forKey: .splitType) ?? ""
    }
}

@MainActor
extension AppModel {
    /// The menu labels the switch with the desktop number. Only trust the layout for
    /// that same macOS Space, including when display changes have renumbered desktops.
    func menuTilingState(for desktop: WindowServer.Space?) -> Bool? {
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, snapshot.source == .live,
              desktopLayoutChangeCount.isMultiple(of: 2), yabaiStartTask == nil,
              !isApplyingPersistedDesktopTilingPreferences else { return nil }
        if let pid = RunningYabai.pid {
            guard snapshot.tilingIsLive, !RunningYabai.isReadingConfig(pid: pid) else { return nil }
        } else if RunningYabai.processExists || snapshot.tilingIsLive {
            return nil
        }
        return menuTilingState(for: desktop, in: snapshot.spaces)
    }

    func menuTilingState(for desktop: WindowServer.Space?, in spaces: [SpaceState]) -> Bool? {
        guard let desktop, desktop.isVisible, !desktop.isFullScreen,
              let space = spaces.first(where: { $0.index == desktop.index && $0.macOSID == desktop.id }),
              space.visible, space.isFullScreen != true else { return nil }
        return tilingEnabled(forSpaceLayout: space.layout)
    }

    /// Switches tiling for the desktop with the keyboard. A menu passes the desktop and state it showed:
    /// an outside tool may have changed either while it was open, and then nothing happens.
    func toggleTiling(shown: (desktop: WindowServer.Space, isOn: Bool)? = nil) {
        Self.$notesFailures.withValue(true) {
            Task {
                if shown == nil { await refreshLiveState() }
                let running = RunningYabai.isRunning
                guard let state = await liveStateService.pollLiveState(includingTiling: running).state,
                      state.tilingIsLive || !running,
                      let desktops = WindowServer.desktops(),
                      let current = await desktopWithKeyboard(in: desktops),
                      let isOn = menuTilingState(for: current, in: state.spaces),
                      menuTilingState(for: current) == isOn,
                      shown == nil || shown?.desktop.id == current.id && shown?.desktop.index == current.index && shown?.isOn == isOn else {
                    reportFailure(shown == nil
                        ? "Tiling can’t be switched on this desktop right now."
                        : "The desktop or layout changed. Open the menu again to check tiling.")
                    return
                }
                setDesktopTilingEnabled(spaceIndex: current.index, enabled: !isOn)
            }
        }
    }

    func desktopTilingEnabled(spaceIndex: Int) -> Bool? {
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, snapshot.source == .live else { return nil }
        let layout = snapshot.spaces.first(where: { $0.index == spaceIndex })?.layout
        return tilingEnabled(forSpaceLayout: layout)
    }

    func tilingEnabled(forSpaceLayout layout: String?) -> Bool? {
        guard let layout = layout?.lowercased() else { return nil }
        if layout == "float" { return false }
        if layout == "bsp" || layout == "stack" { return true }
        return nil
    }

    func desktopTilingDisabledReason(spaceIndex: Int) -> String? {
        if let tilingDisabledReason { return tilingDisabledReason }
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, snapshot.source == .live else {
            return "Desktop layout data is unavailable right now."
        }
        guard snapshot.spaces.contains(where: { $0.index == spaceIndex }) else {
            return "Desktop \(spaceIndex) is not currently available."
        }
        return nil
    }

    func persistDesktopTilingPreferences() {
        let raw = Dictionary(
            uniqueKeysWithValues: desktopTilingPreferencesBySpaceIndex.map { (String($0.key), $0.value) }
        )
        UserDefaults.standard.set(raw, forKey: AppModel.desktopTilingPreferencesDefaultsKey)
    }

    func applyPersistedDesktopTilingPreferencesIfNeeded(using snapshot: LiveStateSnapshot) async {
        guard !desktopTilingPreferencesBySpaceIndex.isEmpty else { return }
        guard snapshot.tilingIsLive else { return }
        guard !isApplyingPersistedDesktopTilingPreferences else { return }

        // A tiled Work Set has its desktop on loan and gives the layout back itself.
        let loanedDesktops = Set(savedDesktopLayoutBeforeTiledWorkSetByScope.keys.map(\.spaceIndex))
        let mismatches = snapshot.spaces.compactMap { space -> (spaceIndex: Int, enabled: Bool, currentLayout: String)? in
            guard !loanedDesktops.contains(space.index), space.index != desktopBeingTiled,
                  let desired = desktopTilingPreferencesBySpaceIndex[space.index],
                  let layout = space.layout?.lowercased() else { return nil }
            let current: Bool?
            if layout == "float" {
                current = false
            } else if layout == "bsp" || layout == "stack" {
                current = true
            } else {
                current = nil
            }
            guard current != nil, current != desired else { return nil }
            return (space.index, desired, layout)
        }
        guard !mismatches.isEmpty else {
            lastDesktopTilingPreferenceApplySignature = nil
            return
        }

        let signature = mismatches
            .map { "\($0.spaceIndex)=\($0.enabled ? "on" : "off") from \($0.currentLayout)" }
            .sorted()
            .joined(separator: "|")
        let now = Date()
        if signature == lastDesktopTilingPreferenceApplySignature,
           let lastAttempt = lastDesktopTilingPreferenceApplyAttemptAt,
           now.timeIntervalSince(lastAttempt) < 10 {
            return
        }
        lastDesktopTilingPreferenceApplySignature = signature
        lastDesktopTilingPreferenceApplyAttemptAt = now

        isApplyingPersistedDesktopTilingPreferences = true
        defer { isApplyingPersistedDesktopTilingPreferences = false }

        for mismatch in mismatches {
            let targetLayout = mismatch.enabled ? "bsp" : "float"
            let result = await doctorService.runSupportCommand(
                yabaiCommand(["-m", "space", String(mismatch.spaceIndex), "--layout", targetLayout], timeout: 1.5)
            )
            appendCommandLog(from: result)
        }
    }

    func setDesktopTilingEnabled(spaceIndex: Int, enabled: Bool) {
        if let reason = desktopTilingDisabledReason(spaceIndex: spaceIndex) {
            lastErrorMessage = reason
            lastActionMessage = nil
            return
        }
        if let current = desktopTilingEnabled(spaceIndex: spaceIndex), current == enabled {
            desktopTilingPreferencesBySpaceIndex[spaceIndex] = enabled
            persistDesktopTilingPreferences()
            lastActionMessage = enabled ? "Desktop \(spaceIndex) tiling is already on." : "Desktop \(spaceIndex) tiling is already off."
            lastErrorMessage = nil
            return
        }

        let name = enabled ? "Desktop Tiling On" : "Desktop Tiling Off"
        arrange(name, everyTime: true) {
            guard await self.undoably(name, desktop: spaceIndex, {
                await self.setDesktopLayout(enabled ? "bsp" : "float", spaceIndex: spaceIndex)
            }) else { return }
            self.lastActionMessage = enabled ? "Desktop \(spaceIndex) tiling enabled." : "Desktop \(spaceIndex) tiling disabled."
            self.lastErrorMessage = nil
            await self.refreshLiveState()
            await self.refreshDoctor()
        }
    }

    func setAllDesktopTilingEnabled(enabled: Bool) {
        if enabled, let tilingDisabledReason {
            lastErrorMessage = tilingDisabledReason
            lastActionMessage = nil
            return
        }
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, snapshot.source == .live else {
            lastErrorMessage = "Desktop layout data is unavailable right now."
            lastActionMessage = nil
            return
        }
        // A full-screen app has a desktop to itself, with nothing to tile.
        let fullScreenDesktops = Set(snapshot.windows.filter(\.isNativeFullscreen).map(\.space))
        let targetSpaces = snapshot.spaces.map(\.index).filter { !fullScreenDesktops.contains($0) }.sorted()
        guard !targetSpaces.isEmpty else {
            lastErrorMessage = "No desktops available."
            lastActionMessage = nil
            return
        }

        let name = enabled ? "Desktop Tiling On" : "Desktop Tiling Off"
        arrange(name, everyTime: true) {
            if enabled {
                guard await self.startYabai() else { return }
            }
            var successCount = 0
            for spaceIndex in targetSpaces {
                let changed = await self.undoably(name, desktop: spaceIndex) {
                    await self.setDesktopLayout(enabled ? "bsp" : "float", spaceIndex: spaceIndex)
                }
                if changed { successCount += 1 }
            }
            if successCount == targetSpaces.count {
                self.lastActionMessage = enabled ? "Enabled tiling on all desktops." : "Disabled tiling on all desktops."
                self.lastErrorMessage = nil
            } else {
                self.lastActionMessage = enabled
                    ? "Enabled tiling on \(successCount)/\(targetSpaces.count) desktops."
                    : "Disabled tiling on \(successCount)/\(targetSpaces.count) desktops."
                self.lastErrorMessage = "Some desktops could not be updated."
            }
            await self.refreshLiveState()
            await self.refreshDoctor()
        }
    }

    func toggleWindowFloating(windowID: Int, bringToFrontOnFloat: Bool = false) {
        guard let window = runtimeControllableWindow(windowID: windowID) else { return }
        setWindowFloating(windowID: windowID, shouldFloat: !window.floating, bringToFrontOnFloat: bringToFrontOnFloat)
    }

    func setWindowFloating(windowID: Int, shouldFloat: Bool, bringToFrontOnFloat: Bool = false) {
        guard let window = runtimeControllableWindow(windowID: windowID) else { return }
        if window.floating == shouldFloat {
            lastActionMessage = shouldFloat ? "\(window.app) is already floating." : "\(window.app) is already tiled."
            lastErrorMessage = nil
            return
        }
        guard shouldFloat || desktopTilingEnabled(spaceIndex: window.space) == true else {
            lastErrorMessage = "Tiling is off on Desktop \(window.space). Turn it on to tile windows there."
            lastActionMessage = nil
            return
        }

        Task { [weak self] in
            guard let self else { return }
            let toggle = await self.doctorService.runSupportCommand(
                yabaiCommand(["-m", "window", String(windowID), "--toggle", "float"], timeout: 1.5)
            )
            self.appendCommandLog(from: toggle)

            let toggled: Bool
            if toggle.isSuccess {
                toggled = true
            } else if window.supportsFocusedFloatToggleFallback {
                toggled = await self.setWindowFloatingUsingFocusedFallback(
                    window: window
                )
            } else {
                self.lastErrorMessage = shouldFloat ? "Failed to set window to floating." : "Failed to set window to tiled."
                self.lastActionMessage = nil
                return
            }

            guard toggled else {
                self.lastErrorMessage = shouldFloat ? "Failed to set window to floating." : "Failed to set window to tiled."
                self.lastActionMessage = nil
                return
            }

            let foregroundPolicyEnabled = self.appForegroundPolicy(for: window.app) == .keepFrontWhenFloating
            if shouldFloat && (bringToFrontOnFloat || self.raiseOnFloatToggleEnabled || foregroundPolicyEnabled) {
                let shouldAllowFocusFallback = bringToFrontOnFloat || self.raiseOnFloatToggleEnabled
                _ = await self.raiseWindowOnly(
                    windowID: windowID,
                    targetSpace: window.space,
                    bypassCooldown: true,
                    allowFocusFallback: shouldAllowFocusFallback
                )
            }
            if shouldFloat && foregroundPolicyEnabled {
                await self.bringFloatingWindowsToFrontCurrentDesktop(
                    flaggedOnly: true,
                    reason: .floatToggle,
                    bypassCooldown: false
                )
            }

            self.lastActionMessage = shouldFloat ? "Window set to floating." : "Window set to tiled."
            self.lastErrorMessage = nil
            await self.refreshLiveState()
        }
    }

    private func setWindowFloatingUsingFocusedFallback(window: WindowState) async -> Bool {
        if let currentSpace = activeDesktopIndex, currentSpace != window.space {
            let switched = await focusDesktopInternal(
                index: window.space,
                updateMessages: false,
                megamapCapturePolicy: .incremental
            )
            guard switched else { return false }
            try? await Task.sleep(for: .milliseconds(180))
        }

        let focused = await focusWindowWithRestore(windowID: window.id, knownWindow: window)
        guard focused else { return false }

        let toggleFocused = await doctorService.runSupportCommand(
            yabaiCommand(["-m", "window", "--toggle", "float"], timeout: 1.5)
        )
        appendCommandLog(from: toggleFocused)
        guard toggleFocused.isSuccess else { return false }

        return true
    }

    func setFloatingStateForWindows(_ windows: [WindowState], shouldFloat: Bool) async -> (updated: Int, failed: Int) {
        var updated = 0
        var failed = 0

        for window in windows {
            guard !Task.isCancelled else { break }
            let toggled = await setWindowFloatingSilently(window: window, shouldFloat: shouldFloat)
            if toggled {
                updated += 1
            } else {
                failed += 1
            }
        }

        return (updated, failed)
    }

    /// Tiles windows from scratch, all about the same size, in the reading order they have now or,
    /// with `keepsOrder`, the one given. Windows that `floating` picks float.
    func rebuildBalancedTileLayout(
        spaceIndex: Int,
        windows: [WindowState],
        keepsOrder: Bool = false,
        rememberLayout: Bool = true,
        floating: (RuntimeLayoutWindow) -> Bool
    ) async -> (updated: Int, failed: Int) {
        // yabai has no hold of TilePilot's own windows.
        var packable = windows.filter { $0.isRuntimeManageable && $0.pid != Int(getpid()) }
        guard !packable.isEmpty else { return (0, 0) }
        await tilingSettles()
        desktopBeingTiled = spaceIndex
        defer { desktopBeingTiled = nil }

        // yabai tiles windows on the desktop with the keyboard, whichever they are on.
        guard await startYabai(),
              await focusDesktopInternal(index: spaceIndex, updateMessages: false, megamapCapturePolicy: .none) else {
            return (0, packable.count)
        }
        // Whenever a window leaves or joins, yabai resizes the ones around it, and every app takes a
        // moment to follow. With tiling off, it only notes which windows float and moves nothing.
        guard let before = await windowsReadyToTile(Set(packable.map(\.id)), spaceIndex: spaceIndex),
              await runBestEffortYabaiCommand(["-m", "space", String(spaceIndex), "--layout", "float"], timeout: 1.5, log: true) else {
            return (0, packable.count)
        }
        // The last snapshot may be from before the windows were moved.
        let frames = Dictionary(before.map { ($0.id, CGPoint(x: $0.frameX, y: $0.frameY)) }) { one, _ in one }
        if !keepsOrder {
            packable.sort { lhs, rhs in
                let one = frames[lhs.id] ?? CGPoint(x: lhs.frameX, y: lhs.frameY)
                let other = frames[rhs.id] ?? CGPoint(x: rhs.frameX, y: rhs.frameY)
                if abs(one.y - other.y) > 8 { return one.y < other.y }
                if abs(one.x - other.x) > 8 { return one.x < other.x }
                return lhs.id < rhs.id
            }
        }
        let packableIDs = Set(packable.map(\.id))
        for window in before where !window.isFloating && (packableIDs.contains(window.id) || floating(window)) {
            await toggleFloating(windowID: window.id)
        }
        guard await setDesktopLayout("bsp", spaceIndex: spaceIndex, remember: rememberLayout) else { return (0, packable.count) }

        let area = tilingAreaSize(spaceIndex: spaceIndex)
        let joining = TileJoinOrder.joining(packable.map(\.id), focused: before.first(where: \.hasFocus)?.id, in: area)
        await borrowYabaiSettings([
            // Balancing after each window would move all the others every time.
            ("auto_balance", "off"),
            // These decide where a joining window goes.
            ("window_insertion_point", "focused"), ("window_placement", "second_child"),
        ])
        // yabai tiles a window on the desktop with the keyboard, so stop once that is another one.
        for windowID in joining where activeDesktopIndex == spaceIndex { await toggleFloating(windowID: windowID) }
        var joined = await tiledWindows(among: joining, spaceIndex: spaceIndex)
        if let first = joined, first.count < joining.count {
            // An app that was busy gets a second chance.
            let missed = Set(joining).subtracting(first)
            for window in packable where missed.contains(window.id) && activeDesktopIndex == spaceIndex {
                _ = await setWindowFloatingSilently(window: window, shouldFloat: false)
            }
            joined = first + (await tiledWindows(among: joining.filter(missed.contains), spaceIndex: spaceIndex) ?? [])
        }
        if let joined {
            let wanted = packable.map(\.id).filter(joined.contains)
            for (one, other) in TileJoinOrder.swaps(joined: joined, wanted: wanted, in: area) {
                await runBestEffortYabaiCommand(["-m", "window", String(one), "--swap", String(other)], timeout: 1.5, log: true)
            }
        }
        await returnYabaiSettings()
        await runBestEffortYabaiCommand(["-m", "space", String(spaceIndex), "--balance"], timeout: 1.5, log: true)
        // Without an answer, an app that hangs holds yabai up. It tiles the windows once it can.
        let count = joined?.count ?? packable.count
        return (count, packable.count - count)
    }

    /// Makes the tiles a desktop had, for the windows that are `present`. Of the rest, those in `known` float,
    /// and any that opened on a tiled desktop since then keep a tile. `sendHome` sends off those that belong
    /// elsewhere and returns the ones to tile there. Returns how many windows got no tile.
    func restoreTiles(
        of arrangement: WindowArrangement, present: Set<Int>, known: Set<Int>, on desktop: SpaceState, remember: Bool,
        sendHome: () async -> [Int]
    ) async -> Int {
        let tiles = arrangement.tiles.filter { present.contains($0.id) }
        var steps = tiles.reversed().map { TileTree.Step(window: $0.id, place: .anywhere) }
        if arrangement.layout != "stack" {
            // All of them tell how the tiles lay, also those of windows that are gone.
            let tree = TileTree(arrangement.tiles.map { ($0.id, $0.frame) }, room: arrangement.tileRoom)?.keeping(present)
            steps = tree?.steps ?? steps
        }
        await tilingSettles()
        desktopBeingTiled = desktop.index
        defer { desktopBeingTiled = nil }
        // As in rebuildBalancedTileLayout, nothing moves while tiling is off.
        guard await startYabai(),
              await focusDesktopInternal(index: desktop.index, updateMessages: false, megamapCapturePolicy: .none),
              let before = await windowsReadyToTile(Set(tiles.map(\.id)), spaceIndex: desktop.index),
              await runBestEffortYabaiCommand(["-m", "space", String(desktop.index), "--layout", "float"], timeout: 1.5, log: true) else {
            _ = await sendHome()
            return tiles.count
        }
        // Hidden and minimized windows tile once they show again, as they would have.
        let showing = before.filter { !$0.isFloating && !$0.isMinimized && !$0.isHidden }
        for window in showing { await toggleFloating(windowID: window.id) }
        await letTileLater(await sendHome())
        guard await setDesktopLayout(arrangement.layout, spaceIndex: desktop.index, remember: remember) else { return tiles.count }

        await borrowYabaiSettings([("auto_balance", "off")])
        for step in steps where activeDesktopIndex == desktop.index { await join(step) }
        if isTiledLayout(desktop.layout) {
            for window in showing where !known.contains(window.id) { await toggleFloating(windowID: window.id) }
        }
        await returnYabaiSettings()
        // Windows on the only tile have no neighbor to tell by.
        let isOneTile = steps.dropFirst().allSatisfy { if case .onTop = $0.place { true } else { false } }
        guard arrangement.layout != "stack", !isOneTile,
              let tiled = await tiledWindows(among: steps.map(\.window), spaceIndex: desktop.index) else { return 0 }
        return steps.count - tiled.count
    }

    /// Tiles a window in its place among those that are there.
    private func join(_ step: TileTree.Step) async {
        let window = String(step.window)
        func split(_ neighbor: Int, _ side: String, _ share: CGFloat) async {
            let insert = ["-m", "window", String(neighbor), "--insert", side]
            let isMarked = await runBestEffortYabaiCommand(insert, timeout: 1.5, log: true)
            let joined = await doctorService.runSupportCommand(
                yabaiCommand(["-m", "window", window, "--toggle", "float", "--ratio", String(format: "abs:%.4f", Double(share))], timeout: 1.5)
            )
            appendCommandLog(from: joined)
            // Asking for the same side again takes away the mark that yabai keeps for the next window. After
            // a timeout, yabai is still at it.
            if isMarked, !joined.isSuccess, joined.errorType != .timeout { await runBestEffortYabaiCommand(insert, timeout: 1.5, log: true) }
        }
        switch step.place {
        case .anywhere: await toggleFloating(windowID: step.window)
        case .onTop(let neighbor):
            await runBestEffortYabaiCommand(["-m", "window", String(neighbor), "--stack", window], timeout: 1.5, log: true)
        case .right(let neighbor, let share): await split(neighbor, "east", share)
        case .below(let neighbor, let share): await split(neighbor, "south", share)
        }
    }

    /// Lets windows of other desktops tile again. With the desktop in use floating, yabai only takes note,
    /// and tiles them once their own is in use.
    func letTileLater(_ windowIDs: [Int]) async {
        for id in windowIDs where await queryRuntimeWindow(windowID: id)?.isFloating == true { await toggleFloating(windowID: id) }
    }

    /// Where yabai tiles on a desktop, worked out as in display_bounds_constrained and view_update.
    func tileRoom(on desktop: SpaceState, in state: LiveStateService.State) async -> TileRoom? {
        guard let display = state.displays.first(where: { $0.id == desktop.displayId }), let visible = workAreaVisibleFrame(for: display) else { return nil }
        func setting(_ name: String, _ scope: [String] = ["--space", String(desktop.index)]) async -> String {
            let answer = await doctorService.runSupportCommand(yabaiCommand(["-m", "config"] + scope + [name], timeout: 1.0))
            return answer.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func points(_ name: String) async -> CGFloat { Double(await setting(name)).map { CGFloat($0) } ?? 0 }
        let (left, right) = (await points("left_padding"), await points("right_padding"))
        var (top, bottom) = (await points("top_padding"), await points("bottom_padding"))
        // Such as "all:32:0", for a bar of someone else's.
        let bar = await setting("external_bar", []).split(separator: ":")
        if bar.count == 3, bar[0] == "all" || bar[0] == "main" && display.frameX == 0 && display.frameY == 0 {
            top += Double(bar[1]).map { CGFloat($0) } ?? 0
            bottom += Double(bar[2]).map { CGFloat($0) } ?? 0
        }
        return TileRoom(
            area: CGRect(x: visible.minX + left, y: visible.minY + top, width: visible.width - left - right, height: visible.height - top - bottom),
            gap: await points("window_gap")
        )
    }

    /// A zoomed window covers the other tiles, and nobody could tell where its own is. Whatever arranges a
    /// desktop ends the zoom anyway.
    func endZoom(spaceIndex: Int) async {
        guard RunningYabai.isRunning, let zoomed = await queryRuntimeWindowsOnSpace(spaceIndex: spaceIndex)?.filter({ $0.zoom != nil }), !zoomed.isEmpty else { return }
        func frames() -> [CGRect?] { zoomed.map { Self.windowServerBounds(windowID: $0.id) } }
        let before = frames()
        for window in zoomed {
            // Windows stacked on one tile share its zoom, so the one before may have ended it.
            guard let zoom = await queryRuntimeWindow(windowID: window.id)?.zoom else { continue }
            await runBestEffortYabaiCommand(["-m", "window", String(window.id), "--toggle", zoom], timeout: 1.5, log: true)
        }
        // The apps take a moment to follow.
        var last = before
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(40))
            let now = frames()
            if now == last, now != before { break }
            last = now
        }
    }

    /// Waits while a desktop is being tiled, even when cancelled.
    func tilingSettles() async {
        while desktopBeingTiled != nil {
            await Task.detached(priority: .userInitiated) { try? await Task.sleep(for: .milliseconds(30)) }.value
        }
    }

    /// Those of these windows that have a tile, in the same order, or nil when yabai doesn't answer.
    private func tiledWindows(among windowIDs: [Int], spaceIndex: Int) async -> [Int]? {
        guard let now = await queryRuntimeWindowsOnSpace(spaceIndex: spaceIndex) else { return nil }
        let tiles = Set(now.filter(\.hasNeighborTile).map(\.id))
        // A window that has the desktop to itself has no neighbor to tell by.
        let alone = tiles.isEmpty ? now.first { windowIDs.contains($0.id) && !$0.isFloating }?.id : nil
        return windowIDs.filter { tiles.contains($0) || $0 == alone }
    }

    private func toggleFloating(windowID: Int) async {
        await runBestEffortYabaiCommand(["-m", "window", String(windowID), "--toggle", "float"], timeout: 1.5, log: true)
    }

    func tilingAreaSize(spaceIndex: Int) -> CGSize {
        let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        guard let space = snapshot?.spaces.first(where: { $0.index == spaceIndex }),
              let display = snapshot?.displays.first(where: { $0.id == space.displayId }) else {
            return CGSize(width: 16, height: 10)
        }
        return (resolvedWorkArea(for: display) ?? workAreaVisibleFrame(for: display) ?? workAreaDisplayFrame(for: display)).size
    }

    /// Changes yabai settings for a moment and remembers what they were.
    private func borrowYabaiSettings(_ settings: [(name: String, value: String)]) async {
        guard let yabai = RunningYabai.pid else { return }
        if borrowedYabaiSettings?.yabai != yabai { borrowedYabaiSettings = (yabai, [:]) }
        for (name, value) in settings {
            let result = await doctorService.runSupportCommand(yabaiCommand(["-m", "config", name], timeout: 1.0))
            let current = YabaiSetting.input(name, from: result.stdout)
            // An older yabai may not have the setting.
            guard result.isSuccess, !current.isEmpty, current != value else { continue }
            if borrowedYabaiSettings?.values[name] == nil { borrowedYabaiSettings?.values[name] = current }
            await runBestEffortYabaiCommand(["-m", "config", name, value], timeout: 1.0, log: false)
        }
    }

    /// Puts borrowed settings back. Those yabai doesn't take now get another try with the next look at
    /// the windows.
    func returnYabaiSettings() async {
        guard let borrowed = borrowedYabaiSettings else { return }
        // A new yabai has read its own settings.
        guard borrowed.yabai == RunningYabai.pid else {
            borrowedYabaiSettings = nil
            return
        }
        for (name, value) in borrowed.values
        where await runBestEffortYabaiCommand(["-m", "config", name, value], timeout: 1.0, log: false) {
            borrowedYabaiSettings?.values[name] = nil
        }
        if borrowedYabaiSettings?.values.isEmpty == true { borrowedYabaiSettings = nil }
    }

    private func setWindowFloatingSilently(window: WindowState, shouldFloat: Bool) async -> Bool {
        // Without yabai every window floats.
        guard RunningYabai.isRunning else { return shouldFloat }
        let answer = await doctorService.runSupportCommand(
            yabaiCommand(["-m", "query", "--windows", "--window", String(window.id)], timeout: 1.0)
        )
        // While yabai is held up, toggling could just as well undo what is right.
        guard answer.errorType != .timeout else { return false }
        if let current = Self.runtimeWindow(in: answer), current.isFloating == shouldFloat { return true }
        return await toggleWindowFloatingSilently(window: window)
    }

    private func toggleWindowFloatingSilently(window: WindowState) async -> Bool {
        let toggle = await doctorService.runSupportCommand(
            yabaiCommand(["-m", "window", String(window.id), "--toggle", "float"], timeout: 1.5)
        )
        appendCommandLog(from: toggle)

        if toggle.isSuccess {
            return true
        }

        if window.supportsFocusedFloatToggleFallback {
            return await setWindowFloatingUsingFocusedFallback(window: window)
        }

        return false
    }

    /// The windows of a desktop, once these are out of the Dock. yabai tiles one that was minimized only
    /// after its app has said that it is back.
    private func windowsReadyToTile(_ windowIDs: Set<Int>, spaceIndex: Int) async -> [RuntimeLayoutWindow]? {
        var windows = await queryRuntimeWindowsOnSpace(spaceIndex: spaceIndex)
        for _ in 0..<40 {
            guard windows?.contains(where: { windowIDs.contains($0.id) && $0.isMinimized }) == true else { break }
            try? await Task.sleep(for: .milliseconds(50))
            windows = await queryRuntimeWindowsOnSpace(spaceIndex: spaceIndex)
        }
        return windows
    }

    private func queryRuntimeWindowsOnSpace(spaceIndex: Int) async -> [RuntimeLayoutWindow]? {
        let result = await doctorService.runSupportCommand(
            yabaiCommand(["-m", "query", "--windows", "--space", String(spaceIndex)], timeout: 1.2)
        )
        guard result.isSuccess, let data = result.stdout.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([RuntimeLayoutWindow].self, from: data)
    }

    func queryRuntimeWindow(windowID: Int) async -> RuntimeLayoutWindow? {
        Self.runtimeWindow(in: await doctorService.runSupportCommand(
            yabaiCommand(["-m", "query", "--windows", "--window", String(windowID)], timeout: 1.0)
        ))
    }

    private static func runtimeWindow(in answer: CommandResult) -> RuntimeLayoutWindow? {
        answer.isSuccess ? try? JSONDecoder().decode(RuntimeLayoutWindow.self, from: Data(answer.stdout.utf8)) : nil
    }

    @discardableResult
    private func runBestEffortYabaiCommand(
        _ arguments: [String],
        timeout: TimeInterval,
        log: Bool
    ) async -> Bool {
        let result = await doctorService.runSupportCommand(
            yabaiCommand(arguments, timeout: timeout)
        )
        if log {
            appendCommandLog(from: result)
        }
        return result.isSuccess
    }

    private func runtimeControllableWindow(windowID: Int) -> WindowState? {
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
        guard window.isRuntimeManageable else {
            lastErrorMessage = "\(window.app) does not expose move/control hooks for this window right now, so TilePilot cannot tile/float it."
            lastActionMessage = nil
            return nil
        }
        return window
    }
}
