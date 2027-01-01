import Foundation

@MainActor
extension AppModel {
    private var setupGuideItemsByID: [String: SetupCheckItem] {
        Dictionary(uniqueKeysWithValues: setupChecklistItems.map { ($0.id, $0) })
    }

    var missionControlChecklistItems: [MissionControlChecklistItem] {
        buildMissionControlChecklistItems(from: doctorSnapshot?.missionControlChecks ?? [])
    }

    var setupGuideSteps: [SetupGuideStep] {
        let capabilityByKey = Dictionary(uniqueKeysWithValues: (doctorSnapshot?.capabilities ?? []).map { ($0.key, $0) })
        let missionControlChecks = doctorSnapshot?.missionControlChecks ?? []

        let yabaiBinarySetup = setupGuideItemsByID["yabai-binary"]
        let yabaiServiceSetup = setupGuideItemsByID["helper-service-yabai"]
        let startAtLogonSetup = setupGuideItemsByID["start-at-logon"]
        let accessibilitySetup = setupGuideItemsByID["accessibility-permission"]
        let bundledHelpersSetup = setupGuideItemsByID["bundled-helpers"]

        // yabai counts only while something is tiled.
        let tiles = tilingIsNeeded
        let helperNames = helpersInUse.map(\.displayName).joined(separator: " and ")
        let helperInstallStatus = mergedGuideStatus([
            mappedGuideStatus(from: yabaiBinarySetup?.state),
            mappedGuideStatus(from: capabilityByKey["yabai-binary"]?.status),
        ])
        // Only claim TilePilot installed yabai when its own copy is the one running.
        let runsOnlyManagedHelpers = !helperBinaries.isEmpty && helperBinaries.allSatisfy(\.isManaged)
        let externalHelperNotes = ManagedHelperKind.services.compactMap { externalHelperNote(for: $0) }

        let helperDaemonStatus = mergedGuideStatus([
            mappedGuideStatus(from: yabaiServiceSetup?.state),
            mappedGuideStatus(from: capabilityByKey["yabai-daemon"]?.status),
        ])
        let yabaiQueryStatus = mappedGuideStatus(from: capabilityByKey["yabai-query"]?.status)
        let helperServicesStatus = mergedGuideStatus([
            helperDaemonStatus,
            mappedGuideStatus(from: capabilityByKey["yabai-query"]?.status),
        ])
        let helperDaemonsRunning = helperDaemonStatus == .good
        let windowControlNeedsStart = !helperDaemonsRunning
        let windowControlNeedsQueryConfirmation = helperDaemonsRunning && yabaiQueryStatus != .good
        let startFailureAdvice = windowControlNeedsStart
            ? HelperStartFailureDiagnosis.advice(for: windowControlStartFailures)
            : nil
        // yabai quits at launch while Displays have separate Spaces is off.
        let separateSpacesLooksOff = missionControlChecks.contains { $0.key == "spans-displays" && $0.status == .warning }
        let separateSpacesBlocksStart = tiles && windowControlNeedsStart
            && (separateSpacesLooksOff || windowControlStartFailures.contains { $0.reason == .separateSpacesOff })
        let startSecondaryActions: [SystemCheckAction] = (separateSpacesBlocksStart ? [.openMissionControlSettings] : [])
            + [.openAccessibilitySettings, .recheck]

        let accessibilityStatus = mergedGuideStatus([
            mappedGuideStatus(from: accessibilitySetup?.state),
            mappedGuideStatus(from: capabilityByKey["accessibility"]?.status),
        ], defaultStatus: .notice)

        let startAtLogonStatus = mappedGuideStatus(from: startAtLogonSetup?.state) ?? .notice
        let screenRecordingOn = megamapScreenRecordingAuthorized

        let missionControlStatus: SystemCheckStatus
        if missionControlChecks.contains(where: { $0.status == .warning }) {
            missionControlStatus = .warning
        } else if missionControlChecks.isEmpty || missionControlChecks.contains(where: { $0.status == .unknown }) {
            missionControlStatus = .notice
        } else {
            missionControlStatus = .good
        }

        let steps = [
            SetupGuideStep(
                kind: .accessibility,
                category: .essential,
                title: "Allow TilePilot in Accessibility",
                summary: accessibilityStatus == .good
                    ? "TilePilot can see and move windows."
                    : "TilePilot needs Accessibility access to see, move, and focus windows.",
                whyItMatters: "Every window action goes through Accessibility, from templates to Work Sets. Without it, TilePilot can only show where windows are.",
                whatToDo: "Click Request Accessibility Access, then Open System Settings in the macOS prompt, and turn on TilePilot.",
                detail: accessibilityStatus == .good ? "Granted." : "Already on in the list? Turn it off and on again.",
                verificationText: "TilePilot checks again when you come back.",
                status: accessibilityStatus,
                isBlocking: true,
                isSkippable: true,
                primaryAction: accessibilityStatus == .good ? nil : .requestAccessibilityAccess,
                secondaryActions: accessibilityStatus == .good ? [] : [.openAccessibilitySettings, .recheck]
            ),
            SetupGuideStep(
                kind: .installHelpers,
                category: .essential,
                title: "Prepare Tiling",
                summary: helperInstallStatus != .good
                    ? "TilePilot is still preparing yabai, which tiles windows."
                    : (runsOnlyManagedHelpers
                        ? "TilePilot has installed its copy of yabai."
                        : "TilePilot is using the yabai already installed on this Mac."),
                whyItMatters: "yabai tiles windows. It runs under your user account, only while a desktop is tiled.",
                whatToDo: bundledHelpersSetup == nil
                    ? "TilePilot is still checking this Mac. This takes a few seconds."
                    : (bundledHelpersSetup?.state == .installed
                        ? "TilePilot normally does this automatically on first launch. If this step stays incomplete, retry the component install."
                        : "Use the packaged TilePilot app from /Applications. This build does not include yabai."),
                detail: firstNonEmptyGuideDetail([
                    externalHelperNotes.isEmpty ? nil : externalHelperNotes.map(\.detail).joined(separator: " "),
                    bundledHelpersSetup?.detail,
                    yabaiBinarySetup?.detail,
                    capabilityByKey["yabai-binary"]?.message,
                ]),
                verificationText: "TilePilot will recheck component installation automatically.",
                status: helperInstallStatus,
                isBlocking: true,
                isSkippable: true,
                primaryAction: helperInstallStatus == .good || bundledHelpersSetup?.state != .installed ? nil : .installDependencies,
                secondaryActions: externalHelperNotes.isEmpty ? [.recheck] : [.useBundledHelpers, .recheck]
            ),
            SetupGuideStep(
                kind: .startHelperServices,
                category: .essential,
                title: helperServicesStatus == .good ? "Tiling Running" : (windowControlNeedsStart ? "Start Tiling" : "Confirm Tiling"),
                summary: helperServicesStatus == .good
                    ? "Tiling is running."
                    : (startFailureAdvice?.problem ?? (windowControlNeedsStart
                        ? "Everything is installed. Start when you are ready; macOS will then ask you to allow \(helperNames) in Accessibility."
                        : "TilePilot is waiting for yabai to answer.")),
                whyItMatters: "yabai needs its own Accessibility access to move the windows it tiles.",
                whatToDo: startFailureAdvice?.fix ?? (windowControlNeedsStart
                    ? "Click Start Tiling, then Open System Settings in the macOS prompt. Turn on \(helperNames), then click Start Tiling again."
                    : "Wait a few seconds. If macOS shows an Accessibility prompt for yabai, approve that exact entry, then use Recheck."),
                detail: firstNonEmptyGuideDetail([
                    separateSpacesBlocksStart && startFailureAdvice == nil
                        ? "Displays have separate Spaces looks turned off. yabai will not start until it is on: turn it on in System Settings > Desktop & Dock > Mission Control, then log out and back in."
                        : nil,
                    windowControlNeedsQueryConfirmation ? "yabai is already running; TilePilot is only waiting for its first answer." : nil,
                    helperServicesStatus == .good ? nil : "No Screen Recording permission is needed here. Screen Recording is only for optional MegaMap screenshots.",
                    yabaiServiceSetup?.detail,
                    capabilityByKey["yabai-query"]?.message,
                ]),
                verificationText: "TilePilot checks again a few seconds after each start and names the reason if \(helperNames) stops.",
                status: helperServicesStatus,
                isBlocking: true,
                isSkippable: true,
                primaryAction: helperServicesStatus == .good ? nil : (windowControlNeedsStart ? .startYabai : .recheck),
                secondaryActions: helperServicesStatus == .good ? [] : startSecondaryActions
            ),
            SetupGuideStep(
                kind: .startAtLogon,
                category: .recommended,
                title: "Start TilePilot at Login",
                summary: startAtLogonStatus == .good ? "TilePilot is configured to launch at login." : "TilePilot is easier to rely on when it starts automatically after sign-in.",
                whyItMatters: "TilePilot is a menu bar app. Starting it automatically avoids a dead-looking desktop after login.",
                whatToDo: "Enable TilePilot at login, or open Login Items if you want to review it manually.",
                detail: firstNonEmptyGuideDetail([
                    startAtLogonSetup?.detail,
                ]),
                verificationText: "TilePilot will recheck the launch agent automatically.",
                status: startAtLogonStatus,
                isBlocking: false,
                isSkippable: true,
                primaryAction: startAtLogonStatus == .good ? nil : .enableStartAtLogon,
                secondaryActions: [.openLoginItemsSettings, .recheck]
            ),
            SetupGuideStep(
                kind: .screenRecording,
                category: .featureOptional,
                title: "Screen Recording for MegaMap",
                summary: screenRecordingOn
                    ? "Screen Recording is on. MegaMap shows real screenshots of your desktops."
                    : "Turn this on only if you want MegaMap to show real screenshots of your desktops. Without it, MegaMap draws each desktop as a wireframe with app icons.",
                whyItMatters: "MegaMap is the full-screen map of every desktop (Open MegaMap in the menu bar). Screen Recording lets it show what each desktop really looks like, and lets the System Bar show the real menu bar icons. Screenshots stay in memory and are never saved to disk.",
                whatToDo: "Click Enable Screen Recording. If macOS asks, choose Open System Settings, then turn on TilePilot under Screen Recording. If macOS offers Quit & Reopen, accept it.",
                detail: screenRecordingOn ? nil : "Not using MegaMap? Skip this. You can turn it on later from MegaMap or TilePilot’s Settings tab.",
                verificationText: "TilePilot rechecks when you come back from System Settings.",
                status: screenRecordingOn ? .good : .notice,
                isBlocking: false,
                isSkippable: true,
                primaryAction: screenRecordingOn ? nil : .requestScreenRecordingAccess,
                secondaryActions: screenRecordingOn ? [] : [.openScreenRecordingSettings, .recheck]
            ),
            SetupGuideStep(
                kind: .missionControl,
                category: .featureOptional,
                title: "Review Mission Control Settings",
                summary: missionControlStatus == .good
                    ? "Mission Control settings look compatible."
                    : (separateSpacesLooksOff
                        ? "Tiling needs Displays have separate Spaces turned on. The other Mission Control settings only affect desktop navigation."
                        : "Mission Control settings only affect desktop-navigation reliability. They are not required to finish setup."),
                whyItMatters: "Desktop scrub and some desktop-navigation previews work best when desktop ordering and display grouping are predictable.",
                whatToDo: missionControlWhatToDo(missionControlChecks),
                detail: missionControlGuideDetail(missionControlChecks),
                verificationText: "Review this later only if desktop navigation behaves unpredictably. If you change Displays have separate Spaces, macOS may ask you to log out first.",
                status: missionControlStatus,
                isBlocking: false,
                isSkippable: true,
                primaryAction: missionControlStatus == .good ? nil : .openMissionControlSettings,
                secondaryActions: missionControlStatus == .good ? [] : [.openMissionControlKeyboardShortcuts, .recheck]
            ),
        ]
        // Shortcuts need no setup, and yabai only matters once something is tiled.
        return tiles ? steps : steps.filter { $0.kind != .installHelpers && $0.kind != .startHelperServices }
    }

