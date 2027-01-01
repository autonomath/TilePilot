import AppKit
import Combine
import CoreGraphics
import QuartzCore
import SwiftUI

@MainActor
final class WindowBadgeOverlayController {
    private final class BadgePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class OutlinePanelView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(strokeColor: NSColor, lineWidth: CGFloat) {
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = strokeColor.withAlphaComponent(0.85).cgColor
            layer?.borderWidth = lineWidth
            layer?.cornerRadius = 0
        }
    }

    private struct OverlayUpdateSignature: Equatable {
        let showBadges: Bool
        let showOutlines: Bool
        let outlineBaseWidth: Double
        let tiledOverlayAccentColor: OverlayAccentColor
        let floatingOverlayAccentColor: OverlayAccentColor
        let refreshPolicy: OverlayRefreshPolicy
        let badgeTargets: [WindowBadgeState]
        let outlineTargets: [WindowBadgeState]
        /// What the switches in each badge's menu show.
        let menuSwitches: [[Bool?]]
    }

    private let model: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var badgePanels: [Int: BadgePanel] = [:]
    private var outlinePanels: [Int: BadgePanel] = [:]
    private var pendingBadges: [WindowBadgeState] = []
    private var pendingSignature: OverlayUpdateSignature?
    private var appliedSignature: OverlayUpdateSignature?
    private var scheduledUpdate: DispatchWorkItem?
    private let windowEvents = WindowEventObserver()
    /// Frames reported by window events, trusted briefly over the slower polled state.
    private var liveFrames: [Int: (frame: CGRect, at: Date)] = [:]
    private static let liveFrameTrustSeconds = 0.5
    /// Windows whose close was just announced. State polled before yabai saw the close still
    /// lists them; past this, a window yabai still reports gets its outline back.
    private var closedWindows: [Int: Date] = [:]
    private static let closedWindowIgnoreSeconds = 1.5

    init(model: AppModel) {
        self.model = model
        windowEvents.onFrameChange = { [weak self] windowID, frame in
            self?.followWindow(windowID, to: frame)
        }
        windowEvents.onWindowsChange = { [weak self] in
            self?.windowsChanged()
        }
        windowEvents.onWindowClose = { [weak self] windowID in
            self?.windowClosed(windowID)
        }
        WindowOrderObserver.shared.onWindowReordered = { [weak self] windowID in
            self?.windowReordered(windowID)
        }
        bind()
    }

    private func bind() {
        model.windowBadgesSubject
            .receive(on: RunLoop.main)
            .sink { [weak self] badges in
                self?.scheduleOverlayUpdate(with: badges)
            }
            .store(in: &cancellables)

        model.$showWindowBadgeOverlay
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        model.$showWindowOutlineOverlay
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        model.$windowOutlineOverlayBaseWidth
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        model.$tiledOverlayAccentColor
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        model.$floatingOverlayAccentColor
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        // For the switches in a badge's menu.
        Publishers.MergeMany(
            model.$desktopScrubEnabled.map { _ in }.eraseToAnyPublisher(),
            model.$windowBehaviorPolicyDraft.map { _ in }.eraseToAnyPublisher(),
            model.$holdToMoveSettings.map { _ in }.eraseToAnyPublisher(),
            model.$workAreas.map { _ in }.eraseToAnyPublisher()
        )
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.model.showWindowBadgeOverlay else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges)
            }
            .store(in: &cancellables)

        model.windowBadgeOverlayRefreshSubject
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.invalidateAndReapplyOverlays()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.invalidateAndReapplyOverlays()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges.isEmpty ? self.model.windowBadges : self.pendingBadges)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleOverlayUpdate(with: self.pendingBadges.isEmpty ? self.model.windowBadges : self.pendingBadges)
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.invalidateAndReapplyOverlays()
            }
            .store(in: &cancellables)

        // Also covers apps that are not observed yet, such as one that just launched.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.windowsChanged()
                }
                .store(in: &cancellables)
        }
    }

    /// Moves the outline right away; the refresh then brings the rest of the state up to date.
    private func followWindow(_ windowID: Int, to frame: CGRect) {
        liveFrames[windowID] = (frame, Date())
        outlinePanels[windowID]?.setFrame(convertTopOriginRectToAppKit(frame).integral, display: true)
        model.refreshLiveStateSoon()
    }

    private func windowsChanged() {
        guard model.showWindowBadgeOverlay || model.showWindowOutlineOverlay else { return }
        // Restack now with what is known, then again with fresh state.
        invalidateAndReapplyOverlays()
        model.refreshLiveStateSoon()
    }

    /// Takes the window's outline and badge away at once instead of after the next refresh.
    private func windowClosed(_ windowID: Int) {
        closedWindows[windowID] = Date()
        if let panel = outlinePanels.removeValue(forKey: windowID) {
            dispose(panel)
        }
        if let panel = badgePanels.removeValue(forKey: windowID) {
            dispose(panel)
        }
        windowsChanged()
    }

    private func scheduleOverlayUpdate(with badges: [WindowBadgeState]) {
        pendingBadges = badges
        let signature = makeSignature(from: badges)
        let badgePanelsMissing = signature.showBadges && badgePanels.count != signature.badgeTargets.count
        let outlinePanelsMissing = signature.showOutlines && outlinePanels.count != signature.outlineTargets.count
        let needsRebuild = badgePanelsMissing || outlinePanelsMissing
        if !needsRebuild && (signature == pendingSignature || signature == appliedSignature) {
            return
        }
        pendingSignature = signature
        scheduledUpdate?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.applyOverlayUpdate(self?.pendingBadges ?? [])
        }
        scheduledUpdate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func invalidateAndReapplyOverlays() {
        pendingSignature = nil
        appliedSignature = nil
        let badges = pendingBadges.isEmpty ? model.windowBadges : pendingBadges
        scheduleOverlayUpdate(with: badges)
    }

    private func applyOverlayUpdate(_ badges: [WindowBadgeState]) {
        let signature = makeSignature(from: badges)
        if signature == appliedSignature {
            return
        }
        pendingSignature = nil
        appliedSignature = signature
        model.incrementOverlayPanelUpdates()
        windowEvents.observe(pids: signature.showBadges || signature.showOutlines ? observedPIDs(for: badges) : [])
        let shownWindows = signature.outlineTargets + signature.badgeTargets
        windowEvents.watchClose(of: Dictionary(grouping: shownWindows, by: { pid_t($0.pid) }).mapValues { Set($0.map(\.windowID)) })
        liveFrames = liveFrames.filter { Date().timeIntervalSince($0.value.at) < Self.liveFrameTrustSeconds }
        let targetIDs = Set(signature.outlineTargets.map(\.windowID))
        let badgeTargetIDs = Set(signature.badgeTargets.map(\.windowID))
        model.setHasVisibleWindowBadgePanels(!targetIDs.isEmpty || !badgeTargetIDs.isEmpty)

        if signature.showBadges {
            removeStalePanels(from: &badgePanels, keepIDs: badgeTargetIDs)
            for badge in signature.badgeTargets {
                let panel = badgePanels[badge.windowID] ?? createPanel(ignoresMouseEvents: false, level: .floating)
                badgePanels[badge.windowID] = panel
                updateBadgePanel(panel: panel, with: badge)
            }
        } else {
            closeAllPanels(from: &badgePanels)
        }

        if signature.showOutlines {
            removeStalePanels(from: &outlinePanels, keepIDs: targetIDs)
            // One front-to-back list per pass; most passes repair nothing.
            let windowStack = (NSWindow.windowNumbers(options: [.allApplications]) ?? []).map(\.intValue)
            for badge in signature.outlineTargets {
                let panel = outlinePanels[badge.windowID] ?? createPanel(ignoresMouseEvents: true, level: .normal)
                outlinePanels[badge.windowID] = panel
                updateOutlinePanel(panel: panel, with: badge, windowStack: windowStack)
            }
        } else {
            closeAllPanels(from: &outlinePanels)
        }
        WindowOrderObserver.shared.watch(windowIDs: targetIDs)
    }

    private func windowReordered(_ windowID: Int) {
        guard let panel = outlinePanels[windowID], panel.isVisible,
              let id = CGWindowID(exactly: windowID),
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              windows.first?[kCGWindowIsOnscreen as String] as? Bool == true else { return }
        // The notification can precede the visible stack change, so restore the relative order directly.
        panel.order(.above, relativeTo: windowID)
        CATransaction.flush()
    }

    private func makeSignature(from badges: [WindowBadgeState]) -> OverlayUpdateSignature {
        let policy = model.overlayRefreshPolicy
        let now = Date()
        closedWindows = closedWindows.filter { now.timeIntervalSince($0.value) < Self.closedWindowIgnoreSeconds }
        let badges = badges.filter { badge in
            // TilePilot's own window keeps its ID when it opens again.
            (closedWindows[badge.windowID] == nil || NSApp.window(withWindowNumber: badge.windowID)?.isVisible == true)
                && !model.soloWindow.covers(badge)
        }
        let badgeTargets = model.showWindowBadgeOverlay ? normalized(badgeTargets(from: badges), for: policy) : []
        return OverlayUpdateSignature(
            showBadges: model.showWindowBadgeOverlay,
            showOutlines: model.showWindowOutlineOverlay,
            outlineBaseWidth: model.windowOutlineOverlayBaseWidth,
            tiledOverlayAccentColor: model.tiledOverlayAccentColor,
            floatingOverlayAccentColor: model.floatingOverlayAccentColor,
            refreshPolicy: policy,
            badgeTargets: badgeTargets,
            outlineTargets: model.showWindowOutlineOverlay ? badges : [],
            menuSwitches: badgeTargets.map { model.badgeSwitchStates(windowID: $0.windowID) }
        )
    }

    private func normalized(_ badges: [WindowBadgeState], for policy: OverlayRefreshPolicy) -> [WindowBadgeState] {
        guard policy == .reduced else { return badges }
        return badges.map { badge in
            let quantum = 14.0
            return WindowBadgeState(
                windowID: badge.windowID,
                pid: badge.pid,
                app: badge.app,
                title: badge.title,
                isFloating: badge.isFloating,
                isFocused: badge.isFocused,
                isRuntimeManageable: badge.isRuntimeManageable,
                usesLimitedVisualStyle: badge.usesLimitedVisualStyle,
                frameX: rounded(badge.frameX, quantum: quantum),
                frameY: rounded(badge.frameY, quantum: quantum),
                frameW: rounded(badge.frameW, quantum: quantum),
                frameH: rounded(badge.frameH, quantum: quantum)
            )
        }
    }

    private func rounded(_ value: Double, quantum: Double) -> Double {
        (value / quantum).rounded() * quantum
    }

    private func badgeTargets(from badges: [WindowBadgeState]) -> [WindowBadgeState] {
        guard !NSApp.isActive else { return [] }
        guard let focused = badges.first(where: \.isFocused) else { return [] }

        // Some apps (including Zoom) can transiently focus tiny helper/tool windows.
        // Keep focused-window-only behavior, but anchor the badge on the main same-app window.
        let focusedArea = focused.frameW * focused.frameH
        let helperAreaThreshold = 7_500.0 // roughly <= 120x60
        guard focusedArea < helperAreaThreshold else { return [focused] }

        let sameProcessCandidates = badges
            .filter { $0.pid == focused.pid && $0.windowID != focused.windowID }
            .sorted { ($0.frameW * $0.frameH) > ($1.frameW * $1.frameH) }

        guard let mainCandidate = sameProcessCandidates.first else { return [focused] }
        let mainArea = mainCandidate.frameW * mainCandidate.frameH
        if mainArea > focusedArea * 3.0 {
            return [mainCandidate]
        }
        return [focused]
    }

    private func removeStalePanels(from panels: inout [Int: BadgePanel], keepIDs: Set<Int>) {
        for (windowID, panel) in panels where !keepIDs.contains(windowID) {
            dispose(panel)
            panels.removeValue(forKey: windowID)
        }
    }

    private func closeAllPanels(from panels: inout [Int: BadgePanel]) {
        for (_, panel) in panels {
            dispose(panel)
        }
        panels.removeAll()
    }

    private func dispose(_ panel: BadgePanel) {
        panel.parent?.removeChildWindow(panel)
        panel.contentView = nil
        panel.orderOut(nil)
        panel.close()
    }

    private func createPanel(ignoresMouseEvents: Bool, level: NSWindow.Level) -> BadgePanel {
        let frame = NSRect(origin: .zero, size: NSSize(width: 60, height: 14))
        let panel = BadgePanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // The default order-in animation delays a new border by about 100 ms.
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = ignoresMouseEvents
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [
            .fullScreenAuxiliary,
            .moveToActiveSpace,
            .ignoresCycle,
            .transient,
            .stationary,
        ]
        panel.level = level
        panel.contentView = NSHostingView(rootView: AnyView(EmptyView()))
        return panel
    }

    private func setPanelRootView(_ panel: BadgePanel, _ view: AnyView) {
        if let host = panel.contentView as? NSHostingView<AnyView> {
            host.rootView = view
        } else {
            panel.contentView = NSHostingView(rootView: view)
        }
    }

    private func updateBadgePanel(panel: BadgePanel, with badge: WindowBadgeState) {
        let targetWindowRect = resolvedGlobalRect(for: badge)
        let hostScreen = bestScreen(for: targetWindowRect)
        let scale = max(1.0, hostScreen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0)

        let screenWidth = max(1200, hostScreen?.frame.width ?? 1800)
        let widthFactor = min(1.35, max(0.9, screenWidth / 1800.0))
        let baseBadgeWidth: CGFloat = scale >= 2.0 ? 52 : 48
        let baseBadgeHeight: CGFloat = scale >= 2.0 ? 11 : 10
        let badgeWidth: CGFloat = round(baseBadgeWidth * widthFactor * 0.8)   // 20% narrower
        let badgeHeight: CGFloat = round(baseBadgeHeight * widthFactor * 0.9) // 10% shorter
        let topInset: CGFloat = -5 // move badge 5px higher
        let leftInset: CGFloat = 12 // +10px right from previous position

        var x = targetWindowRect.minX + leftInset
        var y = targetWindowRect.maxY - badgeHeight - topInset

        if let screen = hostScreen {
            x = max(screen.frame.minX + 2, min(x, screen.frame.maxX - badgeWidth - 2))
            y = max(screen.frame.minY + 2, min(y, screen.frame.maxY - badgeHeight - 2))
        }

        let rootView = WindowBadgeView(
            model: model,
            badge: badge,
            badgeWidth: badgeWidth,
            badgeHeight: badgeHeight
        )
        panel.ignoresMouseEvents = false
        setPanelRootView(panel, AnyView(rootView))
        panel.setFrame(NSRect(x: x, y: y, width: badgeWidth, height: badgeHeight), display: true)
        panel.orderFront(nil)
    }

    /// True when `panel` sits right above `target` in a front-to-back window list.
    nonisolated static func isDirectlyAbove(panel: Int, target: Int, in frontToBack: [Int]) -> Bool {
        guard let index = frontToBack.firstIndex(of: target), index > 0 else { return false }
        return frontToBack[index - 1] == panel
    }

    private func updateOutlinePanel(panel: BadgePanel, with badge: WindowBadgeState, windowStack: [Int]) {
        let targetWindowRect = resolvedGlobalRect(for: badge)
        let hostScreen = bestScreen(for: targetWindowRect)
        let scale = max(1.0, hostScreen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0)
        let lineWidth: CGFloat = CGFloat(model.windowOutlineOverlayBaseWidth / scale)
        let outlineRect = targetWindowRect.integral
        let strokeColor: NSColor = badge.usesLimitedVisualStyle
            ? .gray
            : (badge.isFloating ? model.floatingOverlayAccentColor.nsColor : model.tiledOverlayAccentColor.nsColor)
        let outlineView: OutlinePanelView
        if let existing = panel.contentView as? OutlinePanelView {
            outlineView = existing
        } else {
            outlineView = OutlinePanelView(frame: outlineRect)
            panel.contentView = outlineView
        }
        outlineView.frame = NSRect(origin: .zero, size: outlineRect.size)
        outlineView.update(strokeColor: strokeColor, lineWidth: lineWidth)
        panel.ignoresMouseEvents = true
        if panel.frame != outlineRect {
            panel.setFrame(outlineRect, display: true)
        }
        // yabai window IDs are window-server window numbers.
        if !windowStack.contains(badge.windowID) {
            if !panel.isVisible {
                panel.orderFront(nil)
            }
        } else if !Self.isDirectlyAbove(panel: panel.windowNumber, target: badge.windowID, in: windowStack) {
            panel.order(.above, relativeTo: badge.windowID)
        }
        Self.attach(panel, toOwnWindow: badge.windowID)
    }

    /// Apps report a drag only about every 100 ms, so outlines trail a little. macOS moves a child
    /// window together with its parent, which works for TilePilot's own windows.
    static func attach(_ panel: NSPanel, toOwnWindow windowID: Int) {
        guard let window = NSApp.window(withWindowNumber: windowID), window.isVisible, panel.parent !== window else { return }
        window.addChildWindow(panel, ordered: .above)
    }

    private func resolvedGlobalRect(for badge: WindowBadgeState) -> CGRect {
        convertTopOriginRectToAppKit(liveFrames[badge.windowID]?.frame ?? badge.frame)
    }

    private func observedPIDs(for badges: [WindowBadgeState]) -> Set<pid_t> {
        // The frontmost app may have no window yet; observing it catches its first one.
        var pids = Set(badges.map { pid_t($0.pid) })
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            pids.insert(frontmost.processIdentifier)
        }
        return pids
    }

    private func bestScreen(for rect: CGRect) -> NSScreen? {
        var best: NSScreen?
        var bestArea: CGFloat = 0
        for screen in NSScreen.screens {
            let intersection = rect.intersection(screen.frame)
            if intersection.isNull || intersection.isEmpty { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        return best
    }

    private func convertTopOriginRectToAppKit(_ rect: CGRect) -> CGRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect }

        let referenceMaxY = screens.first(where: { screen in
            abs(screen.frame.minX) < 0.5 && abs(screen.frame.minY) < 0.5
        })?.frame.maxY
            ?? NSScreen.main?.frame.maxY
            ?? screens.map(\.frame.maxY).min()
            ?? rect.maxY

        return CGRect(
            x: rect.origin.x,
            y: referenceMaxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }
}
