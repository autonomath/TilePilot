import Foundation

@MainActor
extension AppModel {
    private var setupItemsByID: [String: SetupCheckItem] {
        Dictionary(uniqueKeysWithValues: setupChecklistItems.map { ($0.id, $0) })
    }

    private var helpersInstalledForSetup: Bool {
        helpersInUse.allSatisfy { setupItemInstalled("\($0.rawValue)-binary") }
    }

    var helperServicesRunningForSetup: Bool {
        helpersInUse.allSatisfy { setupItemInstalled("helper-service-\($0.rawValue)") }
    }

    var yabaiQueryReadyForSetup: Bool {
        doctorSnapshot?.capabilities.first(where: { $0.key == "yabai-query" })?.status == .available
    }

    var windowControlReadyForSetup: Bool {
        helperServicesRunningForSetup && (!tilingIsNeeded || yabaiQueryReadyForSetup)
    }

    var primarySetupAction: SetupNextAction {
        if doctorSnapshot == nil || bootstrapSnapshot == nil {
            return .recheck
        }
        if !canControlWindows {
            return .reviewAccessibility
        }
        if !helpersInstalledForSetup {
            return .installHelpers
        }
        if !helperServicesRunningForSetup {
            return .startHelperServices
        }
        return .ready
    }

    func performSetupAction(_ action: SetupNextAction) {
        switch action {
        case .installHelpers:
            installManagedHelpers()
        case .reviewAccessibility:
            presentSetupGuide(source: .manual, startingAt: .accessibility)
        case .startHelperServices:
            startWindowControlBestEffort()
        case .recheck:
            Task { [weak self] in
                guard let self else { return }
                await self.refreshBootstrapSetup()
                await self.refreshDoctor()
            }
        case .ready:
            lastActionMessage = "TilePilot already looks ready."
            lastErrorMessage = nil
        }
    }

    private func setupItemInstalled(_ id: String) -> Bool {
        setupItemsByID[id]?.state == .installed
    }

    var setupStateNeedsAttention: Bool {
        primarySetupAction != .ready
    }
}
