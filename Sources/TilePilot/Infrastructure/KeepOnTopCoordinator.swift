import AppKit
import Foundation

@MainActor
final class KeepOnTopCoordinator {
    private var lastRaisedAtByWindowID: [Int: Date] = [:]
    private var keepOnTopOcclusionActiveByWindowID: [Int: Bool] = [:]
    private var lastKeepOnTopAutoAttemptAtByWindowID: [Int: Date] = [:]
    private let raiseCooldownSeconds: TimeInterval = 1.2
    private let keepOnTopAutoRetrySeconds: TimeInterval = 2.0

    func applyForegroundPolicyTransitions(
        on model: AppModel,
        previous: LiveStateSnapshot?,
        current: LiveStateSnapshot
    ) async {
        guard model.keepOnTopEnforcementEnabled, model.soloWindowID == nil else { return }
        let currentTransition = foregroundTransitionSnapshot(on: model, from: current)
        guard currentTransition.isEligible else { return }

        let previousTransition: (isEligible: Bool, activeSpace: Int?, visibleFlaggedFloatingWindowIDs: Set<Int>)
        if let previous {
            previousTransition = foregroundTransitionSnapshot(on: model, from: previous)
        } else {
            previousTransition = (true, nil, [])
        }
        guard previousTransition.isEligible else { return }

        let activeDesktopChanged = previousTransition.activeSpace != currentTransition.activeSpace
        let newlyVisibleFlagged = currentTransition.visibleFlaggedFloatingWindowIDs.subtracting(previousTransition.visibleFlaggedFloatingWindowIDs)
        guard activeDesktopChanged || !newlyVisibleFlagged.isEmpty else { return }
        await bringFloatingWindowsToFrontCurrentDesktop(
            on: model,
            flaggedOnly: true,
            reason: .autoTransition,
            bypassCooldown: false
        )
    }

    func enforceKeepOnTopPoliciesIfNeeded(
        on model: AppModel,
        snapshot: LiveStateSnapshot
    ) async {
        guard model.keepOnTopEnforcementEnabled, model.soloWindowID == nil else { return }
        guard snapshot.source == .live else { return }
        let hasKeepOnTopPolicy = model.appForegroundPolicyByName.values.contains(.keepFrontWhenFloating)
        guard hasKeepOnTopPolicy else { return }
        await bringFloatingWindowsToFrontCurrentDesktop(
            on: model,
            flaggedOnly: true,
            reason: .autoEnforce,
            bypassCooldown: false
        )
    }

    func bringFloatingWindowsToFrontCurrentDesktop(
        on model: AppModel,
        flaggedOnly: Bool,
        reason: AppModel.FloatingBringReason,
        bypassCooldown: Bool,
        mayFocus: Bool = true
    ) async {
        if let disabledReason = model.windowControlDisabledReason {
            if reason == .manualAll || reason == .manualFlagged {
                model.lastErrorMessage = disabledReason
                model.lastActionMessage = nil
            }
            return
        }
        guard let snapshot = model.latestLiveStateSnapshot ?? model.liveStateSnapshot, snapshot.source == .live else {
            if reason == .manualAll || reason == .manualFlagged {
                model.lastErrorMessage = "Live window mapping is not precise right now."
                model.lastActionMessage = nil
            }
            return
        }

        let activeSpace = model.activeSpaceIndex(in: snapshot)
        let candidates = candidateFloatingWindows(
            on: model,
            in: snapshot,
            activeSpace: activeSpace,
            flaggedOnly: flaggedOnly,
            requireRuntimeManageable: false
        )
        let candidateIDs = Set(candidates.map(\.id))
        keepOnTopOcclusionActiveByWindowID = keepOnTopOcclusionActiveByWindowID.filter { candidateIDs.contains($0.key) }
        lastKeepOnTopAutoAttemptAtByWindowID = lastKeepOnTopAutoAttemptAtByWindowID.filter { candidateIDs.contains($0.key) }

        guard !candidates.isEmpty else {
            if reason == .manualAll {
                model.lastActionMessage = "No floating windows on the current desktop."
                model.lastErrorMessage = nil
            } else if reason == .manualFlagged {
                model.lastActionMessage = "No flagged floating windows on the current desktop."
                model.lastErrorMessage = nil
            }
            return
        }

        var raisedCount = 0
        let isAutomaticReason = (reason == .autoTransition || reason == .autoEnforce || reason == .floatToggle)
        // A window someone covered with a backdrop stays covered.
        for window in isAutomaticReason ? model.backdrop.uncovered(candidates) : candidates {
            if isAutomaticReason {
                let isOccluded = isWindowLikelyOccluded(window)
                let wasOccluded = keepOnTopOcclusionActiveByWindowID[window.id] ?? false
                keepOnTopOcclusionActiveByWindowID[window.id] = isOccluded
                if !isOccluded { continue }
                if window.focused { continue }
                if wasOccluded {
                    let now = Date()
                    if let lastAttempt = lastKeepOnTopAutoAttemptAtByWindowID[window.id],
                       now.timeIntervalSince(lastAttempt) < keepOnTopAutoRetrySeconds {
                        continue
                    }
                    lastKeepOnTopAutoAttemptAtByWindowID[window.id] = now
                } else {
                    lastKeepOnTopAutoAttemptAtByWindowID[window.id] = Date()
                }
            }

            if await raiseWindowOnly(
                on: model,
                windowID: window.id,
                targetSpace: window.space,
                bypassCooldown: bypassCooldown,
                allowFocusFallback: mayFocus
            ) {
                raisedCount += 1
            }
        }

        switch reason {
        case .manualAll:
            let desktopLabel = activeSpace.map { "Desktop \($0)" } ?? "current desktop"
            model.lastActionMessage = "Kept \(raisedCount) floating window(s) on top on \(desktopLabel)."
            model.lastErrorMessage = nil
        case .manualFlagged:
            let desktopLabel = activeSpace.map { "Desktop \($0)" } ?? "current desktop"
            model.lastActionMessage = "Kept \(raisedCount) flagged floating window(s) on top on \(desktopLabel)."
            model.lastErrorMessage = nil
        case .autoTransition, .floatToggle, .autoEnforce:
            break
        }
    }

