import AppKit
import Foundation

/// yabai does the tiling and TilePilot does everything else, so yabai runs only while something is
/// tiled. It starts with the first tiled desktop and stops after the last one floats again.
@MainActor
extension AppModel {
    /// Long enough to float a desktop and tile it again without waiting for yabai to start twice.
    private static let unusedYabaiGraceSeconds: TimeInterval = 300
    private static let yabaiStoppedAsUnusedDefaultsKey = "TilePilot.yabaiStoppedAsUnused"

    /// Kept across launches, because the display with the tiled desktop may come back after one.
    private var yabaiStoppedAsUnused: Bool {
        get { UserDefaults.standard.bool(forKey: Self.yabaiStoppedAsUnusedDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.yabaiStoppedAsUnusedDefaultsKey) }
    }

    var tilingIsNeeded: Bool {
        let spaces = latestLiveStateSnapshot?.spaces ?? []
        let tiled = latestLiveStateSnapshot?.tilingIsLive == true ? spaces.filter { isTiledLayout($0.layout) }.map(\.index) : []
        return TilingNeed(
            desktopPreferences: desktopTilingPreferencesBySpaceIndex,
            tiledDesktops: Set(tiled),
            desktops: spaces.isEmpty ? nil : Set(spaces.map(\.index)),
            hasTiledWorkSet: workSets.contains { $0.layoutMode == .tiled && activeWorkSetID(for: $0.scopeKey) == $0.id },
            usesFocusFeatures: windowBehaviorPolicyDraft.hoverFocusMode != .off || windowBehaviorPolicyDraft.mouseFollowsFocusEnabled,
            hasShortcutsForYabai: hasShortcutsForYabai,
            config: yabaiConfigNeed ?? YabaiConfigNeed()
        ).isNeeded
    }

    /// The helpers that should be running. TilePilot listens for shortcuts itself.
    var helpersInUse: [ManagedHelperKind] {
        tilingIsNeeded ? ManagedHelperKind.services : []
    }

    /// Why nothing can be tiled, or nil. yabai being off is no reason: tiling starts it.
    var tilingDisabledReason: String? {
        if let windowControlDisabledReason { return windowControlDisabledReason }
        guard helperService.resolvedHelperURL(for: .yabai) != nil || helperService.bundledHelpersAvailable() else {
            return "This copy of TilePilot doesn’t include yabai, which does the tiling."
        }
        return nil
    }

    func isTiledLayout(_ layout: String?) -> Bool {
        layout.map { $0.lowercased() != "float" } ?? false
    }

    func isTiled(_ window: WindowState, in spaces: [SpaceState]) -> Bool {
        !window.floating && isTiledLayout(spaces.first { $0.index == window.space }?.layout)
    }

    /// Tiles a desktop or lets its windows float. `remember` is off for a Work Set, which gives the
    /// desktop back its own layout later.
    func setDesktopLayout(_ layout: String, spaceIndex: Int, remember: Bool = true) async -> Bool {
        desktopLayoutChangeCount += 1
        defer { desktopLayoutChangeCount += 1 }
        if isTiledLayout(layout) {
            if let tilingDisabledReason {
                lastErrorMessage = tilingDisabledReason
                lastActionMessage = nil
                return false
            }
            guard await startYabai() else { return false }
        }
        // Without yabai every desktop floats already.
        if RunningYabai.isRunning {
            let result = await doctorService.runSupportCommand(
                yabaiCommand(["-m", "space", String(spaceIndex), "--layout", layout], timeout: 1.5)
            )
            guard logged(result) else {
                lastErrorMessage = result.stderr.isEmpty ? "yabai didn’t answer in time." : result.stderr
                lastActionMessage = nil
                return false
            }
        }
        if remember {
            desktopTilingPreferencesBySpaceIndex[spaceIndex] = isTiledLayout(layout)
            persistDesktopTilingPreferences()
        }
        return true
    }

    // MARK: - Starting

    /// Starts yabai unless it runs already. The first time, it explains the macOS prompt that follows.
    func startYabai() async -> Bool {
        // It answers before it has read yabairc.
        if let yabaiStartTask { return await yabaiStartTask.value }
        if RunningYabai.isRunning { return true }
        let task = Task { await performYabaiStart() }
        yabaiStartTask = task
        let started = await task.value
        yabaiStartTask = nil
        yabaiUnusedSince = nil
        return started
    }