    var incompleteSetupGuideSteps: [SetupGuideStep] {
        setupGuideSteps.filter { !$0.isSatisfied && $0.category != .featureOptional }
    }

    var incompleteEssentialSetupGuideSteps: [SetupGuideStep] {
        setupGuideSteps.filter { $0.category == .essential && !$0.isSatisfied }
    }

    var hasIncompleteEssentialSetupGuideSteps: Bool {
        !incompleteEssentialSetupGuideSteps.isEmpty
    }

    /// Continue also walks through later optional steps, so the guide reaches Screen Recording before offering Done.
    func setupGuideCanContinue(from kind: SetupGuideStepKind) -> Bool {
        !incompleteSetupGuideSteps.isEmpty
            || setupGuideSteps.drop(while: { $0.kind != kind }).dropFirst().contains { !$0.isSatisfied }
    }

    var currentSetupGuideStep: SetupGuideStep? {
        let steps = setupGuideSteps
        guard !steps.isEmpty else { return nil }
        if let selectedKind = setupGuidePresentationState.selectedStepKind,
           let selected = steps.first(where: { $0.kind == selectedKind }) {
            return selected
        }
        return incompleteSetupGuideSteps.first ?? steps.first
    }

    var setupGuideCompletionTitle: String {
        hasIncompleteEssentialSetupGuideSteps ? "TilePilot still needs setup" : "TilePilot is ready"
    }

