import AppKit
import Foundation

@MainActor
extension AppModel {
    enum RuntimeActivityMode: String {
        case idle
        case map
        case overlays
        case keepOnTop
        case mixed

        var title: String {
            switch self {
            case .idle: return "Idle"
            case .map: return "Desktop map"
            case .overlays: return "Overlays"
            case .keepOnTop: return "Keep-on-top"
            case .mixed: return "Mixed"
            }
        }

        var includesKeepOnTopWork: Bool {
            switch self {
            case .keepOnTop, .mixed:
                return true
            case .idle, .map, .overlays:
                return false
            }
        }
    }

    var healthBadgeTitle: String {
        doctorSnapshot?.healthBadge.title ?? "Unknown"
    }

    var menuBarStatusLine: String {
        if doctorSnapshot == nil {
            return "Starting..."
        }
        if shouldSoftenInitialBlockedStatus {
            guard let snapshot = doctorSnapshot else { return "Setup Needed" }
            return "Setup Needed · \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))"
        }
        if shouldUseNeutralSetupMenuBar, let snapshot = doctorSnapshot {
            let summary = primaryMenuBarSummary() ?? "Not Set Up Yet"
            return "\(summary) · \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))"
        }
        if shouldDowngradeBlockedToSetupNeededInMenuBar, let snapshot = doctorSnapshot {
            let summary = primaryMenuBarSummary() ?? "Setup Needed"
            return "\(summary) · \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))"
        }
        guard let snapshot = doctorSnapshot else { return "Starting..." }
        let summary = primaryMenuBarSummary() ?? snapshot.healthBadge.title
        return "\(summary) · \(snapshot.generatedAt.formatted(date: .omitted, time: .standard))"
    }

    var runtimeActivityMode: RuntimeActivityMode {
        let tilePilotWindowVisible = hasOnScreenTilePilotWindow
        let mapVisible = tilePilotWindowVisible && currentVisiblePage == .tiling
        let overlaysActive = hasActiveOverlayTargets
        let keepOnTopActive = hasActiveKeepOnTopWindows

        let activeCount = [mapVisible, overlaysActive, keepOnTopActive].filter { $0 }.count
        switch activeCount {
        case 0:
            return .idle
        case 1:
            if keepOnTopActive { return .keepOnTop }
            if overlaysActive { return .overlays }
            return .map
        default:
            return .mixed
        }
    }

    func currentPollingIntervalSeconds() -> Double {
        if hasMapInBackground {
            let keepOnTopInterval = currentKeepOnTopEnforcementIntervalSeconds()
            return keepOnTopInterval > 0 ? min(2.0, keepOnTopInterval) : 2.0
        }
        if hasActiveOverlayTargets && !hasOnScreenTilePilotWindow && !hasActiveKeepOnTopWindows {
            return 2.0
        }
        switch runtimeActivityMode {
        case .map, .overlays, .keepOnTop, .mixed:
            let baseInterval = overlayRefreshPolicy == .reduced
                ? max(performanceForegroundPollingSeconds, 2.5)
                : performanceForegroundPollingSeconds
            let keepOnTopInterval = currentKeepOnTopEnforcementIntervalSeconds()
            if performanceFastLiveRefreshEnabled {
                let fastInterval = min(baseInterval, 0.8)
                return keepOnTopInterval > 0 ? min(fastInterval, keepOnTopInterval) : fastInterval
            }
            return keepOnTopInterval > 0 ? min(baseInterval, keepOnTopInterval) : baseInterval
        case .idle:
            // Work Area containment also catches windows moved by keyboard or newly opened.
            return hasActiveWorkAreaContainment ? 3.0 : max(10.0, performanceBackgroundPollingSeconds)
        }
    }

    private var shouldSoftenInitialBlockedStatus: Bool {
        guard let snapshot = doctorSnapshot else { return false }
        return snapshot.healthBadge == .blocked && !hasAcknowledgedInitialStatus
    }

