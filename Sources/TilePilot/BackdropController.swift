import AppKit
import Combine

/// A layer that covers everything on a desktop behind the windows in front. It goes back to show one more
/// window and forward to cover one. No window moves for it. Each desktop can have its own.
@MainActor
final class BackdropController {
    @MainActor
    private final class Session {
        /// Clicks on it go nowhere. On a large display, too many would hide it by accident.
        let panel = BackdropPanel()
        let control = BackdropControl()
        /// From the window picker's or Work Set's backdrop that this one replaced.
        let color: OverlayAccentColor?
        /// What TilePilot read before this says nothing about it.
        var changedAt = Date()

        init(color: OverlayAccentColor?) {
            self.color = color
        }
    }

    private unowned let model: AppModel
    /// By macOS's own ID for the desktop, because desktop numbers change.
    private var sessions: [UInt64: Session] = [:]
    private var lastChange: Task<Void, Never>?
    private let events = WindowEventObserver()
    private var subscriptions: Set<AnyCancellable> = []

    init(model: AppModel) {
        self.model = model
    }

    // MARK: - Actions

    /// Starts right behind the window in use, or hides the backdrop that is there, whoever put it there.
    func toggle(on desktopID: UInt64? = nil) {
        change { [self] in
            guard let (snapshot, desktop) = await look(at: desktopID) else { return }
            if end(desktop.macOSID) { return say("Backdrop hidden.") }
            if otherBackdrop(on: desktop) != nil {
                dismissOtherBackdrop(on: desktop)
                return say("Backdrop hidden.")
            }
            start(on: desktop, in: snapshot)
        }
    }

    /// Without a backdrop to move, this starts one. `desktop` is nil for the one in use.
    func move(_ step: BackdropStep, on desktopID: UInt64? = nil) {
        change { [self] in
            guard let (snapshot, desktop) = await look(at: desktopID) else { return }
            guard let id = desktop.macOSID, let session = sessions[id] else {
                // A corner button may have been queued just before its panel went away.
                guard desktopID == nil else { return }
                return start(on: desktop, in: snapshot, moving: step)
            }
            let order = Self.windowOrder()
            let windows = windows(on: desktop, in: snapshot, order: order)
            guard var place = place(of: session, among: windows, order: order), !windows.isEmpty else {
                end(id)
                return model.reportFailure("The backdrop has no windows left on this desktop.")
            }
            guard let count = place.after(step) else {
                return model.reportFailure(step == .back
                    ? "Every window on this desktop is already in front of the backdrop."
                    : "Only one window is in front of the backdrop.")
            }
            // Autoraise can be off. Don't send typing to a covered window or switch apps for the user.
            if windows[count...].contains(where: \.focused) {
                return model.reportFailure("Click a window you want to keep in front first.")
            }
            place.inFront = count
            put(session, behind: windows[count - 1])
            show(place, of: session, windows: windows, on: desktop, in: snapshot, isNew: true)
        }
    }

    /// Before something arranges a whole desktop, covered windows and all.
    func end(onDesktop index: Int) {
        guard !sessions.isEmpty else { return }
        end(WindowServer.desktops()?.spaces.first { $0.index == index }?.id)
    }

    /// One after the other, because each starts from where the last one left the backdrop.
    private func change(_ work: @escaping () async -> Void) {
        let previous = lastChange
        lastChange = Task {
            await previous?.value
            // A key press waits for this. App Nap would make it several times slower.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Backdrop")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            await work()
        }
    }

    // MARK: - What others ask

    /// Whether the desktop in use has a backdrop to hide. A menu can't wait for a fresh look.
    var isOnDesktopInUse: Bool {
        guard let snapshot = model.latestLiveStateSnapshot ?? model.liveStateSnapshot, let desktop = Self.desktopInUse(in: snapshot) else { return false }
        return desktop.macOSID.map { sessions[$0] != nil } == true || otherBackdrop(on: desktop) != nil
    }

    func isOn(desktop index: Int) -> Bool {
        !sessions.isEmpty && session(onDesktop: index, in: WindowServer.desktops()) != nil
    }

