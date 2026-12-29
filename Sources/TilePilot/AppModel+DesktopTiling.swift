import Foundation

struct RuntimeLayoutWindow: Decodable {
    struct Frame: Decodable {
        let x: Double
        let y: Double
    }

    let id: Int
    let frame: Frame
    let isFloating: Bool
    let hasFocus: Bool
    /// Empty or "none" for a window without a tile, and for one that has the desktop to itself.
    let splitType: String

    var hasNeighborTile: Bool { !splitType.isEmpty && splitType != "none" }
    var frameX: Double { frame.x }
    var frameY: Double { frame.y }

    private enum CodingKeys: String, CodingKey {
        case id
        case frame
        case isFloating = "is-floating"
        case hasFocus = "has-focus"
        case splitType = "split-type"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        frame = try container.decode(Frame.self, forKey: .frame)
        isFloating = try container.decodeIfPresent(Bool.self, forKey: .isFloating) ?? false
        hasFocus = try container.decodeIfPresent(Bool.self, forKey: .hasFocus) ?? false
        splitType = try container.decodeIfPresent(String.self, forKey: .splitType) ?? ""
    }
}

@MainActor
extension AppModel {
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

        Task { [weak self] in
            guard let self,
                  await self.setDesktopLayout(enabled ? "bsp" : "float", spaceIndex: spaceIndex) else { return }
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

        Task { [weak self] in
            guard let self else { return }
            if enabled {
                guard await self.startYabai() else { return }
            }
            var successCount = 0
            for spaceIndex in targetSpaces where await self.setDesktopLayout(enabled ? "bsp" : "float", spaceIndex: spaceIndex) {
                successCount += 1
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

    /// Tiles windows from scratch, in reading order and all about the same size. Windows that
    /// `floating` picks float.
    func rebuildBalancedTileLayout(
        spaceIndex: Int,
        windows: [WindowState],
        rememberLayout: Bool = true,
        floating: (RuntimeLayoutWindow) -> Bool
    ) async -> (updated: Int, failed: Int) {
        // yabai has no hold of TilePilot's own windows.
        var packable = windows.filter { $0.isRuntimeManageable && $0.pid != Int(getpid()) }
        guard !packable.isEmpty else { return (0, 0) }
        while desktopBeingTiled != nil { try? await Task.sleep(for: .milliseconds(30)) }
        desktopBeingTiled = spaceIndex
        defer { desktopBeingTiled = nil }

        // yabai tiles windows on the desktop with the keyboard, whichever they are on.
        guard await startYabai(),
              await focusDesktopInternal(index: spaceIndex, updateMessages: false, megamapCapturePolicy: .none) else {
            return (0, packable.count)
        }
        // Whenever a window leaves or joins, yabai resizes the ones around it, and every app takes a
        // moment to follow. With tiling off, it only notes which windows float and moves nothing.
        guard let before = await queryRuntimeWindowsOnSpace(spaceIndex: spaceIndex),
              await runBestEffortYabaiCommand(["-m", "space", String(spaceIndex), "--layout", "float"], timeout: 1.5, log: true) else {
            return (0, packable.count)
        }
        // The last snapshot may be from before the windows were moved.
        let frames = Dictionary(before.map { ($0.id, CGPoint(x: $0.frameX, y: $0.frameY)) }) { one, _ in one }
        packable.sort { lhs, rhs in
            let one = frames[lhs.id] ?? CGPoint(x: lhs.frameX, y: lhs.frameY)
            let other = frames[rhs.id] ?? CGPoint(x: rhs.frameX, y: rhs.frameY)
            if abs(one.y - other.y) > 8 { return one.y < other.y }
            if abs(one.x - other.x) > 8 { return one.x < other.x }
            return lhs.id < rhs.id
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

    private func tilingAreaSize(spaceIndex: Int) -> CGSize {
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