    var setupGuideCompletionDetail: String {
        if let current = currentSetupGuideStep, !current.isSatisfied {
            return current.summary
        }
        if incompleteSetupGuideSteps.isEmpty {
            return "All required steps are complete. You can review optional permissions later in TilePilot’s Settings tab or Guided Setup."
        }
        return "The essential setup is complete. Optional and recommended steps can still improve how TilePilot works."
    }

    func presentSetupGuide(source: SetupGuidePresentationSource = .manual, startingAt stepKind: SetupGuideStepKind? = nil) {
        acknowledgeInitialStatusIfNeeded()
        if source == .automatic, !hasIncompleteEssentialSetupGuideSteps {
            setupGuidePresentationState = .hidden
            return
        }
        let selected = stepKind ?? preferredStartingSetupGuideStep(for: source)?.kind
        // A genuine first launch starts with the feature tour so the user
        // learns what TilePilot does before any permission is discussed.
        let welcomeIndex: Int? = source == .firstLaunch ? 0 : nil
        setupGuidePresentationState = SetupGuidePresentationState(
            isPresented: true,
            source: source,
            selectedStepKind: selected,
            welcomePageIndex: welcomeIndex
        )
    }

    var setupGuideWelcomePage: SetupGuideWelcomePage? {
        guard let index = setupGuidePresentationState.welcomePageIndex else { return nil }
        return SetupGuideWelcomeContent.page(at: index)
    }