    /// Leaves out the windows behind a backdrop, so that nothing brings them forward by itself.
    func uncovered(_ windows: [WindowState]) -> [WindowState] {
        guard !sessions.isEmpty else { return windows }
        let desktops = WindowServer.desktops()
        let places = Dictionary(Self.windowOrder().enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return windows.filter { window in
            guard let session = session(onDesktop: window.space, in: desktops),
                  let backdrop = places[session.panel.windowNumber], let place = places[window.id] else { return true }
            return place < backdrop
        }
    }

    private func session(onDesktop index: Int, in desktops: WindowServer.Desktops?) -> Session? {
        desktops?.spaces.first { $0.index == index }.flatMap { sessions[$0.id] }
    }

    // MARK: - Keeping up

    /// Counts again after windows opened, closed, or came forward.
    func reconcile(_ snapshot: LiveStateSnapshot) {
        guard !sessions.isEmpty, snapshot.source == .live, !snapshot.windowServerLooksTransformed, !LoginSession.screenIsLocked else { return }
        let order = Self.windowOrder()
        var inFront: [WindowState] = []
        for (id, session) in sessions where snapshot.lastUpdatedAt > session.changedAt {
            guard let desktop = snapshot.spaces.first(where: { $0.macOSID == id }) else {
                end(id)
                continue
            }
            guard desktop.visible else { continue }
            let windows = windows(on: desktop, in: snapshot, order: order)
            guard let place = place(of: session, among: windows, order: order) else { continue }
            // With the last window in front gone, the whole display would be blank.
            guard place.inFront > 0 else {
                end(id)
                continue
            }
            fit(session, to: desktop, in: snapshot)
            show(place, of: session, windows: windows, on: desktop, in: snapshot, isNew: false)
            inFront += windows.prefix(place.inFront)
        }
        guard !inFront.isEmpty else {
            events.observe(pids: [])
            return
        }
        let apps = Dictionary(grouping: inFront.filter { $0.pid != Int(getpid()) }, by: { pid_t($0.pid) })
        events.observe(pids: Set(apps.keys).union([WindowServer.frontmostPID()].compactMap { $0 }).subtracting([getpid()]))
        events.watchClose(of: apps.mapValues { Set($0.map(\.id)) })
    }

    func settingsChanged() {
        for session in sessions.values {
            color(session)
            session.panel.alphaValue = opacity(of: session)
        }
    }

    /// Solo Window covers the backdrop and its buttons for a while.
    func soloWindowChanged() {
        for session in sessions.values { session.control.isHidden = model.soloWindowID != nil || !session.panel.isOnActiveSpace }
    }

    private func watchForChanges() {
        guard subscriptions.isEmpty else { return }
        let refresh: () -> Void = { [weak self] in self?.model.refreshLiveStateSoon() }
        events.onWindowsChange = refresh
        events.onWindowClose = { _ in refresh() }
        events.onFrameChange = { _, _ in refresh() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .receive(on: RunLoop.main)
            .sink { _ in refresh() }
            .store(in: &subscriptions)
    }

    // MARK: - Starting and ending

    private func start(on desktop: SpaceState, in snapshot: LiveStateSnapshot, moving step: BackdropStep? = nil) {
        guard desktop.isFullScreen != true else { return model.reportFailure("Backdrop doesn’t work with full-screen apps.") }
        let order = Self.windowOrder()
        let windows = windows(on: desktop, in: snapshot, order: order)
        guard !windows.isEmpty else { return model.reportFailure("There are no windows on this desktop.") }
        guard let id = desktop.macOSID, screen(of: desktop, in: snapshot) != nil else {
            return model.reportFailure("TilePilot can’t find this display right now. Try again in a moment.")
        }

        let ids = windows.map(\.id)
        var place = BackdropPlace(total: ids.count)
        // Where the window picker or a Work Set has its backdrop, this one takes over and moves on from there.
        let other = otherBackdrop(on: desktop)
        if let other, let count = BackdropPlanner.count(of: ids, inFrontOf: other.windowNumber, order: order) {
            place.inFront = count
            place.inFront = max(1, step.flatMap(place.after) ?? count)
            if windows[place.inFront...].contains(where: \.focused) {
                return model.reportFailure("Click a window you want to keep in front first.")
            }
        } else {
            let focused = snapshot.windows.first { $0.focused && $0.space == desktop.index && $0.display == desktop.displayId }
            place.inFront = BackdropPlanner.firstCount(of: ids, focused: focused?.id, order: order)
        }

        let session = Session(color: other?.color)
        session.control.onMove = { [weak self] in self?.move($0, on: id) }
        session.control.onHide = { [weak self] in
            self?.change { if self?.end(id) == true { self?.say("Backdrop hidden.") } }
        }
        sessions[id] = session
        // Out of the way in Mission Control and Show Desktop, unlike Solo Window's, which is up only for a while.
        session.panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        fit(session, to: desktop, in: snapshot)
        color(session)
        session.panel.alphaValue = other == nil ? 0 : opacity(of: session)
        put(session, behind: windows[place.inFront - 1])
        if other == nil {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                session.panel.animator().alphaValue = opacity(of: session)
            }
        } else {
            dismissOtherBackdrop(on: desktop)
        }
        show(place, of: session, windows: windows, on: desktop, in: snapshot, isNew: true)
        watchForChanges()
        model.windowBadgeOverlayRefreshSubject.send()
        model.refreshLiveStateSoon()
    }

    @discardableResult
    private func end(_ id: UInt64?) -> Bool {
        guard let id, let session = sessions.removeValue(forKey: id) else { return false }
        session.panel.close()
        session.control.close()
        if sessions.isEmpty {
            subscriptions.removeAll()
            events.observe(pids: [])
        }
        model.windowBadgeOverlayRefreshSubject.send()
        return true
    }

    private func say(_ message: String) {
        model.lastErrorMessage = nil
        model.lastActionMessage = message
    }

    // MARK: - Looking

    /// Straight from macOS, because a window may have come forward just now.
    private func look(at id: UInt64?) async -> (LiveStateSnapshot, SpaceState)? {
        guard !LoginSession.screenIsLocked else { return nil }
        await model.soloWindow.end()
        let snapshot = model.makeLiveStateSnapshot(from: await model.liveStateService.pollLiveState(includingTiling: false))
        let target = if let id { snapshot.spaces.first { $0.macOSID == id } } else { Self.desktopInUse(in: snapshot) }
        guard !LoginSession.screenIsLocked, snapshot.source == .live, !snapshot.windowServerLooksTransformed,
              let desktop = target, desktop.visible else {
            model.reportFailure("TilePilot can’t tell where the windows are right now. Try again in a moment.")
            return nil
        }
        return (snapshot, desktop)
    }

    /// The one with the focused window. On an empty desktop, an app can still name a window it has elsewhere.
    private static func desktopInUse(in snapshot: LiveStateSnapshot) -> SpaceState? {
        let focused = snapshot.windows.first { $0.focused && $0.isVisible && !$0.isHidden && !$0.isMinimized }?.space
        return snapshot.spaces.first { $0.visible && $0.index == focused } ?? snapshot.spaces.first { $0.visible && $0.focused }
    }

    private static func windowOrder() -> [Int] {
        (NSWindow.windowNumbers(options: [.allApplications]) ?? []).map(\.intValue)
    }

    private func windows(on desktop: SpaceState, in snapshot: LiveStateSnapshot, order: [Int]) -> [WindowState] {
        BackdropPlanner.windows(
            on: desktop.index, display: desktop.displayId,
            among: snapshot.windows.filter { !model.isBackdropSurfaceWindow($0, in: snapshot) }, order: order
        )
    }

    private func place(of session: Session, among windows: [WindowState], order: [Int]) -> BackdropPlace? {
        BackdropPlanner.count(of: windows.map(\.id), inFrontOf: session.panel.windowNumber, order: order)
            .map { BackdropPlace(total: windows.count, inFront: $0) }
    }

    private func scope(of desktop: SpaceState) -> WorkSetScopeKey {
        WorkSetScopeKey(displayID: desktop.displayId, spaceIndex: desktop.index)
    }

    /// The window picker's or a Work Set's backdrop.
    private func otherBackdrop(on desktop: SpaceState) -> (windowNumber: Int, color: OverlayAccentColor)? {
        let scope = scope(of: desktop)
        guard let windowNumber = model.backdropWindowNumbers[scope],
              let shown = model.recentWindowTilerBackdropPresentations[scope] ?? model.workSetBackdropPresentations[scope] else { return nil }
        return (windowNumber, shown.color)
    }

    /// A picker backdrop can temporarily cover a Work Set's. Leave no second layer in the way.
    private func dismissOtherBackdrop(on desktop: SpaceState) {
        let key = scope(of: desktop)
        model.dismissActiveWorkSetBackdrop(for: key)
        model.hideRecentWindowTilerBackdrop(for: key)
    }

    private func screen(of desktop: SpaceState, in snapshot: LiveStateSnapshot) -> NSScreen? {
        snapshot.displays.first { $0.id == desktop.displayId }.flatMap(model.screen(showing:))
    }

    // MARK: - Drawing

    private func put(_ session: Session, behind window: WindowState) {
        session.panel.order(.below, relativeTo: window.id)
        // The next key press reads the order from the window server.
        CATransaction.flush()
        session.changedAt = Date()
    }

    /// Follows its desktop to another display and covers a display that changed size.
    private func fit(_ session: Session, to desktop: SpaceState, in snapshot: LiveStateSnapshot) {
        guard let screen = screen(of: desktop, in: snapshot), session.panel.frame != screen.frame else { return }
        session.panel.setFrame(screen.frame, display: true)
    }

    private func color(_ session: Session) {
        let color = session.color ?? model.backdropSettings.color
        session.panel.configure(frame: session.panel.frame, color: color.nsColor.withAlphaComponent(1))
    }

    private func opacity(of session: Session) -> CGFloat {
        max(0.1, min(1, session.color?.alpha ?? model.backdropSettings.opacity))
    }

    private func show(
        _ place: BackdropPlace, of session: Session, windows: [WindowState], on desktop: SpaceState, in snapshot: LiveStateSnapshot, isNew: Bool
    ) {
        guard let screen = screen(of: desktop, in: snapshot) else { return }
        session.control.isHidden = model.soloWindowID != nil
        session.control.show(
            place, on: screen,
            windows: windows.prefix(place.inFront).map { CGRect(x: $0.frameX, y: $0.frameY, width: $0.frameW, height: $0.frameH) },
            keys: isNew ? keys : nil
        )
        if isNew { say("Backdrop • \(BackdropControl.title(for: place)) in front") }
    }

    /// The shortcuts, for the buttons' tooltips.
    private var keys: BackdropControl.Keys {
        func keys(_ id: FeatureControlID) -> String {
            model.featureControlRow(forID: id)?.shortcutEntry.map { " (\(model.displayShortcutComboSymbols($0)))" } ?? ""
        }
        return .init(forward: keys(AppModel.backdropForwardFeatureID), back: keys(AppModel.backdropBackFeatureID), hide: keys(AppModel.backdropFeatureID))
    }
}
