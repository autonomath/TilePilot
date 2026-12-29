import Foundation

@MainActor
extension AppModel {
    var setupChecklistItems: [SetupCheckItem] {
        bootstrapSnapshot?.items ?? []
    }

    var systemCheckRows: [SystemCheckRow] {
        let setupByID = Dictionary(uniqueKeysWithValues: setupChecklistItems.map { ($0.id, $0) })
        let capabilityByKey = Dictionary(uniqueKeysWithValues: (doctorSnapshot?.capabilities ?? []).map { ($0.key, $0) })
        let missionControlChecks = doctorSnapshot?.missionControlChecks ?? []

        let bundledHelpers = setupByID["bundled-helpers"]
        let yabaiBinarySetup = setupByID["yabai-binary"]
        let yabaiServiceSetup = setupByID["helper-service-yabai"]
        let startAtLogonSetup = setupByID["start-at-logon"]
        let accessibilitySetup = setupByID["accessibility-permission"]

        let yabaiBinaryCap = capabilityByKey["yabai-binary"]
        let yabaiDaemonCap = capabilityByKey["yabai-daemon"]
        let yabaiQueryCap = capabilityByKey["yabai-query"]
        let accessibilityCap = capabilityByKey["accessibility"]
        let screenRecordingAuthorized = megamapCaptureService.screenRecordingAuthorized()
        var rows: [SystemCheckRow] = []

        let yabaiInstallStatus = mergedSystemStatus([
            mappedSystemStatus(from: yabaiBinarySetup?.state),
            mappedSystemStatus(from: yabaiBinaryCap?.status),
        ])
        let yabaiNote = yabaiInstallStatus == .good ? externalHelperNote(for: .yabai) : nil
        rows.append(SystemCheckRow(
            id: "yabai-installed",
            title: "Tiling Component Installed",
            detail: yabaiNote?.detail ?? firstDetail(
                yabaiBinaryCap?.message,
                yabaiBinarySetup?.detail,
                bundledHelpers?.detail,
                fallback: "TilePilot uses yabai to tile windows. The packaged app installs this automatically."
            ),
            status: yabaiNote?.isOlderThanBundled == true ? .notice : yabaiInstallStatus,
            actions: installRowActions(status: yabaiInstallStatus, note: yabaiNote)
        ))

        // yabai being off is fine while nothing is tiled.
        let yabaiRunningStatus = tilingIsNeeded
            ? mergedSystemStatus([
                mappedSystemStatus(from: yabaiServiceSetup?.state),
                mappedSystemStatus(from: yabaiDaemonCap?.status),
                mappedSystemStatus(from: yabaiQueryCap?.status),
            ])
            : .good
        let yabaiRunningActions: [SystemCheckAction]
        if yabaiInstallStatus != .good {
            yabaiRunningActions = [.installDependencies, .recheck]
        } else {
            yabaiRunningActions = yabaiRunningStatus == .good ? [.recheck] : [.startYabai, .restartYabai, .recheck]
        }
        rows.append(SystemCheckRow(
            id: "yabai-running",
            title: tilingIsNeeded ? "Tiling Running" : "Tiling Not in Use",
            detail: firstDetail(
                yabaiQueryCap?.message,
                yabaiDaemonCap?.message,
                tilingIsNeeded ? yabaiServiceSetup?.detail : nil,
                fallback: tilingIsNeeded ? "Start yabai so it can tile windows." : "yabai runs only while a desktop is tiled."
            ),
            status: yabaiRunningStatus,
            actions: yabaiRunningActions
        ))

        rows.append(SystemCheckRow(
            id: "shortcuts",
            title: "Keyboard Shortcuts",
            detail: shortcutListening.summary,
            status: shortcutListening.checkStatus,
            actions: (shortcutListening.otherListener == nil ? [] : [.stopOtherListener])
                + [shortcutListening.helperTakesAll ? .listenWithTilePilot : .listenWithSkhdZig, .recheck]
        ))

        let startAtLogonStatus = mappedSystemStatus(from: startAtLogonSetup?.state) ?? .notice
        rows.append(SystemCheckRow(
            id: "start-at-logon",
            title: "Start TilePilot at Logon",
            detail: firstDetail(
                startAtLogonSetup?.detail,
                fallback: "Recommended so TilePilot appears in the menu bar after sign-in."
            ),
            status: startAtLogonStatus,
            actions: startAtLogonStatus == .good
                ? [.openLoginItemsSettings, .recheck]
                : [.enableStartAtLogon, .openLoginItemsSettings, .recheck]
        ))

        let rawAccessibilityStatus = mergedSystemStatus([
            mappedSystemStatus(from: accessibilitySetup?.state),
            mappedSystemStatus(from: accessibilityCap?.status),
        ])
        let accessibilityStatus: SystemCheckStatus = rawAccessibilityStatus == .good ? .good : .error
        rows.append(SystemCheckRow(
            id: "accessibility",
            title: "Accessibility Access",
            detail: firstDetail(
                accessibilityCap?.message,
                accessibilitySetup?.detail,
                fallback: "TilePilot needs Accessibility access to see and move windows."
            ),
            status: accessibilityStatus,
            actions: accessibilityStatus == .good ? [.recheck] : [.requestAccessibilityAccess, .openAccessibilitySettings, .recheck]
        ))

        rows.append(SystemCheckRow(
            id: "screen-recording",
            title: "MegaMap Screenshots (Optional)",
            detail: screenRecordingAuthorized
                ? "Enabled for real MegaMap screenshots."
                : "Needed only for real MegaMap screenshots. Ignore this unless you use MegaMap and want real screenshots instead of the fallback preview.",
            status: screenRecordingAuthorized ? .good : .notice,
            actions: screenRecordingAuthorized
                ? [.recheck]
                : [.openScreenRecordingSettings, .recheck]
        ))

        let missionWarningCount = missionControlChecks.filter { $0.status == .warning }.count
        let missionUnknownCount = missionControlChecks.filter { $0.status == .unknown }.count
        let missionStatus: SystemCheckStatus
        if missionWarningCount > 0 {
            missionStatus = .warning
        } else if missionUnknownCount > 0 || missionControlChecks.isEmpty {
            missionStatus = .notice
        } else {
            missionStatus = .good
        }
        let missionDetail: String
        if missionWarningCount > 0 {
            missionDetail = "Optional. Review the checklist only if desktop navigation or desktop scrub behaves unpredictably."
        } else if missionUnknownCount > 0 {
            missionDetail = "TilePilot could not verify one or both values automatically. You can ignore this unless desktop navigation is unreliable."
        } else if missionControlChecks.isEmpty {
            missionDetail = "Optional manual review for desktop navigation behavior."
        } else {
            missionDetail = "The checklist below matches the expected Mission Control values."
        }
        rows.append(SystemCheckRow(
            id: "mission-control",
            title: "Mission Control Settings",
            detail: missionDetail,
            status: missionStatus,
            actions: missionStatus == .good
                ? [.openMissionControlSettings, .recheck]
                : [.openMissionControlSettings, .openMissionControlKeyboardShortcuts, .recheck]
        ))

        let passiveOptionalRowIDs: Set<String> = [
            "screen-recording",
            "mission-control",
            "start-at-logon",
        ]
        return rows.sorted { lhs, rhs in
            let lhsPassiveOptional = passiveOptionalRowIDs.contains(lhs.id)
            let rhsPassiveOptional = passiveOptionalRowIDs.contains(rhs.id)
            if lhsPassiveOptional != rhsPassiveOptional {
                return !lhsPassiveOptional
            }
            if lhs.status.severityRank != rhs.status.severityRank {
                return lhs.status.severityRank > rhs.status.severityRank
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    var systemSummaryLine: String {
        switch primarySetupAction {
        case .ready:
            return "Ready"
        case .recheck:
            return "Setup scan needed"
        default:
            return primarySetupAction.summaryTitle
        }
    }

    func performSystemCheckAction(_ action: SystemCheckAction) {
        switch action {
        case .installDependencies:
            performSetupAction(.installHelpers)
        case .useBundledHelpers:
            installManagedHelpers()
        case .startYabai:
            startYabaiBestEffort()
        case .listenWithTilePilot:
            setShortcutsUseHelper(false)
        case .listenWithSkhdZig:
            setShortcutsUseHelper(true)
        case .stopOtherListener:
            stopOtherShortcutListener()
        case .runGuidedSetup:
            presentSetupGuide()
        case .enableStartAtLogon:
            enableStartAtLogon()
        case .openLoginItemsSettings:
            openLoginItemsSettings()
        case .openAccessibilitySettings:
            openAccessibilitySettings()
        case .requestAccessibilityAccess:
            requestAccessibilityAccessPrompt()
        case .requestScreenRecordingAccess:
            requestScreenRecordingAccessPrompt()
        case .openScreenRecordingSettings:
            openScreenRecordingSettings()
        case .fixScriptingAddition:
            runScriptingAdditionRepairInTerminal()
        case .openMissionControlSettings:
            openMissionControlSettings()
        case .openMissionControlKeyboardShortcuts:
            openMissionControlKeyboardShortcuts()
        case .restartYabai:
            restartYabaiBestEffort()
        case .checkForUpdates:
            checkForAppUpdates(manual: true)
        case .openLatestReleasePage:
            openLatestReleasePage()
        case .recheck:
            performSetupAction(.recheck)
        }
    }

    /// Set when TilePilot runs another copy of a helper it bundles.
    func externalHelperNote(for helper: ManagedHelperKind) -> ExternalHelperNote? {
        helperBinaries.first { $0.helper == helper }?.externalNote
    }

    private func installRowActions(status: SystemCheckStatus, note: ExternalHelperNote?) -> [SystemCheckAction] {
        if status != .good {
            return [.installDependencies, .recheck]
        }
        return note == nil ? [.recheck] : [.useBundledHelpers, .recheck]
    }

    private func mappedSystemStatus(from setupState: SetupCheckState?) -> SystemCheckStatus? {
        guard let setupState else { return nil }
        switch setupState {
        case .installed:
            return .good
        case .warning:
            return .warning
        case .missing:
            return .error
        case .unknown:
            return .notice
        }
    }

    private func mappedSystemStatus(from capabilityStatus: CapabilityStatus?) -> SystemCheckStatus? {
        guard let capabilityStatus else { return nil }
        switch capabilityStatus {
        case .available:
            return .good
        case .unknown:
            return .notice
        case .degraded:
            return .warning
        case .unsupported, .blocked:
            return .error
        }
    }

    private func mergedSystemStatus(_ statuses: [SystemCheckStatus?]) -> SystemCheckStatus {
        statuses.compactMap { $0 }.max(by: { $0.severityRank < $1.severityRank }) ?? .notice
    }

    private func firstDetail(_ candidates: String?..., fallback: String) -> String {
        for candidate in candidates {
            guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
            return trimmed
        }
        return fallback
    }
}