    var setupGuideWelcomeIsLastPage: Bool {
        guard let index = setupGuidePresentationState.welcomePageIndex else { return true }
        return SetupGuideWelcomeContent.isLastPage(index)
    }

    func advanceSetupGuideWelcomePage() {
        guard let index = setupGuidePresentationState.welcomePageIndex else { return }
        if SetupGuideWelcomeContent.isLastPage(index) {
            finishSetupGuideWelcomeTour()
        } else {
            setupGuidePresentationState.welcomePageIndex = index + 1
        }
    }

    func rewindSetupGuideWelcomePage() {
        guard let index = setupGuidePresentationState.welcomePageIndex, index > 0 else { return }
        setupGuidePresentationState.welcomePageIndex = index - 1
    }

    func finishSetupGuideWelcomeTour() {
        setupGuidePresentationState.welcomePageIndex = nil
        if setupGuidePresentationState.selectedStepKind == nil {
            setupGuidePresentationState.selectedStepKind = preferredStartingSetupGuideStep(for: setupGuidePresentationState.source)?.kind
        }
    }

    func replaySetupGuideWelcomeTour() {
        guard setupGuidePresentationState.isPresented else { return }
        setupGuidePresentationState.welcomePageIndex = 0
    }

    func dismissSetupGuide() {
        // A first-launch guide counts too; otherwise the next refresh reopens it as automatic.
        if setupGuidePresentationState.source != .manual, hasIncompleteEssentialSetupGuideSteps {
            hasDismissedAutomaticSetupGuideThisSession = true
        }
        setupGuidePresentationState = .hidden
    }

