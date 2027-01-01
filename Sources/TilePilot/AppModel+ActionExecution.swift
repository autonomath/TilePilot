import Foundation

extension AppModel {
    private func shortcutCommandTimeout(for commandText: String) -> TimeInterval {
        let normalized = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.contains("~/.config/yabai/scripts/") || normalized.contains("/.config/yabai/scripts/") {
            return 15.0
        }
        return 3.0
    }

    func performTilePilotAction(_ actionID: TilePilotActionID) {
        guard activeActionID == nil else { return }
        if let message = actionDisabledReason {
            actionsLastErrorMessage = message
            actionsLastActionMessage = nil
            lastErrorMessage = message
            lastActionMessage = nil
            return
        }

        actionsLastErrorMessage = nil
        actionsLastActionMessage = nil

        Task { [weak self] in
            guard let self else { return }
            await self.runTilePilotAction(actionID)
        }
    }

    func runShortcutCommand(_ commandText: String, shortcutLabel: String) {
        if lastActionMessage != nil { lastActionMessage = nil }
        // Tiling a desktop may start yabai, which can take longer than a shell command gets.
        if let program = ShortcutProgram(commandText) { return run(program, label: shortcutLabel) }
        Self.$notesFailures.withValue(true) { performShortcutCommand(commandText, shortcutLabel: shortcutLabel) }
    }

    private func performShortcutCommand(_ commandText: String, shortcutLabel: String) {
        Task { [weak self] in
            guard let self else { return }
            let timeout = self.shortcutCommandTimeout(for: commandText)
            let result = await self.doctorService.runSupportCommand(
                ShellCommand("/bin/zsh", ["-lc", commandText], timeout: timeout)
            )
            self.prependCommandLogs([CommandLogEntry(result, command: "shortcut: \(shortcutLabel)")])

            if result.isSuccess {
                self.lastActionMessage = "Ran shortcut: \(shortcutLabel)"
                self.lastErrorMessage = nil
                Task {
                    await self.refreshLiveState()
                }
            } else {
                let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.errorType == .timeout {
                    self.lastErrorMessage = "Shortcut timed out after \(Int(timeout))s: \(shortcutLabel)"
                } else {
                    self.lastErrorMessage = stderr.isEmpty ? "Shortcut command failed: \(shortcutLabel)" : "Shortcut failed: \(stderr)"
                }
                self.lastActionMessage = nil
            }
        }
    }

    func runSupportCommand(_ command: ShellCommand, successMessage: String) {
        guard !isRefreshing else { return }
        Task { [weak self] in
            guard let self else { return }
            let result = await self.doctorService.runSupportCommand(command)
            self.appendCommandLog(from: result)
            if result.isSuccess {
                self.lastActionMessage = successMessage
                self.lastErrorMessage = nil
                Task {
                    await self.refreshLiveState()
                    await self.refreshDoctor()
                    await self.refreshBootstrapSetup()
                    await self.refreshWindowBehaviorConfig()
                }
            } else {
                let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if result.command.contains("yabai"), stderr.contains("could not connect") {
                    self.lastErrorMessage = "yabai is not running. Start yabai, then try again."
                } else if result.command.contains("yabai"), (stderr.contains("no such file") || stderr.contains("not found")) {
                    self.lastErrorMessage = "yabai is not installed or not available in PATH."
                } else {
                    self.lastErrorMessage = "Command failed: \(result.command)"
                }
                self.lastActionMessage = nil
            }
        }
    }

    var actionCards: [TilePilotActionCard] {
        let disabledReason = actionDisabledReason
        return TilePilotActionID.allCases.map { actionID in
            let meta = TilePilotActionCatalog.meta(for: actionID)
            return TilePilotActionCard(
                id: actionID,
                title: meta.title,
                subtitle: meta.subtitle,
                category: meta.category,
                disabledReason: disabledReason
            )
        }
    }

    func appendCommandLog(from result: CommandResult) {
        prependCommandLogs([CommandLogEntry(result)])
    }

    func prependCommandLogs(_ logs: [CommandLogEntry]) {
        guard !logs.isEmpty else { return }
        commandLogs = Array((logs + commandLogs).prefix(200))
    }

    func actionCard(for actionID: TilePilotActionID) -> TilePilotActionCard? {
        actionCards.first(where: { $0.id == actionID })
    }

    private func runTilePilotAction(_ actionID: TilePilotActionID) async {
        activeActionID = actionID
        defer { activeActionID = nil }

        if actionID == .fillWorkArea {
            let outcome = await fillWorkArea()
            if outcome.isError {
                actionsLastErrorMessage = outcome.message
                actionsLastActionMessage = nil
                lastErrorMessage = outcome.message
                lastActionMessage = nil
            } else {
                actionsLastActionMessage = outcome.message
                actionsLastErrorMessage = nil
                lastActionMessage = outcome.message
                lastErrorMessage = nil
            }
            return
        }

        let beforeSignature = liveStateSignature()
        let commands = TilePilotActionCatalog.commands(for: actionID)
        guard !commands.isEmpty else {
            actionsLastErrorMessage = "This action is not available yet."
            actionsLastActionMessage = nil
            lastErrorMessage = actionsLastErrorMessage
            lastActionMessage = nil
            return
        }

        for command in commands {
            let result = await queueWindowCommand(command, isPartOfMore: false).value
            if !result.isSuccess {
                actionsLastErrorMessage = TilePilotActionCatalog.meta(for: actionID).title + " didn’t work."
                if !result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    actionsLastErrorMessage = TilePilotActionCatalog.failureMessage(for: actionID, commandResult: result)
                }
                actionsLastActionMessage = nil
                lastErrorMessage = actionsLastErrorMessage
                lastActionMessage = nil
                return
            }
        }

        await refreshLiveState()

        let afterSignature = liveStateSignature()
        if beforeSignature != nil, beforeSignature == afterSignature {
            actionsLastActionMessage = "\(TilePilotActionCatalog.meta(for: actionID).title) ran, but nothing visibly changed."
        } else {
            actionsLastActionMessage = "\(TilePilotActionCatalog.meta(for: actionID).title) completed."
        }
        actionsLastErrorMessage = nil
        lastActionMessage = actionsLastActionMessage
        lastErrorMessage = nil
    }

    private func liveStateSignature() -> String? {
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot else { return nil }
        let focusedWindow = snapshot.windows.first(where: \.focused)?.id ?? -1
        let focusedSpace = snapshot.spaces.first(where: \.focused)?.index ?? -1
        let layouts = snapshot.spaces.map { "\($0.index):\($0.layout ?? "?")" }.joined(separator: ",")
        return [
            snapshot.source.rawValue,
            String(snapshot.windows.count),
            String(focusedWindow),
            String(focusedSpace),
            layouts,
        ].joined(separator: "|")
    }

    /// Why no action can run right now, or nil when they can.
    private var actionDisabledReason: String? {
        if let windowControlDisabledReason { return windowControlDisabledReason }
        guard let snapshot = latestLiveStateSnapshot ?? liveStateSnapshot else {
            return "TilePilot is still loading your windows. Try again in a moment."
        }
        guard snapshot.source == .live else {
            return "TilePilot can’t read your windows right now. Try again in a moment."
        }
        return activeActionID == nil ? nil : "Another action is already running."
    }
}