    private func performYabaiStart() async -> Bool {
        lastActionMessage = nil
        guard !LoginSession.screenIsLocked else {
            // Started now, yabai would never get hold of the windows already open.
            lastErrorMessage = "Tiling can’t start while the Mac is locked."
            return false
        }
        guard HelperStartConsentPolicy.allowsTilingStart() || confirmFirstYabaiStart() else {
            lastErrorMessage = nil
            return false
        }
        HelperStartConsentPolicy.recordTilingStart()
        HelperStartConsentPolicy.recordUserInitiatedStart()
        lastActionMessage = "Starting yabai…"
        lastErrorMessage = nil

        let notice = ScreenNotice()
        let startedAt = Date()
        let errorLogMark = helperService.helperErrorLogMarks()[.yabai]
        var startError: String?
        if helperService.hasLaunchAgent(for: .yabai), RunningYabai.processExists {
            // It is starting already, for example right after login.
        } else if helperService.hasManagedHelperInstall() {
            let result = await helperService.startManagedServices([.yabai])
            prependCommandLogs(result.commandLogs)
            managedHelperInstallState = result.installState
            startError = result.errorMessage
        } else {
            logged(await doctorService.runSupportCommand(yabaiCommand(["--start-service"], timeout: 2.0)))
        }

        while Date().timeIntervalSince(startedAt) < 60 {
            if let pid = RunningYabai.pid,
               await doctorService.runSupportCommand(yabaiCommand(["-m", "query", "--spaces"], timeout: 1.0)).isSuccess {
                // It runs yabairc next, which sets gaps and app rules.
                try? await Task.sleep(for: .milliseconds(100))
                for _ in 0..<60 where RunningYabai.isReadingConfig(pid: pid) {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                await applyRulesToOpenWindows(of: pid)
                await tileMarkedWindows()
                lastActionMessage = nil
                notice.hide()
                return true
            }
            if yabaiStartFailure(since: errorLogMark) != nil { break }
            let elapsed = Date().timeIntervalSince(startedAt)
            if elapsed > 3, !RunningYabai.processExists { break }
            if elapsed > 2 { notice.show("Starting tiling. This can take a few seconds.") }
            try? await Task.sleep(for: .milliseconds(100))
        }

        lastActionMessage = nil
        // Leaving it installed would start it again at login with nothing to tile.
        let failure = yabaiStartFailure(since: errorLogMark)
        if helperService.hasManagedHelperInstall() {
            prependCommandLogs(await helperService.stopManagedService(.yabai))
        }
        if let advice = HelperStartFailureDiagnosis.advice(for: [failure].compactMap { $0 }, retry: "turn tiling on again") {
            lastErrorMessage = "\(advice.problem) \(advice.fix)"
        } else {
            lastErrorMessage = startError ?? "yabai didn’t start, so nothing was tiled. Try again."
        }
        if let lastErrorMessage, !Self.notesFailures {
            notice.show(lastErrorMessage, systemImage: "exclamationmark.triangle.fill", seconds: 6)
        } else {
            notice.hide()
        }
        return false
    }

    /// Whether yabai has read yabairc and knows which open windows float, so desktops can be tiled.
    func yabaiIsReadyToTile() async -> Bool {
        guard yabaiStartTask == nil, let pid = RunningYabai.pid, !RunningYabai.isReadingConfig(pid: pid) else { return false }
        await applyRulesToOpenWindows(of: pid)
        return true
    }

    /// yabai applies a rule to windows as they open, so apps it should never tile would tile if they
    /// were open before it started. This catches up once for each yabai that TilePilot runs.
    private func applyRulesToOpenWindows(of pid: pid_t) async {
        guard pid != yabaiPIDWithRules else { return }
        yabaiPIDWithRules = pid
        guard helperService.hasLaunchAgent(for: .yabai) else { return }
        let list = await doctorService.runSupportCommand(yabaiCommand(["-m", "rule", "--list"], timeout: 1.5))
        for arguments in YabaiRule.list(from: list.stdout).compactMap(\.tilingArguments) {
            logged(await doctorService.runSupportCommand(yabaiCommand(["-m", "rule", "--apply"] + arguments, timeout: 1.5)))
        }
    }

    /// Hands yabai the windows that scripts picked for tiling while it was off.
    private func tileMarkedWindows() async {
        for id in windowsToTile where await queryRuntimeWindow(windowID: id)?.isFloating == true {
            logged(await doctorService.runSupportCommand(yabaiCommand(["-m", "window", String(id), "--toggle", "float"], timeout: 1.5)))
        }
        windowsToTile = []
    }

    private func yabaiStartFailure(since mark: UInt64?) -> HelperStartFailure? {
        HelperStartFailureDiagnosis.failure(for: .yabai, errorLog: helperService.helperErrorLogText(for: .yabai, since: mark))
    }

    private func confirmFirstYabaiStart() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Turn on tiling?"
        alert.informativeText = "A small helper called yabai does the tiling. macOS will ask you to allow yabai in Accessibility so it can move windows. It runs only while a desktop is tiled."
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Stopping

    /// Stops TilePilot's yabai once nothing has used it for a while, including one that an older
    /// version kept running all the time. A yabai the user runs themselves is left alone.
    /// It comes back when a tiled desktop does, for example with its display.
    func matchYabaiToTiling() async {
        guard yabaiStartTask == nil, !isLaunchingSetupInstaller, yabaiConfigNeed != nil else {
            yabaiUnusedSince = nil
            return
        }
        guard !tilingIsNeeded else {
            yabaiUnusedSince = nil
            if yabaiStoppedAsUnused, !LoginSession.screenIsLocked {
                yabaiStoppedAsUnused = false
                // The window list goes on meanwhile. yabai takes a moment to start.
                Task { _ = await startYabai() }
            }
            return
        }
        // Until TilePilot has Accessibility access, only yabai can move windows.
        guard helperService.hasLaunchAgent(for: .yabai), canControlWindows else {
            yabaiUnusedSince = nil
            return
        }
        guard let unusedSince = yabaiUnusedSince else {
            yabaiUnusedSince = Date()
            return
        }
        guard Date().timeIntervalSince(unusedSince) >= Self.unusedYabaiGraceSeconds else { return }
        yabaiUnusedSince = nil
        if RunningYabai.isRunning {
            // It was started and allowed before, so tiling needs no new explanation.
            HelperStartConsentPolicy.recordTilingStart()
        }
        prependCommandLogs(await helperService.stopManagedService(.yabai))
        yabaiStoppedAsUnused = true
        await refreshBootstrapSetup()
        await refreshDoctor()
    }
}