    func continueSetupGuide() {
        if let next = nextIncompleteSetupGuideStep(after: setupGuidePresentationState.selectedStepKind) {
            setupGuidePresentationState.selectedStepKind = next.kind
        } else {
            dismissSetupGuide()
        }
    }

    func selectSetupGuideStep(_ kind: SetupGuideStepKind) {
        setupGuidePresentationState.selectedStepKind = kind
    }

    func maybePresentSetupGuideAutomatically() {
        guard shouldAutoPresentSetupGuide else { return }
        presentSetupGuideIfProblemOutlastsRechecks()
    }

    func scheduleAutomaticSetupGuideAfterStartupGrace() {
        guard !automaticSetupGuideStartupGraceElapsed else { return }

        if isInitialSetupLaunchSession {
            automaticSetupGuideStartupGraceElapsed = true
            presentSetupGuide(source: .firstLaunch)
            return
        }

        presentSetupGuideIfProblemOutlastsRechecks()
    }

    /// Rechecks for up to ten seconds and opens the guide only if setup still needs attention.
    /// launchd can report the services before yabai's query socket is ready, and checks fail for
    /// a moment while yabai restarts or while the Mac is busy right after an unlock.
    private func presentSetupGuideIfProblemOutlastsRechecks() {
        guard automaticSetupGuideRecheckTask == nil else { return }

        automaticSetupGuideRecheckTask = Task { [weak self] in
            guard let self else { return }

            var waited = 0.0
            // With many apps open, yabai can take longer than that to answer after it starts.
            while waited < 10 || (waited < 60 && RunningYabai.processExists && !RunningYabai.isRunning) {
                let delaySeconds = waited < 4 ? 2.0 : 3.0
                do {
                    try await Task.sleep(for: .seconds(delaySeconds))
                } catch {
                    return
                }
                waited += delaySeconds

                guard self.hasIncompleteEssentialSetupGuideSteps else { break }
                await self.refreshBootstrapSetup()
                await self.refreshDoctor()
            }

            guard !Task.isCancelled else { return }
            self.automaticSetupGuideStartupGraceElapsed = true
            self.automaticSetupGuideRecheckTask = nil
            if !self.setupGuidePresentationState.isPresented, self.shouldAutoPresentSetupGuide {
                self.presentSetupGuide(source: .automatic)
            }
        }
    }

    func refreshSetupGuidePresentationAfterStateChange() {
        if setupGuidePresentationState.isPresented {
            // Never mutate or auto-hide the guide while the feature tour is
            // showing; background rechecks should not yank pages away.
            if setupGuidePresentationState.welcomePageIndex != nil {
                return
            }
            if setupGuidePresentationState.source == .automatic, !hasIncompleteEssentialSetupGuideSteps {
                setupGuidePresentationState = .hidden
                return
            }

            if let selectedKind = setupGuidePresentationState.selectedStepKind,
               let selectedStep = setupGuideSteps.first(where: { $0.kind == selectedKind }) {
                if setupGuidePresentationState.source == .automatic,
                   selectedStep.isSatisfied,
                   let next = preferredStartingSetupGuideStep(for: .automatic) {
                    setupGuidePresentationState.selectedStepKind = next.kind
                }
                return
            }

            setupGuidePresentationState.selectedStepKind = preferredStartingSetupGuideStep(for: setupGuidePresentationState.source)?.kind
            return
        }

        maybePresentSetupGuideAutomatically()
    }

