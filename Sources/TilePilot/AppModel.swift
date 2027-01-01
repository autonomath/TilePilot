import AppKit
import ApplicationServices
import Combine
import Foundation
import SwiftUI

enum TilePilotActionID: String, CaseIterable, Identifiable {
    case balanceSpace
    case layoutBSPAndBalance
    case layoutStack
    case toggleFloat
    case focusWest
    case focusEast
    case focusNorth
    case focusSouth
    case fillWorkArea

    var id: String { rawValue }
}

struct TilePilotActionCard: Identifiable {
    let id: TilePilotActionID
    let title: String
    let subtitle: String
    let category: String
    let disabledReason: String?
}

@MainActor
final class AppModel: ObservableObject {
    enum RuntimeBurstSource: CaseIterable {
        case liveStateRefresh
        case liveStatePublish
        case unchangedPoll
        case overviewCacheRebuild
        case shortcutsCacheRebuild
        case keepOnTopEnforcement
        case overlayUpdate
    }

    static let shared = AppModel()
    private static let pinnedShortcutsDefaultsKey = "TilePilot.pinnedShortcutKeys"
    private static let pinnedDirectionalGroupsDefaultsKey = "TilePilot.pinnedDirectionalGroupIDs"
    private static let pinnedFeatureControlsDefaultsKey = "TilePilot.pinnedFeatureControlIDs"
    private static let shortcutsCustomOrderDefaultsKey = "TilePilot.shortcutsCustomOrderIDs"
    static let windowLayoutTemplatesDefaultsKey = "TilePilot.windowLayoutTemplates"
    static let floatingGridGapDefaultsKey = "TilePilot.floatingGridGap"
    nonisolated static let workSetsDefaultsKey = "TilePilot.workSets"
    static let workAreasDefaultsKey = "TilePilot.workAreas"
    static let systemBarMatchingIconsDefaultsKey = "TilePilot.systemBarMatchingIcons"
    static let systemBarOtherDisplayIconsDefaultsKey = "TilePilot.systemBarOtherDisplayIcons"
    static let systemBarScaleDefaultsKey = "TilePilot.systemBarScale"
    nonisolated static let activeWorkSetIDsByScopeDefaultsKey = "TilePilot.activeWorkSetIDsByScope"
    static let showWindowBadgeOverlayDefaultsKey = "TilePilot.showWindowBadgeOverlay"
    static let showWindowOutlineOverlayDefaultsKey = "TilePilot.showWindowOutlineOverlay"
    static let windowOutlineOverlayBaseWidthDefaultsKey = "TilePilot.windowOutlineOverlayBaseWidth"
    static let tiledOverlayAccentColorDefaultsKey = "TilePilot.tiledOverlayAccentColor"
    static let floatingOverlayAccentColorDefaultsKey = "TilePilot.floatingOverlayAccentColor"
    static let desktopScrubEnabledDefaultsKey = "TilePilot.desktopScrubEnabled"
    static let desktopScrubTriggerModifiersDefaultsKey = "TilePilot.desktopScrubTriggerModifiers"
    static let desktopScrubTriggerCharacterDefaultsKey = "TilePilot.desktopScrubTriggerCharacter"
    static let desktopScrubSensitivityDefaultsKey = "TilePilot.desktopScrubSensitivity"
    static let desktopScrubInvertDirectionDefaultsKey = "TilePilot.desktopScrubInvertDirection"
    static let raiseOnFloatToggleDefaultsKey = "TilePilot.raiseOnFloatToggle"
    static let appForegroundPolicyByNameDefaultsKey = "TilePilot.appForegroundPolicyByName"
    static let performancePresetDefaultsKey = "TilePilot.performancePreset"
    static let performanceForegroundPollingSecondsDefaultsKey = "TilePilot.performanceForegroundPollingSeconds"
    static let performanceBackgroundPollingSecondsDefaultsKey = "TilePilot.performanceBackgroundPollingSeconds"
    static let performanceKeepOnTopSecondsDefaultsKey = "TilePilot.performanceKeepOnTopSeconds"
    static let performanceMiniMapHoverTitlesEnabledDefaultsKey = "TilePilot.performanceMiniMapHoverTitlesEnabled"
    static let performanceHideMinimizedHelperWindowsInMapsDefaultsKey = "TilePilot.performanceHideMinimizedHelperWindowsInMaps"
    static let performanceFastLiveRefreshEnabledDefaultsKey = "TilePilot.performanceFastLiveRefreshEnabled"
    static let performanceKeepOnTopEnforcementEnabledDefaultsKey = "TilePilot.performanceKeepOnTopEnforcementEnabled"
    static let megamapCacheArmedDefaultsKey = "TilePilot.megamapCacheArmed"
    static let desktopTilingPreferencesDefaultsKey = "TilePilot.desktopTilingPreferencesBySpaceIndex"
    static let releaseDefaultsAppliedVersionDefaultsKey = "TilePilot.releaseDefaultsAppliedVersion"
    static let releaseDefaultsSeenVersionDefaultsKey = "TilePilot.releaseDefaultsSeenVersion"
    static let releaseDefaultsInitializedDefaultsKey = "TilePilot.releaseDefaultsInitialized"
    private static let initialSetupLandingShownDefaultsKey = "TilePilot.initialSetupLandingShown"
    static let appUpdateLastSuccessfulCheckAtDefaultsKey = "TilePilot.appUpdate.lastSuccessfulCheckAt"
    static let appUpdateLatestKnownReleaseDefaultsKey = "TilePilot.appUpdate.latestKnownRelease"
    static let appUpdateDismissedVersionDefaultsKey = "TilePilot.appUpdate.dismissedVersion"
    static let recentWindowTilerPreferredSelectionCountDefaultsKey = "TilePilot.recentWindowTiler.preferredSelectionCount"
    static let recentWindowTilerLastModeDefaultsKey = "TilePilot.recentWindowTiler.lastMode"
    static let recentWindowTilerLastTemplateIDDefaultsKey = "TilePilot.recentWindowTiler.lastTemplateID"
    static let recentWindowTilerBackdropEnabledDefaultsKey = "TilePilot.recentWindowTiler.backdropEnabled"
    static let appUpdateAutomaticChecksEnabledInfoKey = "TilePilotEnableAutomaticUpdateChecks"

    private static func loadAppForegroundPolicyByName() -> [String: AppForegroundPolicy] {
        guard let raw = UserDefaults.standard.dictionary(forKey: AppModel.appForegroundPolicyByNameDefaultsKey) as? [String: String] else {
            return [:]
        }
        var mapped: [String: AppForegroundPolicy] = [:]
        for (appKey, rawPolicy) in raw {
            guard let policy = AppForegroundPolicy(rawValue: rawPolicy) else { continue }
            mapped[appKey] = policy
        }
        return mapped
    }

