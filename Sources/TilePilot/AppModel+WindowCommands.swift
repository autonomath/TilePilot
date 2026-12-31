import AppKit
import Foundation

/// Window actions, done by TilePilot itself and logged like commands.
@MainActor
extension AppModel {
    /// Moving and focusing windows takes Accessibility access for TilePilot.
    var canControlWindows: Bool { AXIsProcessTrusted() }

    var windowControlDisabledReason: String? {
        canControlWindows ? nil : "Turn on TilePilot in System Settings > Privacy & Security > Accessibility first."
    }

    /// Adds a result to the command log and tells whether it worked.
    @discardableResult
    func logged(_ result: CommandResult) -> Bool {
        appendCommandLog(from: result)
        return result.isSuccess
    }

    func placeWindow(_ window: WindowState, at frame: CGRect) async -> Bool {
        logged(await WindowControl.setFrame(frame, windowID: window.id, pid: window.pid))
    }

    /// Places windows at the same time, so a slow app doesn't hold up the others.
    func placeWindows(_ placements: [(window: WindowState, frame: CGRect)]) async -> (updated: Int, failed: Int) {
        await withTaskGroup(of: CommandResult.self) { group in
            for placement in placements {
                let (id, pid) = (placement.window.id, placement.window.pid)
                group.addTask { await WindowControl.setFrame(placement.frame, windowID: id, pid: pid) }
            }
            var updated = 0
            var failed = 0
            for await result in group {
                if logged(result) { updated += 1 } else { failed += 1 }
            }
            return (updated, failed)
        }
    }

    // MARK: - Commands written for yabai

    /// Listens for the "yabai" script that shortcuts run.
    func startCommandListener() {
        // The socket is in the folder this creates.
        helperService.installCommands()
        commandListener.start(path: helperService.commandSocketURL.path) { [weak self] words in
            guard let self else { return .init(succeeded: false, text: "TilePilot is quitting.") }
            return await self.answerYabaiCommand(words)
        }
    }

    private func answerYabaiCommand(_ words: [String]) async -> CommandListener.Reply {
        guard words.first == "query" else {
            let result = await queueWindowCommand(words).value
            return .init(succeeded: result.isSuccess, text: result.isSuccess ? result.stdout : result.stderr)
        }
        // A query sees what the commands before it did.
        _ = await windowCommandTask?.value
        guard let state = await liveStateService.pollLiveState(includingTiling: false).state,
              let json = YabaiQueryAnswer.json(for: Array(words.dropFirst()), state: state, marked: windowsToTile) else {
            return .init(succeeded: false, text: "TilePilot has no answer to that query while yabai is off.")
        }
        return .init(succeeded: true, text: json)
    }

    /// Queues a command from a shortcut or script, so that several run in the order they were written.
    /// `isPartOfMore` is off for a shortcut that does nothing else.
    @discardableResult
    func queueWindowCommand(_ arguments: [String], isPartOfMore: Bool = true) -> Task<CommandResult, Never> {
        let previous = windowCommandTask
        let task = Task {
            _ = await previous?.value
            let result = await runWindowCommand(arguments, isPartOfMore: isPartOfMore)
            if !result.isSuccess {
                lastErrorMessage = result.stderr
                lastActionMessage = nil
            }
            return result
        }
        windowCommandTask = task
        return task
    }

    /// Carries out a yabai command. Tiles are yabai's business; TilePilot does the rest itself, so
    /// it works whether yabai runs or not.
    @discardableResult
    func runWindowCommand(_ arguments: [String], isPartOfMore: Bool = false) async -> CommandResult {
        // A key press is waiting. App Nap would make every step several times slower.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Window command")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let words = arguments.first == "-m" ? Array(arguments.dropFirst()) : arguments
        guard let steps = WindowCommand.parse(words) else {
            return await runStep(nil, words: words, isPartOfMore: isPartOfMore)
        }
        var result = await runStep(steps[0], words: steps[0].words, isPartOfMore: isPartOfMore)
        for step in steps.dropFirst() where result.isSuccess {
            result = await runStep(step, words: step.words, isPartOfMore: isPartOfMore)
        }
        return result
    }