    /// Puts a window in front without moving the keyboard to it. Some windows stay behind the front
    /// app that way; with `allowFocusFallback` they get focus too, unless their desktop isn't the active one.
    func raiseWindowOnly(
        on model: AppModel,
        windowID: Int,
        targetSpace: Int?,
        bypassCooldown: Bool = false,
        allowFocusFallback: Bool = false
    ) async -> Bool {
        let now = Date()
        if !bypassCooldown,
           let lastRaisedAt = lastRaisedAtByWindowID[windowID],
           now.timeIntervalSince(lastRaisedAt) < raiseCooldownSeconds {
            return false
        }
        guard let window = (model.latestLiveStateSnapshot ?? model.liveStateSnapshot)?.windows.first(where: { $0.id == windowID }) else {
            return false
        }

        let raised = model.logged(await WindowControl.raise(windowID: windowID, pid: window.pid))
        if !raised || isWindowLikelyOccluded(window) {
            let mayFocus = allowFocusFallback && (targetSpace == nil || targetSpace == model.activeDesktopIndex)
            if mayFocus {
                guard model.logged(await WindowControl.focus(windowID: windowID, pid: window.pid)) else { return false }
            } else if !raised {
                return false
            }
        }
        lastRaisedAtByWindowID[windowID] = now
        return true
    }

    func bringWindowToFront(on model: AppModel, windowID: Int) async {
        guard let pid = WindowServer.ownerPID(ofWindow: windowID) else { return }
        model.logged(await WindowControl.focus(windowID: windowID, pid: pid))
    }

    private func foregroundTransitionSnapshot(
        on model: AppModel,
        from snapshot: LiveStateSnapshot?
    ) -> (isEligible: Bool, activeSpace: Int?, visibleFlaggedFloatingWindowIDs: Set<Int>) {
        guard let snapshot, snapshot.source == .live else {
            return (false, nil, [])
        }
        let activeSpace = model.activeSpaceIndex(in: snapshot)
        let windows = candidateFloatingWindows(on: model, in: snapshot, activeSpace: activeSpace, flaggedOnly: true)
        return (true, activeSpace, Set(windows.map(\.id)))
    }

