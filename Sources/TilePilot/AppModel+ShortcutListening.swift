import AppKit
import Foundation

/// TilePilot listens for the shortcuts in skhdrc itself. skhd.zig runs only for lines TilePilot
/// can't handle, or for all of them when the user picks it as a fallback.
@MainActor
extension AppModel {
    private static let shortcutsUseHelperDefaultsKey = "TilePilot.shortcutsUseHelper"

    var shortcutsUseHelper: Bool { UserDefaults.standard.bool(forKey: Self.shortcutsUseHelperDefaultsKey) }

    func setShortcutsUseHelper(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.shortcutsUseHelperDefaultsKey)
        applyShortcuts()
        lastErrorMessage = nil
        lastActionMessage = value ? "skhd.zig now listens for your shortcuts." : "TilePilot now listens for your shortcuts."
    }

    func startListeningForShortcuts() {
        guard shortcutFileWatcher == nil else { return }
        shortcutHelper.stopLeftovers()
        shortcutListener.run = { [weak self] command, isRepeat in self?.runOwnShortcut(command, isRepeat: isRepeat) }
        // Turning the volume up by holding a key is a shell command for someone.
        shortcutListener.repeatsWhileHeld = { [weak self] in self?.shortcutProgram(for: $0)?.repeatsWhileHeld ?? true }
        shortcutListener.onWaiting = { [weak self] in self?.showShortcutReminder(for: $0, after: $1) }
        shortcutHelper.onStateChange = { [weak self] in self?.updateShortcutListeningStatus() }
        shortcutHelper.onUnreadableLine = { [weak self] index, reason in self?.leaveOutShortcutLine(at: index, reason: reason) }
        shortcutFileWatcher = FileWatcher(path: ShortcutFile.path) { [weak self] in
            guard let self, reloadShortcutListening() else { return }
            Task { await self.refreshShortcuts() }
        }
        keyboardLayoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: KeyboardLayoutKeys.changeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reloadShortcutListening()
                // skhd.zig looks up where the letters are only as it starts.
                self.shortcutHelper.restart(environment: self.shortcutEnvironment)
            }
        }
        reloadShortcutListening()
        Task { await removeOldShortcutHelper() }
    }

    func stopListeningForShortcuts() {
        shortcutListener.stop()
        shortcutHelper.stop()
        shortcutFileWatcher?.stop()
        shortcutFileWatcher = nil
        if let keyboardLayoutObserver { DistributedNotificationCenter.default().removeObserver(keyboardLayoutObserver) }
        keyboardLayoutObserver = nil
    }

    /// Reads skhdrc and listens for what it says now. Returns whether anything changed.
    @discardableResult
    func reloadShortcutListening() -> Bool {
        let path = ShortcutFile.path
        let text = ConfigFileStore.readableText(at: path)
        // A file that is there but can't be read is being replaced. The watcher speaks up again.
        guard text != nil || !FileManager.default.fileExists(atPath: path) else { return false }
        let keys = KeyboardLayoutKeys.current()
        let file = ShortcutFile(text ?? "", folder: (path as NSString).deletingLastPathComponent) { keys[$0] }
        guard file != shortcutFile else {
            updateShortcutListeningStatus()
            return false
        }
        shortcutFile = file
        hasShortcutsForYabai = file.statements.contains { WindowCommand.needsYabai($0.text) }
        shortcutPrograms = [:]
        unreadableShortcutLines = [:]
        applyShortcuts()
        return true
    }

    /// Splits the shortcuts between TilePilot and skhd.zig, and starts both on their share.
    func applyShortcuts() {
        guard let file = shortcutFile else { return }
        let plan = ShortcutPlan(
            file, helperTakesAll: shortcutsUseHelper, unreadable: Set(unreadableShortcutLines.keys)
        )
        shortcutPlan = plan
        shortcutListener.listen(
            to: plan.own, quietApps: Set(file.quietApps.map { $0.name.lowercased() }), sequenceTimeout: file.sequenceTimeout
        )
        // Next to another tool that reads skhdrc, skhd.zig would act on the same keys.
        shortcutsYieldToOtherListener = otherShortcutListener != nil
        if plan.helper.isEmpty || shortcutsYieldToOtherListener {
            shortcutHelper.listen(to: nil, environment: [:])
        } else {
            let config = plan.helperConfig(commandFolder: helperService.commandSocketURL.deletingLastPathComponent().path)
            shortcutHelperLines = config.lines
            shortcutHelper.listen(to: config.text, environment: shortcutEnvironment)
        }
        updateShortcutListeningStatus()
    }

    /// Runs with the 30-second health check.
    func shortcutHealthCheck() {
        shortcutListener.checkUp()
        // Another shortcut tool may have come or gone since.
        if (otherShortcutListener != nil) != shortcutsYieldToOtherListener { applyShortcuts() } else { updateShortcutListeningStatus() }
    }

    func updateShortcutListeningStatus() {
        guard let file = shortcutFile, let plan = shortcutPlan else { return }
        let unreadable = unreadableShortcutLines.map { ShortcutFile.Problem(line: $0.key, text: "skhd.zig can’t read this line: \($0.value)") }
        let status = ShortcutListeningStatus(
            own: plan.own.count,
            helped: plan.helperShortcutCount,
            helperTakesAll: shortcutsUseHelper,
            helper: shortcutHelper.state,
            otherListener: otherShortcutListener,
            needsAccessibility: shortcutListener.needsAccessibility,
            problems: (file.problems + plan.repeats + unreadable).sorted { $0.line < $1.line }
        )
        if status != shortcutListening { shortcutListening = status }
        let issues = status.problems.map { "Line \($0.line): \($0.text)" }
        if issues != shortcutParseIssues { shortcutParseIssues = issues }
    }

    /// Puts a saved skhdrc to work, then says what doesn't.
    func applySavedShortcuts(saying message: String? = nil) async {
        reloadShortcutListening()
        // Doctor refresh clears action feedback, so the result comes after it.
        await refreshDoctor()
        if let message { lastActionMessage = message }
        lastErrorMessage = shortcutListening.problems.first.map { "Line \($0.line) of skhdrc: \($0.text)" }
    }

    func applyShortcutsAfterRawFileSave() {
        reloadShortcutListening()
        filesLastActionMessage = "Saved. Your shortcuts are up to date."
        filesLastErrorMessage = shortcutListening.problems.first.map { "Line \($0.line): \($0.text)" }
    }

    private func leaveOutShortcutLine(at index: Int, reason: String) {
        guard shortcutHelperLines.indices.contains(index), shortcutHelperLines[index] > 0 else { return }
        unreadableShortcutLines[shortcutHelperLines[index]] = reason
        applyShortcuts()
    }

    /// Whether skhdrc has something for these keys.
    func shortcutsUse(_ chord: ShortcutChord) -> Bool {
        shortcutFile?.statements.contains { statement in
            switch statement.content {
            case .shortcut(let binding): binding.chords.contains(chord)
            case .extra(let chords): chords.contains(chord)
            case .mode, .definition, .setting: false
            }
        } ?? false
    }

    // MARK: - Other listeners

    private var otherShortcutListener: String? {
        ShortcutHelper.otherListener(ours: [
            helperService.bundledHelperURL(for: .shortcutListener)?.path, helperService.managedHelperURL(for: .shortcutListener).path,
        ].compactMap { $0 })
    }

    /// TilePilot 0.4 kept a program of its own running for shortcuts, which would take the keys
    /// before TilePilot sees them. One the user runs stays.
    private func removeOldShortcutHelper() async {
        // A copy opened from a disk image is only a visitor.
        guard helperService.hasOldShortcutHelper, !isRunningFromTemporaryAppLocation else { return }
        let startedAtLogin = helperService.hasLaunchAgent(for: .shortcutListener)
        prependCommandLogs(await helperService.removeOldShortcutHelper())
        managedHelperInstallState = helperService.loadInstallState()
        updateShortcutListeningStatus()
        // Shortcuts worked from login on, even without TilePilot. Keep it that way.
        guard startedAtLogin, !startsAtLogon else { return }
        enableStartAtLogon()
        guard startsAtLogon else { return }
        shortcutReminder.show(
            "TilePilot now listens for your shortcuts itself, so it starts when you log in. You can change that in its Settings tab.",
            systemImage: "keyboard", seconds: 12
        )
    }

    /// Stops the user's other shortcut tool, so TilePilot gets every key.
    func stopOtherShortcutListener() {
        Task {
            prependCommandLogs(await helperService.stopExternalHelper(.shortcutListener))
            applyShortcuts()
            let stillRuns = shortcutListening.otherListener != nil
            lastErrorMessage = stillRuns ? "The other shortcut tool is still running. Quit it where you started it." : nil
            lastActionMessage = stillRuns ? nil : "TilePilot now listens for your shortcuts."
        }
    }

    // MARK: - Running

    private func shortcutProgram(for command: String) -> ShortcutProgram? {
        if let known = shortcutPrograms[command] { return known }
        let program = ShortcutProgram(command)
        shortcutPrograms[command] = .some(program)
        return program
    }

    private func runOwnShortcut(_ command: String, isRepeat: Bool) {
        // A held key waits for its last step instead of piling up.
        guard let program = shortcutProgram(for: command) else {
            if !isRepeat || !runningShellShortcuts.contains(command) { runShellShortcut(command) }
            return
        }
        if isRepeat, runningShortcuts > 0 { return }
        run(program)
    }

    /// Carries out a command that takes no shell. With a label, TilePilot's window says that it ran.
    func run(_ program: ShortcutProgram, label: String? = nil) {
        runningShortcuts += 1
        // App Nap would make every step several times slower.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Shortcut")
        // Only the outcome counts here, whatever the single steps report.
        Self.$notesFailures.withValue(false) {
            _ = Task {
                // What a link opens says itself what goes wrong.
                let failure = await program.run(
                    window: { await self.queueWindowCommand($0, isPartOfMore: !program.isOneCommand).value }, link: { self.openLink?($0) }
                )
                if let failure {
                    let reason = failure.stderr.isEmpty ? "yabai didn’t answer in time." : failure.stderr
                    // "--toggle float --grid …" centers a window and, pressed again, gives it back its tile.
                    if program.isOneCommand || !reason.contains("a managed window") { showWhyNothingHappened(reason) }
                } else if let label {
                    lastActionMessage = "Ran shortcut: \(label)"
                    lastErrorMessage = nil
                }
                runningShortcuts -= 1
                // Some actions keep going after their link is opened.
                try? await Task.sleep(for: .seconds(2))
                ProcessInfo.processInfo.endActivity(activity)
            }
        }
    }

    /// Runs a command in the user's shell. Its output goes to a log in TilePilot's support folder.
    private func runShellShortcut(_ command: String) {
        let startedAt = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shortcutFile?.shell ?? ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        process.arguments = ["-c", command]
        process.environment = shortcutEnvironment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        let output = shortcutLog() ?? FileHandle.nullDevice
        let logEnd = (try? output.offset()) ?? 0
        process.standardOutput = output
        process.standardError = output
        process.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            let failed = status != 0 && ended.terminationReason == .exit
            DispatchQueue.main.async {
                // Long after the press, nobody wonders. And a command that fails without a word may only be a test.
                if failed, Date().timeIntervalSince(startedAt) < 10, let reason = self?.lastShortcutOutput(after: logEnd) {
                    self?.showWhyNothingHappened(reason)
                }
                self?.runningShellShortcuts.remove(command)
                self?.appendCommandLog(from: CommandResult(
                    command: command, startedAt: startedAt, endedAt: Date(), exitStatus: status,
                    stdout: "", stderr: "", errorType: status == 0 ? .none : .nonZeroExit
                ))
            }
        }
        do {
            try process.run()
            runningShellShortcuts.insert(command)
        } catch {
            reportFailure("A shortcut couldn’t run its command: \(error.localizedDescription)")
        }
    }

    /// Commands find TilePilot's stand-in for yabai first, then the usual places.
    private var shortcutEnvironment: [String: String] {
        var environment = helperService.environmentWithManagedHelpers()
        let home = NSHomeDirectory()
        let extra = (shortcutFile?.searchPaths ?? []).map {
            NSString(string: $0.replacingOccurrences(of: "$HOME", with: home)).expandingTildeInPath
        }
        environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        return environment
    }

    /// What the log got after this place in it, or nil when that says nothing.
    private func lastShortcutOutput(after offset: UInt64) -> String? {
        guard let log = try? FileHandle(forReadingFrom: helperService.shortcutLogURL), (try? log.seek(toOffset: offset)) != nil,
              let data = try? log.readToEnd() else { return nil }
        let output = String(decoding: data, as: UTF8.self)
        return output.allSatisfy(\.isWhitespace) ? nil : output
    }

    private func shortcutLog() -> FileHandle? {
        let url = helperService.shortcutLogURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        // Start over once it is big. Nobody reads that far back.
        if size == nil || size! > 256 * 1024 { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }
}

extension ShortcutFile {
    static let path = NSString(string: "~/.config/skhd/skhdrc").expandingTildeInPath

    /// The file a command starts with, or nil when that is only a name, as in "open -a Mail".
    static func programPath(in command: String) -> String? {
        let text = command.drop(while: \.isWhitespace)
        let word = text.first.flatMap { "\"'".contains($0) ? $0 : nil }.map { quote in text.dropFirst().prefix { $0 != quote } }
            ?? text.prefix { !$0.isWhitespace }
        // Shortcuts run in the home folder.
        if word.hasPrefix("./") { return "\(NSHomeDirectory())/\(word.dropFirst(2))" }
        return word.hasPrefix("/") || word.hasPrefix("~/") ? NSString(string: String(word)).expandingTildeInPath : nil
    }
}