    /// "step" is nil for something only yabai knows.
    private func runStep(_ step: WindowCommand.Step?, words: [String], isPartOfMore: Bool) async -> CommandResult {
        let startedAt = Date()
        func finish(_ failure: String?) -> CommandResult {
            let result = WindowControl.result(words.joined(separator: " "), startedAt: startedAt, failure: failure)
            appendCommandLog(from: result)
            refreshLiveStateSoon()
            return result
        }
        func askYabai() async -> CommandResult {
            let result = await doctorService.runSupportCommand(yabaiCommand(["-m"] + words, timeout: 1.5))
            appendCommandLog(from: result)
            refreshLiveStateSoon()
            return result
        }

        guard let step else {
            guard !RunningYabai.isRunning else { return await askYabai() }
            return finish("This needs yabai, which runs only while a desktop is tiled.")
        }
        if let windowControlDisabledReason {
            // yabai has Accessibility access of its own.
            return RunningYabai.isRunning ? await askYabai() : finish(windowControlDisabledReason)
        }
        let asksAboutTiles = step.command.dependsOnTiles && RunningYabai.isRunning
        guard let state = await liveStateService.pollLiveState(includingTiling: asksAboutTiles).state else {
            return finish("macOS isn’t sharing its list of windows right now.")
        }
        let window = step.windowID.map { id in state.windows.first { $0.id == id } } ?? state.windows.first(where: \.focused)
        let windowIsTiled = window.map { isTiled($0, in: state.spaces) } ?? false
        let desktop = state.spaces.first(where: \.focused)

        switch step.command {
        case .setLayout(let layout, let index):
            guard let target = index.map({ index in state.spaces.first { $0.index == index } }) ?? desktop else {
                return finish("There’s no such desktop.")
            }
            let name = layout == "stack" ? "Stack Layout" : isTiledLayout(layout) ? "Desktop Tiling On" : "Desktop Tiling Off"
            let changed = await undoably(name, desktop: target.index) { await setDesktopLayout(layout, spaceIndex: target.index) }
            return finish(changed ? nil : lastErrorMessage ?? "Tiling didn’t start.")
        case .toggleFloating where isPartOfMore:
            // yabai lets a script pick windows on a floating desktop first and tile the desktop after.
            guard !RunningYabai.isRunning else { return await askYabai() }
            guard let window else { return finish("No focused window.") }
            windowsToTile.formSymmetricDifference([window.id])
            return finish(nil)
        case .rearrangeTiles, .toggleFloating:
            guard isTiledLayout(state.spaces.first { $0.index == window?.space ?? desktop?.index }?.layout) else {
                return finish(step.command == .toggleFloating
                    ? "Tiling is off on this desktop, so its windows already float."
                    : "Tiling is off on this desktop, so there are no tiles to arrange.")
            }
            return await askYabai()
        case .focusDesktop(let place):
            guard let desktop,
                  let target = place.resolved(from: desktop.index, in: desktops(like: desktop, for: place, in: state)) else {
                return finish(noDesktop(place))
            }
            // "window --space 2; space --focus 2" is how a shortcut takes a window along.
            let companion = windowSentAhead.flatMap { sent in
                sent.desktop == target && Date().timeIntervalSince(sent.at) < 2 ? state.windows.first { $0.id == sent.id } : nil
            }
            windowSentAhead = nil
            let switched = await focusDesktopInternal(
                index: target, updateMessages: false, megamapCapturePolicy: .incremental, preferredWindowID: companion?.id
            )
            if switched, let companion { _ = await focusWindowWithRestore(windowID: companion.id, knownWindow: companion) }
            return finish(switched ? nil : "Could not switch to Desktop \(target).")
        case .focusDisplay(let place):
            guard let desktops = WindowServer.desktops(),
                  let display = neighborDisplay(place, of: await desktopWithKeyboard(in: desktops)?.displayIndex, in: state),
                  let target = desktops.spaces.first(where: { $0.displayIndex == display && $0.isVisible }) else {
                return finish("There’s no other display.")
            }
            let switched = await focusDesktopInternal(index: target.index, updateMessages: false, megamapCapturePolicy: .none)
            return finish(switched ? nil : "Could not switch to the other display.")
        default:
            break
        }

        guard let window else { return finish(step.windowID == nil ? "No focused window." : "That window is gone.") }
        switch step.command {
        case .focusWindow:
            return finish(await focusWindowWithRestore(windowID: window.id, knownWindow: window) ? nil : "Could not focus \(window.app).")
        case .focusToward(let direction):
            // yabai would go to tiles behind a backdrop, too.
            if windowIsTiled, !backdrop.isOn(desktop: window.space) {
                let result = await askYabai()
                if result.isSuccess { return result }
            }
            guard let target = neighbor(of: window, toward: direction, in: state) else { return finish(Self.noWindowThatWay) }
            return finish(await focusWindowWithRestore(windowID: target.id, knownWindow: target) ? nil : "Could not focus \(target.app).")
        case .close:
            return finish(failure(await WindowControl.close(windowID: window.id, pid: window.pid)))
        case .minimize:
            return finish(failure(await WindowControl.setMinimized(true, windowID: window.id, pid: window.pid)))
        case .raise:
            return finish(failure(await WindowControl.raise(windowID: window.id, pid: window.pid)))
        case .fill:
            if windowIsTiled { return await askYabai() }
            let outcome = await fillWorkArea(windowID: window.id)
            return finish(outcome.isError ? outcome.message : nil)
        case .sendToDesktop where windowIsTiled, .sendToDisplay where windowIsTiled:
            // yabai closes the gap it leaves.
            let result = await askYabai()
            if result.isSuccess, window.focused, case .sendToDesktop(let place, _) = step.command, let desktop,
               let target = place.resolved(from: desktop.index, in: desktops(like: desktop, for: place, in: state)) {
                windowSentAhead = (window.id, target, Date())
            }
            return result
        case .sendToDesktop(let place, let follow):
            guard let source = state.spaces.first(where: { $0.index == window.space }),
                  let target = place.resolved(from: source.index, in: desktops(like: source, for: place, in: state)) else {
                return finish(noDesktop(place))
            }
            return finish(await send(window, toDesktop: target, follow: follow, in: state))
        case .sendToDisplay(let place, let follow):
            guard let display = neighborDisplay(place, of: window.display, in: state),
                  let target = state.spaces.first(where: { $0.displayId == display && $0.visible }) else {
                return finish("There’s no other display.")
            }
            return finish(await send(window, toDesktop: target.index, follow: follow, in: state))
        default:
            // Everything left moves or resizes the window. yabai does that for its tiles.
            if windowIsTiled { return await askYabai() }
            guard let display = state.displays.first(where: { $0.id == window.display }) else { return finish("The window’s display is gone.") }
            let area = resolvedWorkArea(for: display) ?? workAreaVisibleFrame(for: display) ?? workAreaDisplayFrame(for: display)
            let current = CGRect(x: window.frameX, y: window.frameY, width: window.frameW, height: window.frameH)
            guard let frame = step.command.frame(from: current, area: area) else { return finish("TilePilot can’t do this without yabai.") }
            return finish(failure(await WindowControl.setFrame(frame, windowID: window.id, pid: window.pid)))
        }
    }