    private func candidateFloatingWindows(
        on model: AppModel,
        in snapshot: LiveStateSnapshot,
        activeSpace: Int?,
        flaggedOnly: Bool,
        requireRuntimeManageable: Bool = true
    ) -> [WindowState] {
        snapshot.windows.filter { window in
            guard !model.isTiled(window, in: snapshot.spaces) else { return false }
            guard !window.isMinimized && !window.isHidden else { return false }
            if requireRuntimeManageable {
                guard window.isRuntimeManageable else { return false }
            }
            if let activeSpace, window.space != activeSpace { return false }
            if flaggedOnly && model.appForegroundPolicy(for: window.app) != .keepFrontWhenFloating {
                return false
            }
            return true
        }
        .sorted { lhs, rhs in
            let lhsArea = lhs.frameW * lhs.frameH
            let rhsArea = rhs.frameW * rhs.frameH
            if lhsArea != rhsArea { return lhsArea > rhsArea }
            return lhs.id < rhs.id
        }
    }

    private func isWindowLikelyOccluded(_ window: WindowState) -> Bool {
        let targetRect = CGRect(x: window.frameX, y: window.frameY, width: window.frameW, height: window.frameH)
        guard targetRect.width > 1, targetRect.height > 1 else { return false }

        guard let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              !windowInfo.isEmpty else {
            return false
        }

        let appPID = ProcessInfo.processInfo.processIdentifier
        let targetWindowNumber = UInt32(window.id)
        let normalizedTitle = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var targetIndex: Int?
        var targetBounds: CGRect?
        var fallbackIndex: Int?
        var fallbackBounds: CGRect?

        for (index, info) in windowInfo.enumerated() {
            guard (info[kCGWindowLayer as String] as? Int ?? -1) == 0 else { continue }
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.intValue ?? -1
            guard ownerPID == window.pid else { continue }
            guard let bounds = cgWindowBounds(from: info) else { continue }
            if !bounds.intersects(targetRect) { continue }
            if let windowNumber = info[kCGWindowNumber as String] as? UInt32,
               windowNumber == targetWindowNumber {
                targetIndex = index
                targetBounds = bounds
                break
            }
            if !normalizedTitle.isEmpty {
                let cgTitle = (info[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cgTitle.isEmpty && cgTitle != normalizedTitle {
                    continue
                }
            }
            if fallbackIndex == nil {
                fallbackIndex = index
                fallbackBounds = bounds
            }
        }

        if targetIndex == nil {
            let targetArea = max(1.0, targetRect.width * targetRect.height)
            for info in windowInfo {
                let layer = info[kCGWindowLayer as String] as? Int ?? -1
                guard layer == 0 else { continue }
                if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
                if windowInfoEntryShouldBeIgnoredForOcclusion(info, appPID: appPID) { continue }
                guard let bounds = cgWindowBounds(from: info) else { continue }
                let overlap = bounds.intersection(targetRect)
                if overlap.isNull || overlap.width <= 1 || overlap.height <= 1 { continue }
                let overlapRatio = (overlap.width * overlap.height) / targetArea
                if overlapRatio > 0.12 {
                    return true
                }
            }
            targetIndex = fallbackIndex
            targetBounds = fallbackBounds
        }
        guard let index = targetIndex, let targetBounds else { return false }
        let targetArea = max(1.0, targetBounds.width * targetBounds.height)

        for i in 0 ..< index {
            let info = windowInfo[i]
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0 else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
            if windowInfoEntryShouldBeIgnoredForOcclusion(info, appPID: appPID) { continue }
            guard let bounds = cgWindowBounds(from: info) else { continue }
            let overlap = bounds.intersection(targetBounds)
            if overlap.isNull || overlap.width <= 1 || overlap.height <= 1 { continue }
            let overlapRatio = (overlap.width * overlap.height) / targetArea
            if overlapRatio > 0.12 {
                return true
            }
        }
        return false
    }

    private func windowInfoEntryShouldBeIgnoredForOcclusion(_ info: [String: Any], appPID: Int32) -> Bool {
        let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.intValue ?? -1
        let owner = (info[kCGWindowOwnerName as String] as? String ?? "").lowercased()
        let name = (info[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isWorkSetBackdropSurface = ownerPID == appPID && owner == "tilepilot" && name.isEmpty
        if ownerPID == appPID && !isWorkSetBackdropSurface {
            return true
        }
        if owner == "tilepilot" && !isWorkSetBackdropSurface {
            return true
        }
        return false
    }

    private func cgWindowBounds(from info: [String: Any]) -> CGRect? {
        if let dict = info[kCGWindowBounds as String] as? NSDictionary,
           let rect = CGRect(dictionaryRepresentation: dict) {
            return rect
        }
        return nil
    }
}
