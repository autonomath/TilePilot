import Foundation

enum ReleaseDefaultsApplyMode: Sendable {
    case firstInstall
    case manualReset
}

struct ReleaseDefaultsUserState: Sendable {
    let pinnedFeatureControlIDs: [String]
    let pinnedDirectionalGroupIDs: [String]
    let shortcutsCustomOrderIDs: [String]
    let windowLayoutTemplates: [WindowLayoutTemplate]
    let floatingGridGap: Int
    let workSets: [WorkSet]
    let activeWorkSetIDsByScope: [String: String]
    let showWindowBadgeOverlay: Bool
    let showWindowOutlineOverlay: Bool
    let windowOutlineOverlayBaseWidth: Double
    let tiledOverlayAccentColor: OverlayAccentColor
    let floatingOverlayAccentColor: OverlayAccentColor
    let desktopScrubEnabled: Bool
    let desktopScrubTriggerModifiers: [DesktopScrubModifier]
    let desktopScrubTriggerCharacter: DesktopScrubCharacterKey
    let desktopScrubSensitivity: Double
    let desktopScrubInvertDirection: Bool
    let holdToMove: HoldToMoveSettings
    var coverColor = OverlayAccentColor.coverDefault
    var soloWindow = SoloWindowSettings()
    var backdrop = BackdropSettings()
    let raiseOnFloatToggleEnabled: Bool
    let appForegroundPolicyByName: [String: AppForegroundPolicy]
    let performanceSettings: PerformanceSettings
    var workAreas: [WorkAreaConfiguration] = []
}

struct ReleaseDefaultsConfigState: Sendable {
    let managedShortcuts: String
    let windowBehaviorPolicy: ManagedWindowBehaviorPolicy
}

struct ReleaseDefaultsProfile: Sendable {
    let profileVersion: String
    let userState: ReleaseDefaultsUserState
    let configState: ReleaseDefaultsConfigState
}