    private func noDesktop(_ place: WindowCommand.Place) -> String {
        switch place {
        case .number(let number): "There’s no Desktop \(number)."
        case .next, .last: "This is the last desktop."
        case .previous, .first: "This is the first desktop."
        }
    }

    private func failure(_ result: CommandResult) -> String? {
        result.isSuccess ? nil : result.stderr
    }

    /// Moves a window to a desktop. When it leaves a visible desktop for a hidden one, focus either
    /// goes along or passes to the next window, so typing can't end up in a window out of sight.
    private func send(_ window: WindowState, toDesktop target: Int, follow: Bool, in state: LiveStateService.State) async -> String? {
        let result = await WindowControl.send(windowID: window.id, toDesktop: target)
        guard result.isSuccess else { return result.stderr }
        if !follow, window.focused { windowSentAhead = (window.id, target, Date()) }
        if follow {
            _ = await focusWindowWithRestore(windowID: window.id, knownWindow: window)
        } else if window.focused, state.spaces.first(where: { $0.index == target })?.visible == false {
            let next = state.windows
                .filter { $0.space == window.space && $0.id != window.id && $0.hasWindowServerMatch && $0.isRuntimeManageable }
                .min { ($0.windowServerOrderIndex ?? .max) < ($1.windowServerOrderIndex ?? .max) }
            if let next {
                logged(await WindowControl.focus(windowID: next.id, pid: next.pid))
            } else if let display = WindowServer.desktops()?.displays.first(where: { $0.index == window.display }) {
                _ = WindowServer.focusEmptyDesktop(on: display)
            }
        }
        return nil
    }

    func neighbor(of window: WindowState, toward direction: WindowCommand.Direction, in state: LiveStateService.State) -> WindowState? {
        let visible = backdrop.uncovered(state.windows.filter { $0.isVisible && !$0.isMinimized && !$0.isHidden && $0.hasWindowServerMatch })
            .sorted(by: workSetWindowSort)
        let side: DirectionalShortcutDirection = switch direction {
        case .west: .left
        case .east: .right
        case .north: .up
        case .south: .down
        }
        return DirectionalFocusPlanner.target(
            from: window.id,
            toward: side,
            among: visible.map { ($0.id, CGRect(x: $0.frameX, y: $0.frameY, width: $0.frameW, height: $0.frameH)) }
        ).flatMap { id in visible.first { $0.id == id } }
    }

    /// "Next" and "previous" stay on one display. A number can name any desktop.
    private func desktops(like desktop: SpaceState, for place: WindowCommand.Place, in state: LiveStateService.State) -> [Int] {
        if case .number = place { return state.spaces.map(\.index) }
        return state.spaces.filter { $0.displayId == desktop.displayId }.map(\.index)
    }

    /// The display a command names, going around at either end.
    private func neighborDisplay(_ place: WindowCommand.Place, of display: Int?, in state: LiveStateService.State) -> Int? {
        let all = state.displays.map(\.id)
        guard let display, all.count > 1 else { return nil }
        let target = place.resolved(from: display, in: all) ?? (place == .next ? all.first : place == .previous ? all.last : nil)
        return target == display ? nil : target
    }
}