    private static func loadWindowLayoutTemplates() -> [WindowLayoutTemplate] {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: AppModel.windowLayoutTemplatesDefaultsKey),
              let templates = try? JSONDecoder().decode([WindowLayoutTemplate].self, from: data) else {
            return []
        }
        return templates
    }

    private static func loadWorkSets() -> [WorkSet] {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: AppModel.workSetsDefaultsKey),
              let workSets = try? JSONDecoder().decode([WorkSet].self, from: data) else {
            return []
        }
        return workSets
    }

    private static func loadActiveWorkSetIDsByScope() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: AppModel.activeWorkSetIDsByScopeDefaultsKey) as? [String: String] ?? [:]
    }

    private static func loadWorkAreas() -> [WorkAreaConfiguration] {
        guard let data = UserDefaults.standard.data(forKey: AppModel.workAreasDefaultsKey),
              let workAreas = try? JSONDecoder().decode([WorkAreaConfiguration].self, from: data) else {
            return []
        }
        return workAreas
    }

    private static func loadDesktopTilingPreferencesBySpaceIndex() -> [Int: Bool] {
        guard let raw = UserDefaults.standard.dictionary(forKey: AppModel.desktopTilingPreferencesDefaultsKey) else {
            return [:]
        }
        var mapped: [Int: Bool] = [:]
        for (key, value) in raw {
            guard let index = Int(key) else { continue }
            if let bool = value as? Bool {
                mapped[index] = bool
            } else if let number = value as? NSNumber {
                mapped[index] = number.boolValue
            }
        }
        return mapped
    }

    private static func loadDesktopScrubTriggerModifiers() -> [DesktopScrubModifier] {
        DesktopScrubModifier.loadFromUserDefaults(
            rawValues: UserDefaults.standard.stringArray(forKey: AppModel.desktopScrubTriggerModifiersDefaultsKey)
        )
    }

    private static func loadDesktopScrubTriggerCharacter() -> DesktopScrubCharacterKey {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: AppModel.desktopScrubTriggerCharacterDefaultsKey),
              let key = DesktopScrubCharacterKey(rawValue: raw) else {
            return .none
        }
        return key
    }

    private static func loadDesktopScrubSensitivity() -> Double {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.desktopScrubSensitivityDefaultsKey) == nil {
            return 1.0
        }
        return defaults.double(forKey: AppModel.desktopScrubSensitivityDefaultsKey)
    }

    private static func loadDesktopScrubInvertDirection() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.desktopScrubInvertDirectionDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: AppModel.desktopScrubInvertDirectionDefaultsKey)
    }

    @Published private(set) var doctorSnapshot: DoctorSnapshot?
    @Published private(set) var bootstrapSnapshot: SetupBootstrapSnapshot?
    @Published var managedHelperInstallState: ManagedHelperInstallState?
    /// Which yabai TilePilot runs, from the latest setup check.
    @Published private(set) var helperBinaries: [HelperBinaryUsage] = []
    @Published private(set) var liveStateSnapshot: LiveStateSnapshot? {
        didSet {
            rebuildLiveStateDerivedCaches()
        }
    }
    @Published var megamapDisplaySections: [MegamapDisplaySection] = []
    @Published var isRefreshingMegamap = false
    @Published var megamapScreenRecordingAuthorized = false
    @Published var megamapLastActionMessage: String?
    @Published var megamapLastErrorMessage: String?
    @Published var megamapCacheArmed: Bool = UserDefaults.standard.bool(forKey: AppModel.megamapCacheArmedDefaultsKey)
    @Published var setupGuidePresentationState: SetupGuidePresentationState = .hidden
    @Published var helperMigrationPrompt: HelperMigrationPromptState?
    let windowBadgesSubject = CurrentValueSubject<[WindowBadgeState], Never>([])
    let windowBadgeOverlayRefreshSubject = PassthroughSubject<Void, Never>()
    var windowBadges: [WindowBadgeState] = [] {
        didSet {
            guard oldValue != windowBadges else { return }
            windowBadgesSubject.send(windowBadges)
        }
    }
    var hoveredWindowIDForBadges: Int?
    @Published private(set) var requestedPage: TilePilotPage?
    @Published var editPinsRequests = 0
    @Published private(set) var isCommandLogRequested = false
    @Published var appUpdateStatus: AppUpdateStatus = .idle
    @Published var appUpdateLastSuccessfulCheckAt: Date? = UserDefaults.standard.object(forKey: AppModel.appUpdateLastSuccessfulCheckAtDefaultsKey) as? Date
    @Published var dismissedAppUpdateVersion: String? = UserDefaults.standard.string(forKey: AppModel.appUpdateDismissedVersionDefaultsKey)
    @Published var recentWindowTilerState: RecentWindowTilerPresentationState?
    /// What the Change a Shortcut window shows; nil while it's closed.
    @Published var shortcutChangeState: ShortcutChangeState?
    var shortcutChangeCloseTask: Task<Void, Never>?
    @Published var windowLayoutTemplates: [WindowLayoutTemplate] = AppModel.loadWindowLayoutTemplates()
    @Published var floatingGridGap = UserDefaults.standard.object(forKey: AppModel.floatingGridGapDefaultsKey) as? Int
        ?? RecentWindowGridPlanner.legacyGap {
        didSet { UserDefaults.standard.set(floatingGridGap, forKey: Self.floatingGridGapDefaultsKey) }
    }
    @Published var workSets: [WorkSet] = AppModel.loadWorkSets() {
        didSet {
            lastWorkSetScopeReconciliationSignature = nil
        }
    }
    @Published var activeWorkSetIDsByScope: [String: String] = AppModel.loadActiveWorkSetIDsByScope()
    @Published var workAreas: [WorkAreaConfiguration] = AppModel.loadWorkAreas()
    @Published var workAreaUnfitWindows: [WorkAreaUnfitWindow] = []
    @Published var workAreaLastFitBatch: WorkAreaFitBatch?
    @Published var workAreaSessionAllowedWindowIDs: Set<Int> = []
    @Published var systemBarMatchingIconsEnabled: Bool = (UserDefaults.standard.object(forKey: AppModel.systemBarMatchingIconsDefaultsKey) as? Bool) ?? true
    @Published var systemBarOtherDisplayIconsEnabled: Bool = UserDefaults.standard.bool(forKey: AppModel.systemBarOtherDisplayIconsDefaultsKey)
    /// How much bigger than the real menu bar the Work Area menu bar is drawn (1 = same size).
    @Published var systemBarScale: Double = min(2, max(1, (UserDefaults.standard.object(forKey: AppModel.systemBarScaleDefaultsKey) as? Double) ?? 1))
    @Published var desktopTilingPreferencesBySpaceIndex: [Int: Bool] = AppModel.loadDesktopTilingPreferencesBySpaceIndex()
    @Published var workSetBackdropPresentations: [WorkSetScopeKey: WorkSetBackdropPresentation] = [:]
    @Published var recentWindowTilerBackdropPresentations: [WorkSetScopeKey: WorkSetBackdropPresentation] = [:]
    @Published var shortcutEntries: [ShortcutEntry] = []
    @Published var pinnedShortcutKeys: [String] = UserDefaults.standard.stringArray(forKey: AppModel.pinnedShortcutsDefaultsKey) ?? []
    @Published var pinnedDirectionalGroupIDs: [String] = UserDefaults.standard.stringArray(forKey: AppModel.pinnedDirectionalGroupsDefaultsKey) ?? []
    @Published var pinnedFeatureControlIDs: [String] = UserDefaults.standard.stringArray(forKey: AppModel.pinnedFeatureControlsDefaultsKey) ?? []
    @Published var shortcutsCustomOrderIDs: [String] = UserDefaults.standard.stringArray(forKey: AppModel.shortcutsCustomOrderDefaultsKey) ?? []
    @Published var recordingFeatureID: FeatureControlID?
    @Published var recordingShortcutStableKey: String?
    @Published private(set) var requestedFileEditorTarget: EditorTarget?
    @Published var managedConfigDraft: String = ""
    @Published var editableFiles: [EditableConfigFile] = [] {
        didSet {
            rebuildSelectedEditableFileCache()
        }
    }
    @Published var selectedEditableFilePath: String? {
        didSet {
            rebuildSelectedEditableFileCache()
        }
    }
    @Published var selectedEditableFileBackups: [ConfigBackupInfo] = []
    @Published var selectedEditableFileKind: EditableFileKind = .other {
        didSet {
            rebuildSelectedEditableFileCache()
        }
    }
    @Published var editableFileDraft: String = ""
    @Published var editableFileOriginal: String = ""
    @Published var editableFileJumpTargetLine: Int?
    @Published var isRefreshingEditableFiles = false
    @Published var isLoadingEditableFile = false
    @Published var isSavingEditableFile = false
    @Published var isRestoringEditableFile = false
    @Published var filesLastErrorMessage: String?
    @Published var filesLastActionMessage: String?
    @Published var commandLogs: [CommandLogEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isRefreshingBootstrap = false
    private(set) var isRefreshingLiveState = false
    @Published private(set) var isRefreshingShortcuts = false
    @Published var isRefreshingConfig = false
    @Published var isSavingConfig = false
    @Published var isRestoringConfig = false
    @Published var activeActionID: TilePilotActionID?
    @Published var isLaunchingSetupInstaller = false
    /// Why yabai quit after the latest start attempt, read from its error log.
    @Published var windowControlStartFailures: [HelperStartFailure] = []
    @Published private(set) var hasAcknowledgedInitialStatus = false
    @Published var actionsLastErrorMessage: String?
    @Published var actionsLastActionMessage: String?
    @Published var lastErrorMessage: String? {
        didSet { if let lastErrorMessage { noteFailure(lastErrorMessage) } }
    }
    @Published var lastActionMessage: String?
    @Published var shortcutParseIssues: [String] = []
    @Published var configFilePath: String?
    @Published var configBackups: [ConfigBackupInfo] = []
    @Published var configFileExists = false
    @Published var configHasManagedSection = false
    @Published var configDiffPreviewText: String = "No changes."
    @Published var yabaiConfigHasManagedSection = false
    @Published var isRefreshingYabaiConfig = false
    @Published var isSavingYabaiConfig = false
    @Published var isRestoringYabaiConfig = false
    @Published var windowBehaviorPolicyDraft = ManagedWindowBehaviorPolicy.default {
        didSet {
            rebuildAppBehaviorLookupCaches()
            rebuildBehaviorEditorAppNamesCache()
        }
    }
    @Published var windowBehaviorAutosaveActionMessage: String?
    @Published var windowBehaviorAutosaveErrorMessage: String?
    @Published var stagedNeverTileApps: [String] = [] {
        didSet {
            rebuildBehaviorEditorAppNamesCache()
        }
    }
    @Published var stagedAlwaysTileApps: [String] = [] {
        didSet {
            rebuildBehaviorEditorAppNamesCache()
        }
    }
    @Published var isApplyingStagedAppRules = false
    @Published var raiseOnFloatToggleEnabled: Bool = true
    @Published var appForegroundPolicyByName: [String: AppForegroundPolicy] = AppModel.loadAppForegroundPolicyByName() {
        didSet {
            rebuildAppBehaviorLookupCaches()
        }
    }
    @Published var performancePreset: PerformancePreset = {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: AppModel.performancePresetDefaultsKey),
              let preset = PerformancePreset(rawValue: raw) else {
            return .balanced
        }
        return preset
    }()
    @Published var performanceForegroundPollingSeconds: Double = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceForegroundPollingSecondsDefaultsKey) == nil {
            return PerformanceSettings.balanced.foregroundPollingSeconds
        }
        return defaults.double(forKey: AppModel.performanceForegroundPollingSecondsDefaultsKey)
    }()
    @Published var performanceBackgroundPollingSeconds: Double = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceBackgroundPollingSecondsDefaultsKey) == nil {
            return PerformanceSettings.balanced.backgroundPollingSeconds
        }
        return defaults.double(forKey: AppModel.performanceBackgroundPollingSecondsDefaultsKey)
    }()
    @Published var performanceKeepOnTopEnforcementSeconds: Double = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceKeepOnTopSecondsDefaultsKey) == nil {
            return PerformanceSettings.balanced.keepOnTopEnforcementSeconds
        }
        return defaults.double(forKey: AppModel.performanceKeepOnTopSecondsDefaultsKey)
    }()
    @Published var miniMapHoverTitlesEnabled: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceMiniMapHoverTitlesEnabledDefaultsKey) == nil {
            return PerformanceSettings.balanced.miniMapHoverTitlesEnabled
        }
        return defaults.bool(forKey: AppModel.performanceMiniMapHoverTitlesEnabledDefaultsKey)
    }()
    @Published var hideMinimizedHelperWindowsInMaps: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceHideMinimizedHelperWindowsInMapsDefaultsKey) == nil {
            return PerformanceSettings.balanced.hideMinimizedHelperWindowsInMaps
        }
        return defaults.bool(forKey: AppModel.performanceHideMinimizedHelperWindowsInMapsDefaultsKey)
    }()
    @Published var performanceFastLiveRefreshEnabled: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceFastLiveRefreshEnabledDefaultsKey) == nil {
            return PerformanceSettings.balanced.fastLiveRefreshEnabled
        }
        return defaults.bool(forKey: AppModel.performanceFastLiveRefreshEnabledDefaultsKey)
    }()
    @Published var keepOnTopEnforcementEnabled: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.performanceKeepOnTopEnforcementEnabledDefaultsKey) == nil {
            return PerformanceSettings.balanced.keepOnTopEnforcementEnabled
        }
        return defaults.bool(forKey: AppModel.performanceKeepOnTopEnforcementEnabledDefaultsKey)
    }()
    @Published var showWindowBadgeOverlay: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.showWindowBadgeOverlayDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: AppModel.showWindowBadgeOverlayDefaultsKey)
    }()
    @Published var showWindowOutlineOverlay: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.showWindowOutlineOverlayDefaultsKey) == nil {
            return false
        }
        return defaults.bool(forKey: AppModel.showWindowOutlineOverlayDefaultsKey)
    }()
    @Published var tiledOverlayAccentColor: OverlayAccentColor = {
        let defaults = UserDefaults.standard
        return OverlayAccentColor.from(userDefaultsArray: defaults.array(forKey: AppModel.tiledOverlayAccentColorDefaultsKey) as? [Double])
            ?? .tiledDefault
    }()
    @Published var floatingOverlayAccentColor: OverlayAccentColor = {
        let defaults = UserDefaults.standard
        return OverlayAccentColor.from(userDefaultsArray: defaults.array(forKey: AppModel.floatingOverlayAccentColorDefaultsKey) as? [Double])
            ?? .floatingDefault
    }()
    @Published var windowOutlineOverlayBaseWidth: Double = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.windowOutlineOverlayBaseWidthDefaultsKey) == nil {
            return 2.0
        }
        return defaults.double(forKey: AppModel.windowOutlineOverlayBaseWidthDefaultsKey)
    }()
    @Published var desktopScrubEnabled: Bool = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppModel.desktopScrubEnabledDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: AppModel.desktopScrubEnabledDefaultsKey)
    }()
    @Published var desktopScrubTriggerModifiers: [DesktopScrubModifier] = AppModel.loadDesktopScrubTriggerModifiers()
    @Published var desktopScrubTriggerCharacter: DesktopScrubCharacterKey = AppModel.loadDesktopScrubTriggerCharacter()
    @Published var desktopScrubSensitivity: Double = AppModel.loadDesktopScrubSensitivity()
    @Published var desktopScrubInvertDirection: Bool = AppModel.loadDesktopScrubInvertDirection()
    @Published var desktopScrubStatusMessage: String?
    @Published var desktopScrubStatusIsError = false
    @Published var holdToMoveSettings: HoldToMoveSettings = AppModel.loadHoldToMoveSettings()
    /// Loaded before the settings below, which used to hold it.
    @Published var coverColor = CoverColor.load() {
        didSet {
            CoverColor.save(coverColor)
            soloWindow.settingsChanged()
            backdrop.settingsChanged()
            recolorPickerBackdrops()
        }
    }
    @Published var soloWindowSettings = SoloWindowSettings.load() {
        didSet {
            soloWindowSettings.save()
            soloWindow.settingsChanged()
        }
    }
    @Published var backdropSettings = BackdropSettings.load() {
        didSet {
            backdropSettings.save()
            backdrop.settingsChanged()
        }
    }
    @Published var soloWindowID: Int? {
        didSet {
            windowBadgeOverlayRefreshSubject.send()
            backdrop.soloWindowChanged()
        }
    }
    lazy var soloWindow = SoloWindowController(model: self)
    lazy var backdrop = BackdropController(model: self)
    /// Why Hold to Move & Resize isn't running, when it should be.
    @Published var holdToMoveStatusMessage: String?
    @Published var keyboardLayers: [KeyboardLayer] = AppModel.loadKeyboardLayers()
    @Published var keyboardLayerRecordingTarget: KeyboardLayerRecordingTarget?
    @Published var keyboardLayerStatus = KeyboardLayerRuntimeStatus()
    @Published var keyboardLayerMessage: String?
    @Published var shortcutListening = ShortcutListeningStatus()
    /// The key the key window is editing; nil while it's closed.
    @Published var keyboardLayerEditorTarget: KeyboardLayerEditorTarget?
    @Published var keyboardLayerEditorDraft: KeyboardLayerEditorDraft?

    let doctorService = DoctorService()
    let bootstrapService = BootstrapService()
    let liveStateService = LiveStateService()
    private let shortcutEntryLoader = ShortcutEntryLoader()
    let configService = ConfigService()
    let yabaiRulesConfigService = YabaiRulesConfigService()
    let configFilesService = ConfigFilesService()
    let releaseDefaultsService = ReleaseDefaultsService()
    let megamapCaptureService = MegamapCaptureService()
    let appUpdateService = AppUpdateService()
    let desktopScrubCoordinator = DesktopScrubCoordinator()
    let holdToMoveCoordinator = HoldToMoveCoordinator()
    let keyboardLayerEventTap = KeyboardLayerEventTap()
    let capsLockRemapper = CapsLockRemapper()
    var keyboardLayerObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    var keyboardLayerReapplyTask: Task<Void, Never>?
    var keyboardLayerActionTask: Task<Void, Never>?
    lazy var keyboardLayerTextPaster = KeyboardLayerTextPaster { [weak self] in
        // shortcut: kVK_ANSI_V assumes V sits on the U.S. key, use UCKeyTranslate if Dvorak support is needed
        self?.keyboardLayerEventTap.send(KeyboardLayerChord(keyCode: 9, modifiers: .command))
    }
    private let keepOnTopCoordinator = KeepOnTopCoordinator()
    let workAreaContainmentCoordinator = WorkAreaContainmentCoordinator()
    let systemBarController = SystemBarController()
    var systemBarControllerConfigured = false
    var workAreaAppliedPaddingBySpace: [Int: WorkAreaPadding] = [:]
    var workAreaPaddingFailureAtBySpace: [Int: Date] = [:]
    var workAreaPaddingSpaceSignature: String?
    var workAreaPaddingLastVerifiedAt: Date?
    var workAreaTilingWasLive = false
    /// What the user's yabairc asks of yabai, or nil until it has been read.
    var yabaiConfigNeed: YabaiConfigNeed?
    var yabaiStartTask: Task<Bool, Never>?
    var yabaiUnusedSince: Date?
    /// The yabai whose rules have reached the open windows. One that ran before TilePilot started
    /// keeps its windows as they are.
    var yabaiPIDWithRules = RunningYabai.pid
    /// Windows that scripts picked for tiling while yabai was off.
    var windowsToTile: Set<Int> = []
    var desktopLayoutChangeCount = 0
    /// Tiling a desktop from scratch turns its tiling off for a moment, which is no change to undo.
    var desktopBeingTiled: Int?
    /// What settings were before TilePilot changed them to tile a desktop, until yabai has them back.
    var borrowedYabaiSettings: (yabai: pid_t, values: [String: String])?
    /// The last thing that arranges a whole desktop, while it is under way.
    var arrangement: (id: UUID, name: String, desktop: Int?, task: Task<Void, Never>)?
    /// Oldest first.
    var arrangementsToUndo: [WindowArrangement] = []
    var arrangementsToRedo: [WindowArrangement] = []
    var backdropWindowNumbers: [WorkSetScopeKey: Int] = [:]
    var windowCommandTask: Task<CommandResult, Never>?
    var desktopSwitchTask: Task<Void, Never>?
    /// The focused window a command just sent to another desktop. Going there next takes it along.
    var windowSentAhead: (id: Int, desktop: Int, at: Date)?
    let commandListener = CommandListener()
    let shortcutListener = ShortcutListener()
    lazy var shortcutHelper = ShortcutHelper(
        executable: helperService.bundledHelperURL(for: .shortcutListener), configURL: helperService.shortcutHelperConfigURL
    )
    var shortcutFileWatcher: FileWatcher?
    var keyboardLayoutObserver: NSObjectProtocol?
    @Published var shortcutFile: ShortcutFile?
    let shortcutReminder = ScreenNotice()
    var shortcutReminderTask: Task<Void, Never>?
    var shortcutSettingsTask: Task<Void, Never>?
    var shortcutPlan: ShortcutPlan?
    var hasShortcutsForYabai = false
    var shortcutsYieldToOtherListener = false
    private var hadAccessibility = AXIsProcessTrusted()
    /// Commands TilePilot has read before, with nil for those that need a shell.
    var shortcutPrograms: [String: ShortcutProgram?] = [:]
    var runningShortcuts = 0
    var runningShellShortcuts: Set<String> = []
    /// Lines skhd.zig turned down, with its reason.
    var unreadableShortcutLines: [Int: String] = [:]
    /// Which line of skhdrc each line of skhd.zig's config came from.
    var shortcutHelperLines: [Int] = []
    /// Opens a tilepilot:// link without leaving the app.
    var openLink: ((URL) -> Void)?
    let crashRecovery = CrashRecovery()
    var workAreaPaddingApplyInProgress = false
    var workAreaEditApplyTask: Task<Void, Never>?
    var windowEventRefreshTask: Task<Void, Never>?
    var lastWindowEventRefreshAt = Date.distantPast
    var workAreaFitBatchExpiryTask: Task<Void, Never>?
    private(set) var overviewDisplayPreviews: [OverviewDisplayPreview] = []
    private(set) var overviewDisplaySections: [OverviewDisplaySection] = []
    private(set) var cachedFeatureControlRows: [FeatureControlRow] = []
    private(set) var cachedFeatureControlRowByShortcutStableKey: [String: FeatureControlRow] = [:]
    private(set) var cachedFeatureControlRowByFeatureID: [String: FeatureControlRow] = [:]
    private(set) var cachedOtherShortcutEntriesByFeatureID: [String: [ShortcutEntry]] = [:]
    private(set) var cachedShortcutTitleByStableKey: [String: String] = [:]
    private(set) var cachedShortcutSecondaryByStableKey: [String: String?] = [:]
    private(set) var cachedShortcutComboWordsByStableKey: [String: String] = [:]
    private(set) var cachedShortcutComboSymbolsSpacedByStableKey: [String: String] = [:]
    private(set) var cachedFlatShortcutsOrderRankByID: [String: Int] = [:]
    private(set) var cachedPinnedShortcutContextItems: [PinnedShortcutContextItem] = []
    var cachedAvailableAppNamesFromLiveState: [String] = []
    var cachedAppNamesForBehaviorEditor: [String] = []
    var cachedWorkSetRuntimeContentSignature: String?
    var cachedWorkSetRuntimeSnapshotUpdatedAt: Date?
    var cachedWorkSetVisibleContexts: [WorkSetDesktopContext] = []
    var cachedWorkSetContextByScopeKey: [WorkSetScopeKey: WorkSetDesktopContext] = [:]
    var cachedCurrentDesktopWorkSetContext: WorkSetDesktopContext?
    var cachedWorkSetStatusCandidateWindows: [WindowState] = []
    var cachedSelectedEditableFile: EditableConfigFile?
    var cachedAppTilingBehaviorByNormalizedName: [String: AppTilingBehavior] = [:]
    var cachedAppForegroundPolicyByExactNormalizedName: [String: AppForegroundPolicy] = [:]
    var cachedAppForegroundPolicyByLegacyNormalizedName: [String: AppForegroundPolicy] = [:]
    @Published var runtimeDiagnostics = RuntimeDiagnostics()
    private var autoRefreshTask: Task<Void, Never>?
    private var statePollingTask: Task<Void, Never>?
    var automaticAppUpdateCheckTask: Task<Void, Never>?
    private var managedHelperAutoUpgradeTask: Task<Void, Never>?
    var hasAttemptedAutomaticManagedHelperInstall = false
    var hasAttemptedAutomaticManagedHelperServiceStart = false
    var windowControlUnlockObserver: NSObjectProtocol?
    var windowControlUnlockTask: Task<Void, Never>?
    var shortcutRecordingSession: ShortcutRecordingSession?
    var hasDismissedAutomaticSetupGuideThisSession = false
    var automaticSetupGuideStartupGraceElapsed = false
    var automaticSetupGuideRecheckTask: Task<Void, Never>?
    private var lastLiveStateContentSignature: String?
    private var lastLiveStateUIPublishAt: Date?
    var latestLiveStateSnapshot: LiveStateSnapshot?
    var dismissedWorkSetBackdropIDsByScope: [WorkSetScopeKey: UUID] = [:]
    var savedDesktopLayoutBeforeTiledWorkSetByScope: [WorkSetScopeKey: String] = [:]
    var lastWorkSetScopeReconciliationSignature: String?
    var workSetActivationTask: Task<Void, Never>?
    var workSetActivationRequestID = 0
    private var overviewCachesDirty = true
    private var shortcutPresentationCachesDirty = true
    private var runtimeBurstSamples: [RuntimeBurstSource: [Date]] = [:]
    var runtimeDiagnosticsStorage = RuntimeDiagnostics()
    var lastRuntimeDiagnosticsPublishAt: Date?
    var lastWindowBadgeRefreshSignature: String?
    var megamapCaptureRecordsByDesktopID: [String: MegamapCaptureRecord] = [:]
    var megamapLastCaptureDateByDesktopID: [String: Date] = [:]
    var megamapIncrementalDestinationCaptureTask: Task<Void, Never>?
    var originalManagedConfigSection: String = ""
    var originalWindowBehaviorPolicy = ManagedWindowBehaviorPolicy.default
    var scriptHeaderDescriptionCache: [String: String?] = [:]
    var externalYabaiAppBehaviorByName: [String: AppTilingBehavior] = [:] {
        didSet {
            rebuildAppBehaviorLookupCaches()
        }
    }
    let isInitialSetupLaunchSession = SetupGuideAutomaticPresentationPolicy.shouldPresentImmediatelyOnFirstLaunch(
        initialSetupLandingShown: UserDefaults.standard.bool(forKey: AppModel.initialSetupLandingShownDefaultsKey)
    )
    var hasAttemptedReleaseDefaultsInitialization = false
    var windowBehaviorAutoSaveTask: Task<Void, Never>?
    let windowBehaviorAutoSaveDelayNanoseconds: UInt64 = 400_000_000
    var hasInitializedStagedAppRuleLists = false
    var currentVisiblePage: TilePilotPage = .tiling
    var isCheckingForAppUpdates = false
    var isApplyingPersistedDesktopTilingPreferences = false
    var lastDesktopTilingPreferenceApplySignature: String?
    var lastDesktopTilingPreferenceApplyAttemptAt: Date?

    init() {
        appUpdateStatus = Self.loadPersistedAppUpdateStatus()
        rebuildLiveStateDerivedCaches()
        rebuildAppBehaviorLookupCaches()
        rebuildBehaviorEditorAppNamesCache()
        rebuildSelectedEditableFileCache()
    }

    func startIfNeeded() {
        guard autoRefreshTask == nil else { return }
        updateStartAtLogonLaunchAgentIfNeeded()
        scheduleAutomaticSetupGuideAfterStartupGrace()
        observeUnlockForWindowControl()
        refreshDesktopScrubConfiguration()
        refreshHoldToMoveConfiguration()
        startKeyboardLayers()
        startCommandListener()
        startListeningForShortcuts()
        if !crashRecovery.start() {
            lastErrorMessage = "TilePilot crashed several times in a row, so it won’t reopen itself until you start it again."
        }
        Task { [weak self] in
            await self?.ensureReleaseDefaultsInitializedIfNeeded()
        }
        startAutomaticAppUpdateChecksIfNeeded()
        autoRefreshTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshDoctor()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                await self.refreshDoctor()
                self.keyboardLayerHealthCheck()
                self.shortcutHealthCheck()
            }
        }

        guard statePollingTask == nil else { return }
        statePollingTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshLiveState()
            while !Task.isCancelled {
                let interval = self.currentPollingIntervalSeconds()
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { break }
                await self.refreshLiveState()
            }
        }

        if shortcutEntries.isEmpty {
            Task { [weak self] in
                await self?.refreshShortcuts()
            }
        }

        if bootstrapSnapshot == nil {
            Task { [weak self] in
                // Which helpers should be running depends on yabairc.
                await self?.refreshWindowBehaviorConfig()
                await self?.refreshBootstrapSetup()
            }
        }

        if configFilePath == nil {
            Task { [weak self] in
                await self?.refreshConfig()
            }
        }
    }

    func stop() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        statePollingTask?.cancel()
        statePollingTask = nil
        stopAutomaticAppUpdateChecks()
        managedHelperAutoUpgradeTask?.cancel()
        managedHelperAutoUpgradeTask = nil
        automaticSetupGuideRecheckTask?.cancel()
        automaticSetupGuideRecheckTask = nil
        windowBehaviorAutoSaveTask?.cancel()
        windowBehaviorAutoSaveTask = nil
        stopShortcutRecording()
        desktopScrubCoordinator.disableInteractiveScrubMode()
        stopKeyboardLayers()
        commandListener.stop()
        stopListeningForShortcuts()
        systemBarController.stop()
        crashRecovery.stop()
    }

    private static func loadPersistedAppUpdateStatus() -> AppUpdateStatus {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: AppModel.appUpdateLatestKnownReleaseDefaultsKey) else {
            return .idle
        }
        guard let release = try? JSONDecoder().decode(AppUpdateReleaseInfo.self, from: data) else {
            return .idle
        }
        guard let current = AppVersion(Self.currentBundleVersionString()),
              let available = AppVersion(release.version),
              available > current else {
            return .idle
        }
        return .available(release)
    }

    static func currentBundleVersionString() -> String {
        let rawVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
        return normalizedAppVersionString(from: rawVersion) ?? rawVersion
    }

    func refreshDoctor() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let result = await doctorService.runDoctor(tilingIsNeeded: tilingIsNeeded)
        doctorSnapshot = result.snapshot
        prependCommandLogs(result.commandLogs)
        refreshSetupGuidePresentationAfterStateChange()
        // Pinned menus depend on feature disabled/enabled state from doctorSnapshot
        // even when the Shortcuts tab has never been opened.
        rebuildShortcutPresentationCaches()
        lastErrorMessage = nil
        lastActionMessage = nil
        startFeaturesWaitingForAccessibility()
    }

    /// Without this, what needs Accessibility would stay off until the next launch.
    private func startFeaturesWaitingForAccessibility() {
        guard canControlWindows != hadAccessibility else { return }
        hadAccessibility = canControlWindows
        guard hadAccessibility else { return }
        refreshHoldToMoveConfiguration()
        refreshDesktopScrubConfiguration()
        keyboardLayerHealthCheck()
        applyShortcuts()
    }

    func refreshBootstrapSetup() async {
        guard !isRefreshingBootstrap else { return }
        isRefreshingBootstrap = true
        defer { isRefreshingBootstrap = false }

        await repairManagedHelperPromptLoopIfNeeded()
        var result = await bootstrapService.runBootstrapChecks()
        result = await bootstrapResultAfterAutomaticManagedHelperInstallIfNeeded(result)
        result = await bootstrapResultAfterAutomaticManagedHelperStartIfNeeded(result)
        bootstrapSnapshot = result.snapshot
        helperBinaries = result.helperBinaries
        updateWindowControlStartFailures(using: result.snapshot)
        managedHelperInstallState = result.managedHelperInstallState
        prependCommandLogs(result.commandLogs)
        megamapScreenRecordingAuthorized = megamapCaptureService.screenRecordingAuthorized()
        refreshSetupGuidePresentationAfterStateChange()

        // An upgrade restarts yabai, so it waits until that can start cleanly.
        if managedHelperAutoUpgradeTask == nil,
           !isLaunchingSetupInstaller,
           !LoginSession.blocksHelperStart,
           ManagedHelperService.shared.managedHelpersNeedUpgrade(currentState: result.managedHelperInstallState) {
            managedHelperAutoUpgradeTask = Task { [weak self] in
                guard let self else { return }
                let upgradeResult = await ManagedHelperService.shared.installBundledHelpers(helpersInUse: self.helpersInUse)
                self.managedHelperInstallState = upgradeResult.installState
                self.prependCommandLogs(upgradeResult.commandLogs.reversed())
                if let errorMessage = upgradeResult.errorMessage {
                    self.lastErrorMessage = errorMessage
                    self.lastActionMessage = nil
                }
                self.managedHelperAutoUpgradeTask = nil
                await self.refreshBootstrapSetup()
                await self.refreshDoctor()
            }
        }
    }

    func acknowledgeInitialStatusIfNeeded() {
        if !hasAcknowledgedInitialStatus {
            hasAcknowledgedInitialStatus = true
        }
    }

    func requestOpenPage(_ page: TilePilotPage) {
        requestedPage = page
    }

    func requestOpenCommandLog() {
        isCommandLogRequested = true
        requestedPage = .general
    }

    func requestOpenFile(path: String, line: Int? = nil) {
        let expanded = NSString(string: path).expandingTildeInPath
        requestedFileEditorTarget = EditorTarget(path: expanded, line: line)
        requestedPage = .configFiles
    }

    func consumeRequestedPage() -> TilePilotPage? {
        defer { requestedPage = nil }
        return requestedPage
    }

    func consumeCommandLogRequest() -> Bool {
        guard isCommandLogRequested else { return false }
        isCommandLogRequested = false
        return true
    }

    func consumeRequestedFileEditorTarget() -> EditorTarget? {
        defer { requestedFileEditorTarget = nil }
        return requestedFileEditorTarget
    }

    func consumeShouldStartOnSetupPage() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: AppModel.initialSetupLandingShownDefaultsKey) {
            return false
        }
        defaults.set(true, forKey: AppModel.initialSetupLandingShownDefaultsKey)
        return true
    }

    func publishLiveStateSnapshotIfNeeded(_ snapshot: LiveStateSnapshot? = nil, force: Bool = false) {
        let target = snapshot ?? latestLiveStateSnapshot
        // A page that just opened shows what is known. After that, updates wait until it can be seen.
        guard force ? hasOpenTilePilotWindow : hasOnScreenTilePilotWindow else { return }
        if !force {
            guard let minimumInterval = liveStateUIPublishMinimumInterval(for: currentVisiblePage) else { return }
            if minimumInterval > 0,
               let lastLiveStateUIPublishAt,
               Date().timeIntervalSince(lastLiveStateUIPublishAt) < minimumInterval {
                return
            }
        }
        guard liveStateSnapshot != target else { return }
        liveStateSnapshot = target
        lastLiveStateUIPublishAt = Date()
    }

    func publishLatestLiveStateForCurrentPage(force: Bool = false) {
        publishLiveStateSnapshotIfNeeded(latestLiveStateSnapshot ?? liveStateSnapshot, force: force)
    }

    /// Refreshes once a burst of window events settles, instead of waiting for the next poll.
    /// Apps announce a window before it is on screen and a close before it is gone, and nothing
    /// announces the end of those animations, so later looks pick that up.
    func refreshLiveStateSoon() {
        windowEventRefreshTask?.cancel()
        // An app that keeps sending events (popups while typing) gets at most two refreshes a second.
        let sinceLast = Int(Date().timeIntervalSince(lastWindowEventRefreshAt) * 1000)
        let firstDelay = max(150, 500 - sinceLast)
        windowEventRefreshTask = Task { [weak self] in
            // App Nap would stretch the short waits below.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Window event")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            for (look, delay) in [firstDelay, 150, 600].enumerated() {
                try? await Task.sleep(for: .milliseconds(delay))
                guard let self else { return }
                while self.isRefreshingLiveState, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled else { return }
                // Only the first look counts toward the limit; the follow-ups belong to the same burst.
                if look == 0 {
                    self.lastWindowEventRefreshAt = Date()
                }
                await self.refreshLiveState()
            }
        }
    }

    func refreshLiveState() async {
        guard !isRefreshingLiveState else { return }
        // A key press may wait for this, but what it finds on the side is no answer to it.
        await Self.$notesFailures.withValue(false) { await performLiveStateRefresh() }
    }

    private func performLiveStateRefresh() async {
        isRefreshingLiveState = true
        defer { isRefreshingLiveState = false }

        recordRuntimeBurst(.liveStateRefresh)
        mutateRuntimeDiagnostics { $0.liveStateRefreshCount += 1 }
        let previousSnapshot = latestLiveStateSnapshot ?? liveStateSnapshot
        let layoutChanges = desktopLayoutChangeCount
        let poll = await liveStateService.pollLiveState(includingTiling: RunningYabai.isRunning)
        let snapshot = makeLiveStateSnapshot(from: poll)
        latestLiveStateSnapshot = snapshot
        if soloWindowID != nil { soloWindow.reconcile(snapshot) }
        backdrop.reconcile(snapshot)
        let contentSignature = liveStateContentSignature(for: snapshot)
        _ = reconcileWorkSetScopesIfNeeded(using: snapshot, contentSignature: contentSignature)
        rebuildWorkSetRuntimeCaches(using: snapshot, contentSignature: contentSignature)
        // A layout that changed since then is newer than what this snapshot shows.
        if layoutChanges == desktopLayoutChangeCount, await yabaiIsReadyToTile() {
            await applyPersistedDesktopTilingPreferencesIfNeeded(using: snapshot)
        }
        if desktopBeingTiled == nil { await returnYabaiSettings() }
        await matchYabaiToTiling()
        await applyWorkAreaRuntimeIfNeeded(using: snapshot)
        if lastLiveStateContentSignature == contentSignature {
            recordRuntimeBurst(.unchangedPoll)
            mutateRuntimeDiagnostics { $0.liveStateUnchangedPollCount += 1 }
            if hasVisibleWindowBadgePanels {
                refreshWindowBadgesIfNeeded(forceRepair: true, contentSignature: contentSignature)
            }
            updateRuntimeDiagnosticsMode()
            await enforceKeepOnTopPoliciesIfNeeded(for: snapshot)
            return
        }
        lastLiveStateContentSignature = contentSignature
        recordRuntimeBurst(.liveStatePublish)
        mutateRuntimeDiagnostics { $0.liveStatePublishedCount += 1 }
        updateOverviewCachesForCurrentVisibility(with: snapshot)
        publishLiveStateSnapshotIfNeeded(snapshot)
        if currentVisiblePage == .actions, !workSets.isEmpty || !windowLayoutTemplates.isEmpty {
            rebuildShortcutPresentationCaches()
        }
        refreshWindowBadgesIfNeeded(contentSignature: contentSignature)
        updateRuntimeDiagnosticsMode()
        await applyForegroundPolicyTransitions(previous: previousSnapshot, current: snapshot)
        await enforceKeepOnTopPoliciesIfNeeded(for: snapshot)
    }

    func refreshShortcuts() async {
        guard !isRefreshingShortcuts else { return }
        isRefreshingShortcuts = true
        defer { isRefreshingShortcuts = false }

        let result = await shortcutEntryLoader.loadShortcuts()
        let visibleEntries = result.entries.filter { !isDeprecatedHiddenShortcut($0) }
        shortcutEntries = visibleEntries.sorted {
            if $0.category != $1.category { return $0.category < $1.category }
            if $0.combo != $1.combo { return $0.combo < $1.combo }
            return $0.sourceLine < $1.sourceLine
        }
        // A file that is gone for a moment, as when it's being replaced, costs nobody their pins and order.
        if result.wasRead { prunePinnedShortcutKeysToLoadedEntries() }
        scriptHeaderDescriptionCache.removeAll()
        // Problems with single lines come from what TilePilot listens for.
        if shortcutFile == nil { shortcutParseIssues = result.issues }
        migrateLegacyPinnedShortcutsToFeaturePins()
        // Menu-bar and badge context menus depend on these rows even before the
        // Shortcuts tab is opened, so keep the model cache warm on load.
        rebuildShortcutPresentationCaches()
        // Checked against the rows just built: against older or empty ones, it would drop saved positions.
        if result.wasRead { reconcileShortcutsCustomOrderIDsToCurrentItems() }
        await refreshEditableFiles()
    }

    func toggleWindowBadgeOverlay() {
        setWindowBadgeOverlayEnabled(!showWindowBadgeOverlay)
        lastActionMessage = showWindowBadgeOverlay ? "Window badges enabled." : "Window badges disabled."
        lastErrorMessage = nil
    }

    func toggleWindowOutlineOverlay() {
        setWindowOutlineOverlayEnabled(!showWindowOutlineOverlay)
        lastActionMessage = showWindowOutlineOverlay ? "Window outline overlay enabled." : "Window outline overlay disabled."
        lastErrorMessage = nil
    }

    func shortcutExplanation(_ entry: ShortcutEntry) -> String {
        if let feature = featureDefinition(for: entry) {
            return feature.description
        }
        return shortcutExplanation(command: entry.command)
    }

    func shortcutTitle(_ entry: ShortcutEntry) -> String {
        cachedShortcutTitleByStableKey[entry.stableKey] ?? shortcutTitle(for: entry)
    }

    func shortcutSecondaryText(_ entry: ShortcutEntry) -> String? {
        if let cached = cachedShortcutSecondaryByStableKey[entry.stableKey] {
            return cached
        }
        let title = shortcutTitle(entry)
        let explanation = shortcutExplanation(entry)
        if normalizedShortcutCopy(title) == normalizedShortcutCopy(explanation) {
            return nil
        }
        return explanation
    }

    func updateManagedConfigDraft(_ newValue: String) {
        managedConfigDraft = newValue
        recomputeConfigDiffPreview()
    }

    func persistPinnedShortcutKeys() {
        UserDefaults.standard.set(pinnedShortcutKeys, forKey: AppModel.pinnedShortcutsDefaultsKey)
    }

    func persistPinnedDirectionalGroupIDs() {
        UserDefaults.standard.set(pinnedDirectionalGroupIDs, forKey: AppModel.pinnedDirectionalGroupsDefaultsKey)
    }

    func persistPinnedFeatureControlIDs() {
        UserDefaults.standard.set(pinnedFeatureControlIDs, forKey: AppModel.pinnedFeatureControlsDefaultsKey)
    }

    func persistShortcutsCustomOrderIDs() {
        UserDefaults.standard.set(shortcutsCustomOrderIDs, forKey: AppModel.shortcutsCustomOrderDefaultsKey)
    }

    private func migrateLegacyPinnedShortcutsToFeaturePins() {
        guard !pinnedShortcutKeys.isEmpty else { return }

        var remainingLegacy: [String] = []
        var migrated = false
        for key in pinnedShortcutKeys {
            guard let entry = shortcutEntries.first(where: { $0.stableKey == key }) else {
                remainingLegacy.append(key)
                continue
            }
            guard let featureID = featureDefinition(for: entry)?.id else {
                remainingLegacy.append(key)
                continue
            }
            if !pinnedFeatureControlIDs.contains(featureID.rawValue) {
                pinnedFeatureControlIDs.append(featureID.rawValue)
            }
            migrated = true
        }

        pinnedShortcutKeys = Array(NSOrderedSet(array: remainingLegacy)) as? [String] ?? remainingLegacy
        pinnedFeatureControlIDs = Array(NSOrderedSet(array: pinnedFeatureControlIDs)) as? [String] ?? pinnedFeatureControlIDs

        if migrated {
            persistPinnedShortcutKeys()
            persistPinnedFeatureControlIDs()
        }
    }

    private func prunePinnedShortcutKeysToLoadedEntries() {
        guard !pinnedShortcutKeys.isEmpty else { return }
        let knownKeys = Set(shortcutEntries.map(\.stableKey))
        let pruned = pinnedShortcutKeys.filter { knownKeys.contains($0) }
        guard pruned != pinnedShortcutKeys else { return }
        pinnedShortcutKeys = pruned
        persistPinnedShortcutKeys()
    }

    private func isDeprecatedHiddenShortcut(_ entry: ShortcutEntry) -> Bool {
        // Space-relief was an old experimental idea and should no longer appear in TilePilot UI.
        entry.command.lowercased().contains("space-relief.sh")
    }

    func directionalShortcutBinding(for entry: ShortcutEntry) -> DirectionalShortcutBinding? {
        let c = entry.command.lowercased()

        if let direction = directionalCardinalDirection(
            from: c,
            west: "yabai -m window --focus west",
            east: "yabai -m window --focus east",
            north: "yabai -m window --focus north",
            south: "yabai -m window --focus south"
        ) {
            return DirectionalShortcutBinding(group: .focusWindow, direction: direction, entry: entry)
        }
        if let direction = directionalCardinalDirection(
            from: c,
            west: "yabai -m window --warp west",
            east: "yabai -m window --warp east",
            north: "yabai -m window --warp north",
            south: "yabai -m window --warp south"
        ) {
            return DirectionalShortcutBinding(group: .moveWindow, direction: direction, entry: entry)
        }
        if let direction = directionalCardinalDirection(
            from: c,
            west: "yabai -m window --swap west",
            east: "yabai -m window --swap east",
            north: "yabai -m window --swap north",
            south: "yabai -m window --swap south"
        ) {
            return DirectionalShortcutBinding(group: .swapWindow, direction: direction, entry: entry)
        }
        if c.contains("yabai -m window --resize left:") { return DirectionalShortcutBinding(group: .resizeWindow, direction: .left, entry: entry) }
        if c.contains("yabai -m window --resize right:") { return DirectionalShortcutBinding(group: .resizeWindow, direction: .right, entry: entry) }
        if c.contains("yabai -m window --resize top:") { return DirectionalShortcutBinding(group: .resizeWindow, direction: .up, entry: entry) }
        if c.contains("yabai -m window --resize bottom:") { return DirectionalShortcutBinding(group: .resizeWindow, direction: .down, entry: entry) }

        return nil
    }

    private func directionalCardinalDirection(
        from command: String,
        west: String,
        east: String,
        north: String,
        south: String
    ) -> DirectionalShortcutDirection? {
        if command.contains(north) { return .up }
        if command.contains(west) { return .left }
        if command.contains(south) { return .down }
        if command.contains(east) { return .right }
        return nil
    }

    var isWindowBehaviorDraftDirty: Bool {
        windowBehaviorPolicyDraft != originalWindowBehaviorPolicy
    }

    var isAppRuleListApplyRequired: Bool {
        let stagedNeverKeys = Set(stagedNeverTileApps.map(normalizedAppRuleKey))
        let stagedAlwaysKeys = Set(stagedAlwaysTileApps.map(normalizedAppRuleKey))
        let savedNeverKeys = Set(windowBehaviorPolicyDraft.neverTileApps.map(normalizedAppRuleKey))
        let savedAlwaysKeys = Set(windowBehaviorPolicyDraft.alwaysTileApps.map(normalizedAppRuleKey))
        return stagedNeverKeys != savedNeverKeys || stagedAlwaysKeys != savedAlwaysKeys
    }

    func featureDefinition(forActionID actionID: TilePilotActionID) -> FeatureDefinition? {
        featureDefinitions.first(where: { $0.actionID == actionID })
    }

    enum FloatingBringReason {
        case manualAll
        case manualFlagged
        case autoTransition
        case floatToggle
        case autoEnforce
    }

    private func applyForegroundPolicyTransitions(previous: LiveStateSnapshot?, current: LiveStateSnapshot) async {
        await keepOnTopCoordinator.applyForegroundPolicyTransitions(on: self, previous: previous, current: current)
    }

    private func enforceKeepOnTopPoliciesIfNeeded(for snapshot: LiveStateSnapshot) async {
        guard keepOnTopEnforcementEnabled else { return }
        guard hasActiveKeepOnTopWindows else { return }
        recordRuntimeBurst(.keepOnTopEnforcement)
        mutateRuntimeDiagnostics { $0.keepOnTopEnforcementPassCount += 1 }
        await keepOnTopCoordinator.enforceKeepOnTopPoliciesIfNeeded(on: self, snapshot: snapshot)
    }

    func activeSpaceIndex(in snapshot: LiveStateSnapshot) -> Int? {
        snapshot.windows.first(where: \.focused)?.space
            ?? snapshot.spaces.first(where: \.focused)?.index
            ?? snapshot.spaces.first(where: \.visible)?.index
    }

    func bringFloatingWindowsToFrontCurrentDesktop(
        flaggedOnly: Bool,
        reason: FloatingBringReason,
        bypassCooldown: Bool,
        mayFocus: Bool = true
    ) async {
        await keepOnTopCoordinator.bringFloatingWindowsToFrontCurrentDesktop(
            on: self,
            flaggedOnly: flaggedOnly,
            reason: reason,
            bypassCooldown: bypassCooldown,
            mayFocus: mayFocus
        )
    }

    func raiseWindowOnly(
        windowID: Int,
        targetSpace: Int?,
        bypassCooldown: Bool = false,
        allowFocusFallback: Bool = false
    ) async -> Bool {
        await keepOnTopCoordinator.raiseWindowOnly(
            on: self,
            windowID: windowID,
            targetSpace: targetSpace,
            bypassCooldown: bypassCooldown,
            allowFocusFallback: allowFocusFallback
        )
    }

    func bringWindowToFront(windowID: Int) async {
        await keepOnTopCoordinator.bringWindowToFront(on: self, windowID: windowID)
    }

    func matchingActionID(forShortcutIntentKey intentKey: String) -> TilePilotActionID? {
        TilePilotActionID.allCases.first { actionIntentKey(for: $0) == intentKey }
    }

    func actionIntentKey(for actionID: TilePilotActionID) -> String {
        switch actionID {
        case .balanceSpace:
            return "space-balance"
        case .layoutBSPAndBalance:
            return "space-layout-bsp-balance"
        case .layoutStack:
            return "space-layout-stack"
        case .toggleFloat:
            return "window-toggle-float"
        case .focusWest:
            return "window-focus-west"
        case .focusEast:
            return "window-focus-east"
        case .focusNorth:
            return "window-focus-north"
        case .focusSouth:
            return "window-focus-south"
        case .fillWorkArea:
            return "window-fill-work-area"
        }
    }

    func shortcutIntentKey(for entry: ShortcutEntry) -> String {
        let c = FeatureCommandNormalizer.desktopEquivalent(entry.command).lowercased()

        if c.contains("yabai -m window --space"), c.contains("yabai -m space --focus"),
           let target = firstInteger(after: "--space", in: c) ?? firstInteger(after: "--focus", in: c) {
            return "window-space-focus-\(target)"
        }
        if c.contains("yabai -m window --space"),
           let target = firstInteger(after: "--space", in: c) {
            return "window-space-\(target)"
        }
        if c.contains("yabai -m space --focus"),
           let target = firstInteger(after: "--focus", in: c) {
            return "space-focus-\(target)"
        }
        if c.contains("yabai -m window --toggle float") { return "window-toggle-float" }
        if c.contains("yabai -m window --focus west") { return "window-focus-west" }
        if c.contains("yabai -m window --focus east") { return "window-focus-east" }
        if c.contains("yabai -m window --focus north") { return "window-focus-north" }
        if c.contains("yabai -m window --focus south") { return "window-focus-south" }
        if c.contains("yabai -m window --warp west") { return "window-warp-west" }
        if c.contains("yabai -m window --warp east") { return "window-warp-east" }
        if c.contains("yabai -m window --warp north") { return "window-warp-north" }
        if c.contains("yabai -m window --warp south") { return "window-warp-south" }
        if c.contains("yabai -m window --resize left:") { return "window-resize-left" }
        if c.contains("yabai -m window --resize right:") { return "window-resize-right" }
        if c.contains("yabai -m window --resize top:") { return "window-resize-up" }
        if c.contains("yabai -m window --resize bottom:") { return "window-resize-down" }
        if c.contains("yabai -m space --layout bsp"), c.contains("yabai -m space --balance") { return "space-layout-bsp-balance" }
        if c.contains("yabai -m space --layout stack") { return "space-layout-stack" }
        if c.contains("yabai -m space --balance") { return "space-balance" }
        if c.contains("yabai -m space --rotate") {
            if let degrees = firstInteger(after: "--rotate", in: c) {
                return "space-rotate-\(degrees)"
            }
            return "space-rotate"
        }
        if c.contains("yabai -m window --swap west") { return "window-swap-west" }
        if c.contains("yabai -m window --swap east") { return "window-swap-east" }
        if c.contains("yabai -m window --swap north") { return "window-swap-north" }
        if c.contains("yabai -m window --swap south") { return "window-swap-south" }
        if c.contains("yabai -m display --focus") { return "display-focus" }
        if c.contains("yabai -m window --display") { return "window-display" }
        if c.contains("skhd -k") { return "macro-\(entry.stableKey)" }
        if c.contains("osascript") { return "automation-\(entry.stableKey)" }

        return "shortcut-\(entry.stableKey)"
    }

    /// The category for a line in skhdrc. Lines TilePilot doesn't recognize stay together as the user's own.
    func unifiedGroup(for entry: ShortcutEntry) -> UnifiedControlGroup {
        let c = normalizedFeatureMatchCommand(FeatureCommandNormalizer.desktopEquivalent(entry.command).lowercased())
        func mentions(_ parts: String...) -> Bool { parts.contains { c.contains($0) } }

        if directionalShortcutBinding(for: entry) != nil { return .keyboardTiling }
        if mentions("yabai -m window --space", "yabai -m space --focus", "yabai -m display --focus", "yabai -m window --display") {
            return .desktops
        }
        if mentions("yabai -m window --toggle float") { return .focusedWindow }
        if mentions("yabai -m space --balance", "yabai -m space --layout", "yabai -m space --rotate") { return .tilingLayout }
        // A line for a deleted template or Work Set stays where its shortcut used to be.
        if mentions("tilepilot://feature/template.") { return .templates }
        if mentions("tilepilot://feature/workset.") { return .workSets }
        return .custom
    }

    func unifiedGroup(forActionCategory category: String) -> UnifiedControlGroup {
        switch category {
        case "Layouts":
            return .tilingLayout
        case "Focus":
            return .keyboardTiling
        default:
            return .focusedWindow
        }
    }

    func makeLiveStateSnapshot(from poll: LiveStatePollResult) -> LiveStateSnapshot {
        if let state = poll.state {
            return LiveStateSnapshot(
                displays: state.displays,
                spaces: state.spaces,
                windows: state.windows,
                fallbackDisplays: [],
                source: .live,
                lastUpdatedAt: poll.timestamp,
                lastErrorMessage: poll.errorMessage,
                windowServerLooksTransformed: state.windowServerLooksTransformed,
                tilingIsLive: state.tilingIsLive
            )
        }
        return LiveStateSnapshot(
            displays: poll.fallbackDisplays.enumerated().map { index, item in
                DisplayState(
                    id: Int(item.id) ?? (index + 1),
                    name: item.name,
                    frameX: 0,
                    frameY: 0,
                    frameW: 0,
                    frameH: 0,
                    focused: false,
                    windowCount: item.windowCount,
                    source: .fallback
                )
            },
            spaces: [],
            windows: [],
            fallbackDisplays: poll.fallbackDisplays,
            source: .fallback,
            lastUpdatedAt: poll.timestamp,
            lastErrorMessage: poll.errorMessage
        )
    }

    private func rebuildOverviewCaches(from snapshot: LiveStateSnapshot) {
        overviewDisplayPreviews = buildOverviewPreviews(from: snapshot)
        overviewDisplaySections = OverviewSectionsBuilder.build(snapshot: snapshot) { window in
            self.isOverviewExcludedWindow(window, in: snapshot)
        }
        overviewCachesDirty = false
        recordRuntimeBurst(.overviewCacheRebuild)
        mutateRuntimeDiagnostics { $0.overviewCacheRebuildCount += 1 }
    }

    func rebuildShortcutPresentationCaches() {
        cachedFeatureControlRows = buildFeatureControlRows(from: buildUnifiedControlRows())
        cachedFeatureControlRowByShortcutStableKey = Dictionary(
            cachedFeatureControlRows.compactMap { row in
                row.shortcutEntry.map { ($0.stableKey, row) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        cachedFeatureControlRowByFeatureID = Dictionary(
            cachedFeatureControlRows.compactMap { row in
                row.featureID.map { ($0.rawValue, row) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        // Lines outside the one a row shows still run the action; the row lists them.
        cachedOtherShortcutEntriesByFeatureID = Dictionary(grouping: shortcutEntries.sorted { $0.sourceLine < $1.sourceLine }.compactMap { entry in
            featureDefinition(for: entry).map { ($0.id.rawValue, entry) }
        }.filter { id, entry in
            cachedFeatureControlRowByFeatureID[id]?.shortcutEntry?.stableKey != entry.stableKey
        }, by: \.0).mapValues { $0.map(\.1) }
        cachedShortcutTitleByStableKey = Dictionary(
            shortcutEntries.map { ($0.stableKey, shortcutTitle(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        cachedShortcutSecondaryByStableKey = Dictionary(
            shortcutEntries.map { entry in
                let title = cachedShortcutTitleByStableKey[entry.stableKey] ?? shortcutTitle(for: entry)
                let explanation = shortcutExplanation(entry)
                let secondary = normalizedShortcutCopy(title) == normalizedShortcutCopy(explanation) ? nil : explanation
                return (entry.stableKey, secondary)
            },
            uniquingKeysWith: { first, _ in first }
        )
        cachedShortcutComboWordsByStableKey = Dictionary(
            shortcutEntries.map { ($0.stableKey, parseShortcutComboDisplay($0.combo).words) },
            uniquingKeysWith: { first, _ in first }
        )
        cachedShortcutComboSymbolsSpacedByStableKey = Dictionary(
            shortcutEntries.map { ($0.stableKey, parseShortcutComboDisplay($0.combo).symbolsSpaced) },
            uniquingKeysWith: { first, _ in first }
        )
        cachedFlatShortcutsOrderRankByID = buildFlatShortcutsOrderRankByID()
        let previousPins = cachedPinnedShortcutContextItems.map(\.id)
        cachedPinnedShortcutContextItems = buildPinnedShortcutContextItems(
            orderRank: cachedFlatShortcutsOrderRankByID,
            pinnedFeatureRows: buildPinnedFeatureControlRows(orderRank: cachedFlatShortcutsOrderRankByID),
            pinnedDirectionalBindings: buildPinnedDirectionalGroupBindings(orderRank: cachedFlatShortcutsOrderRankByID),
            pinnedEntries: buildPinnedShortcutEntries(orderRank: cachedFlatShortcutsOrderRankByID)
        )
        // A badge can stay on the same window while its context menu changes.
        if previousPins != cachedPinnedShortcutContextItems.map(\.id) {
            windowBadgeOverlayRefreshSubject.send()
        }
        shortcutPresentationCachesDirty = false
        recordRuntimeBurst(.shortcutsCacheRebuild)
        mutateRuntimeDiagnostics { $0.shortcutsCacheRebuildCount += 1 }
    }

    func ensureOverviewCachesIfNeeded() {
        publishLiveStateSnapshotIfNeeded(force: true)
        guard overviewCachesDirty, let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot else { return }
        guard hasOpenTilePilotWindow, currentVisiblePage == .tiling else { return }
        rebuildOverviewCaches(from: snapshot)
    }

    func ensureShortcutPresentationCachesIfNeeded() {
        publishLiveStateSnapshotIfNeeded(force: true)
        guard shortcutPresentationCachesDirty else { return }
        guard hasOpenTilePilotWindow, currentVisiblePage == .actions else { return }
        rebuildShortcutPresentationCaches()
    }

    func invalidateOverviewCaches() {
        overviewCachesDirty = true
    }

    /// Shows the last known windows on the current page, then looks again. For when the main window opens or
    /// is uncovered: a covered page gets nothing new, and polls say nothing until a window changes again.
    func bringCurrentPageUpToDate() {
        ensureOverviewCachesIfNeeded()
        ensureShortcutPresentationCachesIfNeeded()
        refreshLiveStateSoon()
    }

    private func updateOverviewCachesForCurrentVisibility(with snapshot: LiveStateSnapshot) {
        if hasOnScreenTilePilotWindow && currentVisiblePage == .tiling {
            rebuildOverviewCaches(from: snapshot)
        } else {
            invalidateOverviewCaches()
        }
    }

    private func refreshWindowBadgesIfNeeded(forceRepair: Bool = false, contentSignature: String? = nil) {
        guard showWindowBadgeOverlay || showWindowOutlineOverlay else {
            lastWindowBadgeRefreshSignature = nil
            refreshWindowBadges(forceRepair: forceRepair, contentSignature: contentSignature)
            return
        }
        guard hasActiveOverlayConsumer else {
            lastWindowBadgeRefreshSignature = nil
            if !windowBadges.isEmpty {
                windowBadges = []
            }
            if hoveredWindowIDForBadges != nil {
                hoveredWindowIDForBadges = nil
            }
            return
        }
        let signature = currentWindowBadgeRefreshSignature(contentSignature: contentSignature)
        if let signature, signature == lastWindowBadgeRefreshSignature {
            if forceRepair {
                applyWindowBadgeState(windowBadges, hoveredWindowID: hoveredWindowIDForBadges, forcePublish: true)
            }
            return
        }
        refreshWindowBadges(forceRepair: forceRepair, contentSignature: contentSignature)
    }

    var hasActiveOverlayConsumer: Bool {
        // Badge/outline overlays are a first-class runtime surface even when
        // TilePilot is not the active app. If we require an already-visible
        // panel before refreshing them, background overlays can get stuck off
        // forever after a transient disappearance.
        showWindowBadgeOverlay || showWindowOutlineOverlay || hasVisibleTilePilotWindow || hasVisibleWindowBadgePanels
    }

    var hasVisibleWindowBadgePanels = false

    func setHasVisibleWindowBadgePanels(_ value: Bool) {
        guard hasVisibleWindowBadgePanels != value else { return }
        hasVisibleWindowBadgePanels = value
    }

    func recordRuntimeBurst(_ source: RuntimeBurstSource) {
        let now = Date()
        let cutoff = now.addingTimeInterval(-10)
        for key in RuntimeBurstSource.allCases {
            runtimeBurstSamples[key] = (runtimeBurstSamples[key] ?? []).filter { $0 >= cutoff }
        }
        runtimeBurstSamples[source, default: []].append(now)
        mutateRuntimeDiagnostics { diagnostics in
            diagnostics.recentLiveStateRefreshCount = runtimeBurstSamples[.liveStateRefresh]?.count ?? 0
            diagnostics.recentLiveStatePublishedCount = runtimeBurstSamples[.liveStatePublish]?.count ?? 0
            diagnostics.recentLiveStateUnchangedPollCount = runtimeBurstSamples[.unchangedPoll]?.count ?? 0
            diagnostics.recentOverviewCacheRebuildCount = runtimeBurstSamples[.overviewCacheRebuild]?.count ?? 0
            diagnostics.recentShortcutsCacheRebuildCount = runtimeBurstSamples[.shortcutsCacheRebuild]?.count ?? 0
            diagnostics.recentKeepOnTopEnforcementPassCount = runtimeBurstSamples[.keepOnTopEnforcement]?.count ?? 0
            diagnostics.recentOverlayPanelUpdateCount = runtimeBurstSamples[.overlayUpdate]?.count ?? 0
            diagnostics.dominantBurstSource = dominantBurstSourceTitle()
        }
    }

    private func dominantBurstSourceTitle() -> String {
        let liveStateCount = (runtimeBurstSamples[.liveStateRefresh]?.count ?? 0)
            + (runtimeBurstSamples[.liveStatePublish]?.count ?? 0)
            + (runtimeBurstSamples[.unchangedPoll]?.count ?? 0)
        let overlayCount = runtimeBurstSamples[.overlayUpdate]?.count ?? 0
        let keepOnTopCount = runtimeBurstSamples[.keepOnTopEnforcement]?.count ?? 0
        let uiCount = (runtimeBurstSamples[.overviewCacheRebuild]?.count ?? 0)
            + (runtimeBurstSamples[.shortcutsCacheRebuild]?.count ?? 0)
        let entries = [
            ("Live-state polling", liveStateCount),
            ("Overlay updates", overlayCount),
            ("Keep-on-top enforcement", keepOnTopCount),
            ("UI recomposition", uiCount),
        ].filter { $0.1 > 0 }
        guard let maxValue = entries.map(\.1).max() else { return "Idle" }
        let leaders = entries.filter { $0.1 == maxValue }
        if leaders.count == 1 {
            return leaders[0].0
        }
        return "Mixed"
    }

    func liveStateContentSignature(for snapshot: LiveStateSnapshot) -> String {
        let displays = snapshot.displays.map {
            "\($0.id)|\($0.name)|\($0.frameX)|\($0.frameY)|\($0.frameW)|\($0.frameH)|\($0.focused)|\($0.windowCount)|\($0.source.rawValue)"
        }.joined(separator: "||")
        let spaces = snapshot.spaces.map {
            "\($0.index)|\($0.label ?? "")|\($0.displayId)|\($0.focused)|\($0.visible)|\($0.layout ?? "")|\($0.windowCount)|\($0.source.rawValue)"
        }.joined(separator: "||")
        let windows = snapshot.windows.map {
            "\($0.id)|\($0.pid)|\($0.app)|\($0.space)|\($0.display)|\($0.frameX)|\($0.frameY)|\($0.frameW)|\($0.frameH)|\($0.floating)|\($0.hasAXReference)|\($0.canMove)|\($0.canResize)|\($0.title)|\($0.focused)|\($0.isVisible)|\($0.isMinimized)|\($0.isHidden)|\($0.hasWindowServerMatch)|\($0.source.rawValue)"
        }.joined(separator: "||")
        let fallbackDisplays = snapshot.fallbackDisplays.map {
            "\($0.id)|\($0.name)|\($0.windowCount)|\($0.source.rawValue)"
        }.joined(separator: "||")
        return [
            snapshot.source.rawValue,
            snapshot.tilingIsLive ? "1" : "0",
            snapshot.lastErrorMessage ?? "",
            displays,
            spaces,
            windows,
            fallbackDisplays,
        ].joined(separator: "###")
    }

    func currentKeepOnTopEnforcementIntervalSeconds() -> Double {
        guard runtimeActivityMode.includesKeepOnTopWork else { return 0 }
        var interval = performanceKeepOnTopEnforcementSeconds
        if performanceFastLiveRefreshEnabled {
            interval = min(interval, 0.8)
        }
        return interval
    }

    private func liveStateUIPublishMinimumInterval(for page: TilePilotPage) -> TimeInterval? {
        switch page {
        case .tiling:
            return 0
        case .templates, .workSets, .workArea:
            return 1.0
        case .focus, .mouse, .actions, .keyboardLayers, .general, .configFiles:
            return nil
        }
    }
}
