import AppKit
import Foundation

@MainActor
extension AppModel {
    static let holdToMoveDefaultsKey = "TilePilot.holdToMove"
    static let holdToMoveToggleFeatureID: FeatureControlID = "app.toggle-hold-to-move"
    /// Apps that can also move the window under the pointer while keys are held. Two apps moving
    /// the same window push it ahead of the pointer.
    private static let otherHoldToMoveAppBundleIDs: Set<String> = [
        "com.hegenberg.BetterSnapTool",
        "com.hegenberg.BetterTouchTool",
    ]

    static func loadHoldToMoveSettings() -> HoldToMoveSettings {
        guard let data = UserDefaults.standard.data(forKey: holdToMoveDefaultsKey),
              let settings = try? JSONDecoder().decode(HoldToMoveSettings.self, from: data) else {
            return .default
        }
        return settings
    }

    /// One line for the Behaviors card and the menu, such as "Hold fn and move the pointer…".
    var holdToMoveSummaryText: String {
        let settings = holdToMoveSettings
        let move = HoldToMoveKey.symbolsText(settings.moveKeys)
        let resize = HoldToMoveKey.symbolsText(settings.resizeKeys)
        switch (move.isEmpty, resize.isEmpty) {
        case (false, false):
            return "Hold \(move) and move the pointer to move the window under it. Hold \(resize) to resize it."
        case (false, true):
            return "Hold \(move) and move the pointer to move the window under it."
        case (true, false):
            return "Hold \(resize) and move the pointer to resize the window under it."
        case (true, true):
            return "Pick keys for Move or Resize."
        }
    }

    /// Key choices that would get in the way of each other, or of everyday typing and clicking.
    var holdToMoveKeyWarnings: [String] {
        let settings = holdToMoveSettings
        var warnings: [String] = []
        if !settings.moveKeys.isEmpty, settings.moveKeys == settings.resizeKeys {
            warnings.append("Move and Resize use the same keys, so only Move works.")
        }
        let scrubKeys = desktopScrubTriggerModifiers.compactMap { HoldToMoveKey(rawValue: $0.rawValue) }
        for mode in [HoldToMoveMode.move, .resize] {
            let keys = settings.keys(for: mode)
            let name = mode == .move ? "Move" : "Resize"
            if desktopScrubEnabled, desktopScrubTriggerCharacter == .none, !keys.isEmpty, Set(keys) == Set(scrubKeys) {
                warnings.append("Desktop Scrub uses \(HoldToMoveKey.symbolsText(keys)) too and wins. Pick other keys for \(name).")
            }
            // fn and ⇧ alone are the defaults; the others are held for clicks and shortcuts all day.
            if keys.count == 1, let key = keys.first, key != .fn, key != .shift {
                warnings.append("\(key.symbol) alone is also held while typing and clicking, so windows can \(name.lowercased()) by surprise. Add a second key.")
            }
        }
        let otherApps = NSWorkspace.shared.runningApplications.filter {
            Self.otherHoldToMoveAppBundleIDs.contains($0.bundleIdentifier ?? "")
        }
        for app in otherApps {
            let name = app.localizedName ?? "Another app"
            warnings.append("\(name) is running and can move windows with held keys too. If windows run ahead of the pointer, give one of the apps other keys.")
        }
        return warnings
    }

    func setHoldToMoveEnabled(_ enabled: Bool) {
        var settings = holdToMoveSettings
        settings.enabled = enabled
        applyHoldToMoveSettings(settings)
    }

    func toggleHoldToMoveKey(_ key: HoldToMoveKey, for mode: HoldToMoveMode) {
        var settings = holdToMoveSettings
        let keys = settings.keys(for: mode)
        let updated = HoldToMoveKey.normalized(keys.contains(key) ? keys.filter { $0 != key } : keys + [key])
        if mode == .move {
            settings.moveKeys = updated
        } else {
            settings.resizeKeys = updated
        }
        applyHoldToMoveSettings(settings)
    }

    func setHoldToMoveBringsWindowToFront(_ enabled: Bool) {
        var settings = holdToMoveSettings
        settings.bringsWindowToFront = enabled
        applyHoldToMoveSettings(settings)
    }

    func setHoldToMoveStartThreshold(_ pixels: Int) {
        var settings = holdToMoveSettings
        settings.startThreshold = HoldToMoveSettings.validStartThreshold(pixels)
        applyHoldToMoveSettings(settings)
    }

    func toggleHoldToMoveFromShortcut() {
        setHoldToMoveEnabled(!holdToMoveSettings.enabled)
        if holdToMoveStatusMessage == nil {
            lastActionMessage = holdToMoveSettings.enabled ? "Hold to Move & Resize on." : "Hold to Move & Resize off."
            lastErrorMessage = nil
        }
    }

    func applyHoldToMoveSettings(_ settings: HoldToMoveSettings) {
        guard settings != holdToMoveSettings else { return }
        holdToMoveSettings = settings
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.holdToMoveDefaultsKey)
        }
        refreshHoldToMoveConfiguration()
    }

    func refreshHoldToMoveConfiguration() {
        holdToMoveCoordinator.prepareWindow = { [weak self] windowID in
            await self?.floatWindowForHoldToMove(windowID)
        }
        holdToMoveCoordinator.onFinish = { [weak self] in
            self?.holdToMoveDidFinish()
        }
        let running = holdToMoveCoordinator.configure(holdToMoveSettings)
        holdToMoveStatusMessage = running ? nil : "Hold to Move & Resize needs Accessibility access for TilePilot."
    }

    /// A tiled window would be put back in its tile, so it floats before it moves.
    private func floatWindowForHoldToMove(_ windowID: Int) async {
        guard canRunYabaiRuntimeCommands,
              let snapshot = liveStateSnapshot,
              let window = snapshot.windows.first(where: { $0.id == windowID }),
              !window.floating,
              (snapshot.spaces.first(where: { $0.index == window.space })?.layout?.lowercased() ?? "float") != "float" else {
            return
        }
        let result = await doctorService.runSupportCommand(
            yabaiCommand(["-m", "window", String(windowID), "--toggle", "float"], timeout: 1.0)
        )
        appendCommandLog(from: result)
    }

    /// Work Area containment waits while a window follows the pointer; check it once it's let go.
    private func holdToMoveDidFinish() {
        if hasActiveWorkAreaContainment {
            scheduleWorkAreaApply(delayMilliseconds: 0)
        } else {
            refreshLiveStateSoon()
        }
    }
}
