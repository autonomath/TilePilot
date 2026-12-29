import AppKit
import Foundation

@MainActor
extension AppModel {
    var desktopScrubTriggerFlags: NSEvent.ModifierFlags {
        DesktopScrubModifier.flags(for: desktopScrubTriggerModifiers)
    }

    var desktopScrubTriggerSummaryText: String {
        let modifierSymbols = DesktopScrubModifier.symbolsText(for: desktopScrubTriggerModifiers)
        if desktopScrubTriggerCharacter == .none {
            return modifierSymbols
        }
        return "\(modifierSymbols) + \(desktopScrubTriggerCharacter.keyDisplayText)"
    }

    func setDesktopScrubInvertDirection(_ enabled: Bool) {
        guard desktopScrubInvertDirection != enabled else { return }
        desktopScrubInvertDirection = enabled
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
    }

    func setDesktopScrubTriggerCharacter(_ key: DesktopScrubCharacterKey) {
        guard desktopScrubTriggerCharacter != key else { return }
        desktopScrubTriggerCharacter = key
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
    }

    func setDesktopScrubEnabled(_ enabled: Bool) {
        guard desktopScrubEnabled != enabled else { return }
        desktopScrubEnabled = enabled
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
    }

    func setDesktopScrubSensitivity(_ value: Double) {
        let clamped = min(max(value, 0.4), 5.0)
        guard abs(desktopScrubSensitivity - clamped) > 0.001 else { return }
        desktopScrubSensitivity = clamped
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
    }

    func toggleDesktopScrubModifier(_ modifier: DesktopScrubModifier) {
        var updated = desktopScrubTriggerModifiers
        if updated.contains(modifier) {
            guard updated.count > DesktopScrubModifier.minimumSelectionCount else {
                desktopScrubStatusMessage = "Desktop Scrub needs at least two trigger keys."
                desktopScrubStatusIsError = true
                return
            }
            updated.removeAll { $0 == modifier }
        } else {
            updated.append(modifier)
        }

        desktopScrubTriggerModifiers = DesktopScrubModifier.normalize(updated)
        persistDesktopScrubSettings()
        refreshDesktopScrubConfiguration()
    }

    func refreshDesktopScrubConfiguration() {
        desktopScrubCoordinator.onStatusChange = { [weak self] message, isError in
            self?.desktopScrubStatusMessage = message
            self?.desktopScrubStatusIsError = isError
        }
        let configured = desktopScrubCoordinator.configureInteractiveScrub(
            enabled: desktopScrubEnabled,
            triggerModifiers: desktopScrubTriggerFlags,
            triggerCharacter: desktopScrubTriggerCharacter,
            sensitivity: desktopScrubSensitivity,
            invertDirection: desktopScrubInvertDirection
        )

        if desktopScrubEnabled, !configured {
            desktopScrubStatusMessage = "Desktop Scrub could not start. Check Accessibility and Input Monitoring permissions."
            desktopScrubStatusIsError = true
            return
        }

        desktopScrubStatusMessage = nil
        desktopScrubStatusIsError = false
    }

    func persistDesktopScrubSettings() {
        let defaults = UserDefaults.standard
        defaults.set(desktopScrubEnabled, forKey: AppModel.desktopScrubEnabledDefaultsKey)
        defaults.set(desktopScrubTriggerModifiers.map(\.rawValue), forKey: AppModel.desktopScrubTriggerModifiersDefaultsKey)
        defaults.set(desktopScrubTriggerCharacter.rawValue, forKey: AppModel.desktopScrubTriggerCharacterDefaultsKey)
        defaults.set(desktopScrubSensitivity, forKey: AppModel.desktopScrubSensitivityDefaultsKey)
        defaults.removeObject(forKey: "TilePilot.desktopScrubAcceleration")
        defaults.set(desktopScrubInvertDirection, forKey: AppModel.desktopScrubInvertDirectionDefaultsKey)
    }
}