    private var shouldDowngradeBlockedToSetupNeededInMenuBar: Bool {
        guard let snapshot = doctorSnapshot, snapshot.healthBadge == .blocked else { return false }

        let blockedKeys = Set(snapshot.capabilities.filter { $0.status == .blocked }.map(\.key))
        if blockedKeys.isEmpty {
            return false
        }

        let commonSetupBlockedKeys: Set<String> = ["yabai-binary", "yabai-query"]
        guard blockedKeys.isSubset(of: commonSetupBlockedKeys) else {
            return false
        }

        if let bootstrapSnapshot {
            let hasMissingInstallDeps = bootstrapSnapshot.items.contains {
                ["homebrew", "yabai-binary"].contains($0.id) && $0.state == .missing
            }
            if hasMissingInstallDeps {
                return true
            }
        }

        return blockedKeys == Set(["yabai-query"])
    }

    private var shouldUseNeutralSetupMenuBar: Bool {
        primarySetupAction != .ready
    }

    private func primaryMenuBarSummary() -> String? {
        if windowBehaviorPolicyDraft.mouseFollowsFocusEnabled {
            return "Cursor follows focus is on"
        }
        if windowBehaviorPolicyDraft.hoverFocusMode != .off {
            return "Hover focus is on"
        }
        if !windowBehaviorPolicyDraft.manualTilingModeEnabled, yabaiConfigHasManagedSection {
            return "New windows tile"
        }

        switch primarySetupAction {
        case .installHelpers:
            return "Preparing tiling"
        case .reviewAccessibility:
            return "Allow TilePilot in Accessibility"
        case .startHelperServices:
            return "Start tiling"
        case .recheck:
            return "Recheck Setup"
        case .ready:
            break
        }

        guard let snapshot = doctorSnapshot else { return nil }
        let capabilityByKey = Dictionary(uniqueKeysWithValues: snapshot.capabilities.map { ($0.key, $0) })

        if let yabaiDaemon = capabilityByKey["yabai-daemon"], yabaiDaemon.status != .available {
            return "Start yabai"
        }
        if let yabaiQuery = capabilityByKey["yabai-query"], yabaiQuery.status != .available {
            return "yabai not responding"
        }
        if snapshot.missionControlChecks.contains(where: { $0.status == .warning }) {
            return "Mission Control settings"
        }
        if shortcutListening.checkStatus.severityRank > SystemCheckStatus.notice.severityRank {
            return "Check your shortcuts"
        }
        return nil
    }

    func updateRuntimeDiagnosticsMode() {
        let mode = runtimeActivityMode
        let polling = currentPollingIntervalSeconds()
        let keepOnTop = currentKeepOnTopEnforcementIntervalSeconds()
        mutateRuntimeDiagnostics {
            $0.runtimeActivityMode = mode.title
            $0.currentPollingIntervalSeconds = polling
            $0.currentKeepOnTopIntervalSeconds = keepOnTop
        }
    }

    var hasVisibleTilePilotWindow: Bool {
        NSApp.isActive && hasOnScreenTilePilotWindow
    }

    var hasOnScreenTilePilotWindow: Bool {
        openTilePilotWindows.contains { $0.occlusionState.contains(.visible) }
    }

    /// Open and not minimized, though other windows may cover it. macOS counts a window as covered until it
    /// has been on screen for a moment.
    var hasOpenTilePilotWindow: Bool { !openTilePilotWindows.isEmpty }

    private var openTilePilotWindows: [NSWindow] {
        NSApp.windows.filter { $0.title == "TilePilot" && $0.isVisible && !$0.isMiniaturized && $0.alphaValue > 0.01 }
    }

    var hasMapInBackground: Bool {
        hasOnScreenTilePilotWindow && !NSApp.isActive && currentVisiblePage == .tiling
    }

    var hasActiveOverlayTargets: Bool {
        (showWindowBadgeOverlay || showWindowOutlineOverlay) && !windowBadges.isEmpty
    }

    var hasActiveKeepOnTopWindows: Bool {
        guard keepOnTopEnforcementEnabled else { return false }
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot, snapshot.source == .live else { return false }
        let activeSpace = activeSpaceIndex(in: snapshot)
        return snapshot.windows.contains { window in
            guard !window.isHidden && !window.isMinimized && window.isVisible else { return false }
            guard !isTiled(window, in: snapshot.spaces) else { return false }
            guard window.space == activeSpace else { return false }
            return appForegroundPolicy(for: window.app) == .keepFrontWhenFloating
        }
    }
}