    private var shouldAutoPresentSetupGuide: Bool {
        SetupGuideAutomaticPresentationPolicy.shouldPresent(
            startupGraceElapsed: automaticSetupGuideStartupGraceElapsed,
            screenLocked: LoginSession.screenIsLocked,
            hasBootstrapSnapshot: bootstrapSnapshot != nil,
            hasDoctorSnapshot: doctorSnapshot != nil,
            hasIncompleteEssentialSteps: hasIncompleteEssentialSetupGuideSteps,
            dismissedThisSession: hasDismissedAutomaticSetupGuideThisSession
        )
    }

    private func preferredStartingSetupGuideStep(for source: SetupGuidePresentationSource) -> SetupGuideStep? {
        switch source {
        case .firstLaunch:
            return incompleteEssentialSetupGuideSteps.first ?? incompleteSetupGuideSteps.first ?? setupGuideSteps.first
        case .automatic:
            return incompleteEssentialSetupGuideSteps.first ?? incompleteSetupGuideSteps.first
        case .manual:
            return incompleteSetupGuideSteps.first ?? setupGuideSteps.first
        }
    }

    private func nextIncompleteSetupGuideStep(after kind: SetupGuideStepKind?) -> SetupGuideStep? {
        let steps = setupGuideSteps
        let unresolved = steps.filter { !$0.isSatisfied }
        guard !unresolved.isEmpty else { return nil }
        guard let kind,
              let selectedIndex = steps.firstIndex(where: { $0.kind == kind }) else {
            return unresolved.first
        }

        if selectedIndex + 1 < steps.count,
           let next = steps[(selectedIndex + 1)...].first(where: { !$0.isSatisfied }) {
            return next
        }

        return unresolved.first
    }

    private func mappedGuideStatus(from setupState: SetupCheckState?) -> SystemCheckStatus? {
        guard let setupState else { return nil }
        switch setupState {
        case .installed:
            return .good
        case .missing:
            return .error
        case .warning:
            return .warning
        case .unknown:
            return .notice
        }
    }

    private func mappedGuideStatus(from capabilityStatus: CapabilityStatus?) -> SystemCheckStatus? {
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

    private func mergedGuideStatus(_ statuses: [SystemCheckStatus?], defaultStatus: SystemCheckStatus = .error) -> SystemCheckStatus {
        statuses.compactMap { $0 }.max(by: { $0.severityRank < $1.severityRank }) ?? defaultStatus
    }

    private func firstNonEmptyGuideDetail(_ candidates: [String?]) -> String? {
        for candidate in candidates {
            guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
            return trimmed
        }
        return nil
    }

    private func missionControlGuideDetail(_ checks: [MissionControlCheck]) -> String {
        if checks.isEmpty {
            return "TilePilot has not verified these settings yet. Use the checklist and confirm both values manually."
        }

        var notes: [String] = []

        if let mruSpaces = checks.first(where: { $0.key == "mru-spaces" }) {
            switch mruSpaces.status {
            case .warning:
                notes.append("Automatically rearrange Spaces based on most recent use looks enabled right now.")
            case .unknown:
                notes.append("TilePilot could not verify Automatically rearrange Spaces based on most recent use.")
            case .pass:
                break
            }
        }

        if let spansDisplays = checks.first(where: { $0.key == "spans-displays" }) {
            switch spansDisplays.status {
            case .warning:
                notes.append("Displays have separate Spaces may be turned off right now.")
            case .unknown:
                notes.append("TilePilot could not verify Displays have separate Spaces.")
            case .pass:
                break
            }
        }

        if notes.isEmpty {
            return "The checklist matches the expected Mission Control values."
        }

        return notes.joined(separator: " ")
    }

    private func missionControlWhatToDo(_ checks: [MissionControlCheck]) -> String {
        if checks.contains(where: { $0.status == .unknown }) {
            return "Open Mission Control settings and match the checklist below. TilePilot could not verify one or both values automatically, so manual review is required."
        }

        return "Open Mission Control settings and match the checklist below."
    }
}
