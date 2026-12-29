import ApplicationServices
import Darwin
import Foundation

struct ShellCommand: Sendable {
    let executable: String
    let arguments: [String]
    let timeout: TimeInterval

    init(_ executable: String, _ arguments: [String] = [], timeout: TimeInterval = 2.0) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
    }

    var displayString: String {
        ([executable] + arguments).joined(separator: " ")
    }
}

final class CommandRunner: @unchecked Sendable {
    // Drain both streams while the child runs. Waiting for exit before reading
    // lets a full pipe block the child forever. Nonblocking reads also keep a
    // descendant that inherited a pipe from holding up command completion.
    private final class OutputCapture {
        let pipe = Pipe()
        private var data = Data()
        private var buffer = [UInt8](repeating: 0, count: 16_384)
        private var reachedEOF = false

        var pollDescriptor: Int32 { reachedEOF ? -1 : pipe.fileHandleForReading.fileDescriptor }

        init() throws {
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(descriptor, F_GETFL)
            guard flags != -1, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) != -1 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }

        deinit {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }

        func drain() {
            guard !reachedEOF else { return }
            // Bound each pass so a noisy stream cannot starve the other stream
            // or prevent the command deadline from being checked.
            for _ in 0..<64 {
                let count = Darwin.read(pipe.fileHandleForReading.fileDescriptor, &buffer, buffer.count)
                if count > 0 {
                    data.append(contentsOf: buffer.prefix(count))
                } else if count == -1 && errno == EINTR {
                    continue
                } else {
                    if count == 0 { reachedEOF = true }
                    break // EOF or no bytes currently available (EAGAIN).
                }
            }
        }

        var text: String { String(decoding: data, as: UTF8.self) }
    }

    func run(_ command: ShellCommand) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: self.runSync(command))
            }
        }
    }

    /// Nil when the command isn't one for TilePilot's yabai, or yabai isn't listening.
    private func askYabaiDirectly(_ command: ShellCommand) -> CommandResult? {
        guard command.arguments.first == "-m",
              command.executable == ManagedHelperService.shared.managedHelperURL(for: .yabai).path else { return nil }
        let startedAt = Date()
        let answer = YabaiSocket.send(Array(command.arguments.dropFirst()), timeout: command.timeout)
        func result(_ status: Int32?, _ stdout: String = "", _ stderr: String = "", _ error: CommandErrorType = .none) -> CommandResult {
            CommandResult(
                command: command.displayString, startedAt: startedAt, endedAt: Date(), exitStatus: status,
                stdout: stdout, stderr: stderr, errorType: error
            )
        }
        switch answer {
        case .success(let text): return result(0, text)
        case .failure(let text): return result(1, "", text, .nonZeroExit)
        case .timedOut: return result(nil, "", "yabai took too long to answer.", .timeout)
        case .unreachable: return nil
        }
    }

    private func runSync(_ command: ShellCommand) -> CommandResult {
        if let answer = askYabaiDirectly(command) { return answer }
        let startedAt = Date()
        let process = Process()
        let stdoutCapture: OutputCapture
        let stderrCapture: OutputCapture

        do {
            stdoutCapture = try OutputCapture()
            stderrCapture = try OutputCapture()
            process.executableURL = URL(fileURLWithPath: command.executable)
            process.arguments = command.arguments
            process.standardOutput = stdoutCapture.pipe
            process.standardError = stderrCapture.pipe
            process.environment = mergedEnvironmentForGUIApp()
            try process.run()
        } catch {
            let endedAt = Date()
            return CommandResult(
                command: command.displayString,
                startedAt: startedAt,
                endedAt: endedAt,
                exitStatus: nil,
                stdout: "",
                stderr: error.localizedDescription,
                errorType: .launchFailure
            )
        }

        func waitForOutput() {
            var descriptors = [
                pollfd(fd: stdoutCapture.pollDescriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: stderrCapture.pollDescriptor, events: Int16(POLLIN), revents: 0),
            ]
            // Wake as soon as either stream has data instead of throttling large
            // responses to one pipe buffer per sleep interval.
            _ = poll(&descriptors, nfds_t(descriptors.count), 10)
        }

        let deadline = ProcessInfo.processInfo.systemUptime + command.timeout
        var didTimeout = false
        while process.isRunning {
            stdoutCapture.drain()
            stderrCapture.drain()
            if ProcessInfo.processInfo.systemUptime >= deadline {
                didTimeout = true
                process.terminate()
                break
            }
            waitForOutput()
        }

        if didTimeout {
            let terminationDeadline = ProcessInfo.processInfo.systemUptime + 0.2
            while process.isRunning && ProcessInfo.processInfo.systemUptime < terminationDeadline {
                stdoutCapture.drain()
                stderrCapture.drain()
                waitForOutput()
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        stdoutCapture.drain()
        stderrCapture.drain()

        let endedAt = Date()

        let errorType: CommandErrorType
        if didTimeout {
            errorType = .timeout
        } else if process.terminationStatus != 0 {
            errorType = .nonZeroExit
        } else {
            errorType = .none
        }

        return CommandResult(
            command: command.displayString,
            startedAt: startedAt,
            endedAt: endedAt,
            exitStatus: process.terminationStatus,
            stdout: stdoutCapture.text,
            stderr: stderrCapture.text,
            errorType: errorType
        )
    }

    private func mergedEnvironmentForGUIApp() -> [String: String] {
        ManagedHelperService.shared.environmentWithManagedHelpers()
    }
}

struct DoctorRunResult: Sendable {
    let snapshot: DoctorSnapshot
    let commandLogs: [CommandLogEntry]
}

final class DoctorService: @unchecked Sendable {
    private let runner = CommandRunner()

    /// `tilingIsNeeded` tells whether yabai should be running. Otherwise it being off is fine.
    func runDoctor(tilingIsNeeded: Bool) async -> DoctorRunResult {
        async let yabaiVersionTask = runner.run(yabaiCommand(["--version"], timeout: 1.2))
        async let yabaiDaemonTask = runner.run(.init("/usr/bin/pgrep", ["-x", "yabai"], timeout: 1.0))
        async let mruSpacesTask = runner.run(.init("/usr/bin/defaults", ["read", "com.apple.dock", "mru-spaces"], timeout: 1.0))
        async let spansDisplaysTask = runner.run(.init("/usr/bin/defaults", ["read", "com.apple.spaces", "spans-displays"], timeout: 1.0))
        async let yabaiQueryTask = tilingIsNeeded ? runner.run(yabaiCommand(["-m", "query", "--displays"], timeout: 1.5)) : nil

        let yabaiVersionResult = await yabaiVersionTask
        let yabaiDaemonResult = await yabaiDaemonTask
        // macOS defaults: Spaces rearrange automatically; displays have separate Spaces.
        let mruSpacesResult = Self.usingMacOSDefaultIfUnset(await mruSpacesTask, defaultValue: "1")
        let spansDisplaysResult = Self.usingMacOSDefaultIfUnset(await spansDisplaysTask, defaultValue: "0")
        let yabaiQueryResult = await yabaiQueryTask
        let commandResultsForLogs = [
            yabaiVersionResult,
            yabaiDaemonResult,
            mruSpacesResult,
            spansDisplaysResult,
        ] + [yabaiQueryResult].compactMap { $0 }
        let commandLogs = makeCommandLogs(commandResultsForLogs)

        let missionChecks = [
            missionControlCheckForMRUSpaces(mruSpacesResult),
            missionControlCheckForSpansDisplays(spansDisplaysResult),
        ]

        let accessibilityTrusted = AXIsProcessTrusted()
        let capabilities = buildCapabilities(
            accessibilityTrusted: accessibilityTrusted,
            yabaiVersionResult: yabaiVersionResult,
            yabaiDaemonResult: yabaiDaemonResult,
            yabaiQueryResult: yabaiQueryResult,
            missionChecks: missionChecks
        )

        let snapshot = DoctorSnapshot(
            generatedAt: Date(),
            capabilities: capabilities,
            missionControlChecks: missionChecks,
            healthBadge: deriveHealthBadge(capabilities: capabilities, missionChecks: missionChecks)
        )

        return DoctorRunResult(snapshot: snapshot, commandLogs: commandLogs)
    }

    func runSupportCommand(_ command: ShellCommand) async -> CommandResult {
        await runner.run(command)
    }

    private func buildCapabilities(
        accessibilityTrusted: Bool,
        yabaiVersionResult: CommandResult,
        yabaiDaemonResult: CommandResult,
        yabaiQueryResult: CommandResult?,
        missionChecks: [MissionControlCheck]
    ) -> [CapabilityState] {
        var items: [CapabilityState] = []

        items.append(
            CapabilityState(
                key: "accessibility",
                status: accessibilityTrusted ? .available : .degraded,
                message: accessibilityTrusted ? "TilePilot can see and move windows." : "TilePilot needs Accessibility access to see and move windows."
            )
        )

        let yabaiBinary = capabilityForToolBinary(key: "yabai-binary", title: "yabai", result: yabaiVersionResult)
        items.append(yabaiQueryResult != nil || yabaiBinary.status == .available
            ? yabaiBinary
            : CapabilityState(
                key: "yabai-binary",
                status: .available,
                message: "yabai is not installed. Only tiling needs it."
            ))
        if let yabaiQueryResult {
            items.append(capabilityForDaemon(key: "yabai-daemon", title: "The tiling service (yabai)", result: yabaiDaemonResult))
            items.append(
                CapabilityState(
                    key: "yabai-query",
                    status: statusForQuery(result: yabaiQueryResult),
                    message: messageForQuery(result: yabaiQueryResult)
                )
            )
        } else {
            let running = yabaiDaemonResult.exitStatus == 0
            for key in ["yabai-daemon", "yabai-query"] {
                items.append(CapabilityState(
                    key: key,
                    status: .available,
                    message: running ? "yabai is running." : "Off. yabai runs only while a desktop is tiled."
                ))
            }
        }

        items.append(
            CapabilityState(
                key: "mission-control-settings",
                status: missionChecks.contains(where: { $0.status == .warning }) ? .degraded : .available,
                message: missionChecks.contains(where: { $0.status == .warning }) ? "One or more Mission Control settings may make desktops harder to follow." : "Mission Control checks look compatible (best effort)."
            )
        )
        return items
    }

    private func capabilityForToolBinary(key: String, title: String, result: CommandResult) -> CapabilityState {
        if result.errorType == .launchFailure || result.stderr.contains("No such file") {
            return CapabilityState(
                key: key,
                status: .blocked,
                message: "\(title) is not installed yet."
            )
        }

        if result.isSuccess, let version = cleanedLine(from: result.stdout), !version.isEmpty {
            return CapabilityState(
                key: key,
                status: .available,
                message: "\(title) detected: \(version)"
            )
        }

        return CapabilityState(
            key: key,
            status: .unknown,
            message: "Unable to determine the \(title) version."
        )
    }

    private func capabilityForDaemon(key: String, title: String, result: CommandResult) -> CapabilityState {
        if result.exitStatus == 0 {
            return CapabilityState(
                key: key,
                status: .available,
                message: "\(title) is running."
            )
        }
        return CapabilityState(
            key: key,
            status: .degraded,
            message: "\(title) is not running yet."
        )
    }

    private func statusForQuery(result: CommandResult) -> CapabilityStatus {
        if result.isSuccess { return .available }
        if result.stderr.localizedCaseInsensitiveContains("could not connect") { return .degraded }
        if result.errorType == .launchFailure { return .blocked }
        return .unknown
    }

    private func messageForQuery(result: CommandResult) -> String {
        if result.isSuccess { return "yabai is tiling and answering." }
        if result.stderr.localizedCaseInsensitiveContains("could not connect") {
            return "TilePilot cannot connect to yabai yet. It may still be starting, or macOS may be waiting for you to allow it in Accessibility."
        }
        return "yabai isn't answering yet. It may still be starting, or macOS may be waiting for you to allow it in Accessibility."
    }

    private func missionControlCheckForMRUSpaces(_ result: CommandResult) -> MissionControlCheck {
        guard let actual = cleanedLine(from: result.stdout) else {
            return MissionControlCheck(
                key: "mru-spaces",
                expected: "0",
                actual: nil,
                status: .unknown,
                message: "Could not read `com.apple.dock mru-spaces` (Automatically rearrange Spaces)."
            )
        }

        if actual == "0" {
            return MissionControlCheck(
                key: "mru-spaces",
                expected: "0",
                actual: actual,
                status: .pass,
                message: "Automatically rearrange Spaces is disabled (recommended)."
            )
        }

        return MissionControlCheck(
            key: "mru-spaces",
            expected: "0",
            actual: actual,
            status: .warning,
            message: "Automatically rearrange Spaces appears enabled; desktop numbers may shift unexpectedly."
        )
    }

    private func missionControlCheckForSpansDisplays(_ result: CommandResult) -> MissionControlCheck {
        guard let actual = cleanedLine(from: result.stdout) else {
            return MissionControlCheck(
                key: "spans-displays",
                expected: "0",
                actual: nil,
                status: .unknown,
                message: "Could not read `com.apple.spaces spans-displays` (best-effort mapping for Displays have separate Spaces)."
            )
        }

        if actual == "0" {
            return MissionControlCheck(
                key: "spans-displays",
                expected: "0",
                actual: actual,
                status: .pass,
                message: "Displays have separate Spaces appears enabled (best effort)."
            )
        }

        return MissionControlCheck(
            key: "spans-displays",
            expected: "0",
            actual: actual,
            status: .warning,
            message: "Displays have separate Spaces may be disabled (best effort); multi-display behavior may be unreliable."
        )
    }

    private func deriveHealthBadge(capabilities: [CapabilityState], missionChecks: [MissionControlCheck]) -> HealthBadgeLevel {
        if capabilities.contains(where: { $0.status == .blocked }) {
            return .blocked
        }
        if capabilities.contains(where: { $0.status == .degraded || $0.status == .unsupported }) {
            return .degraded
        }
        if capabilities.contains(where: { $0.status == .unknown }) || missionChecks.contains(where: { $0.status == .warning || $0.status == .unknown }) {
            return .warning
        }
        return .healthy
    }

    private func cleanedLine(from string: String) -> String? {
        let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// `defaults read` exits 1 when a key (or its domain) was never written, which is normal
    /// until the user changes the setting; macOS then uses its default value.
    static func usingMacOSDefaultIfUnset(_ result: CommandResult, defaultValue: String) -> CommandResult {
        guard result.errorType == .nonZeroExit, result.exitStatus == 1 else { return result }
        return CommandResult(
            command: result.command,
            startedAt: result.startedAt,
            endedAt: result.endedAt,
            exitStatus: 0,
            stdout: defaultValue,
            stderr: "",
            errorType: .none
        )
    }

    private func makeCommandLogs(_ results: [CommandResult]) -> [CommandLogEntry] {
        results
            .map { result in
                CommandLogEntry(
                    id: UUID(),
                    command: result.command,
                    startedAt: result.startedAt,
                    endedAt: result.endedAt,
                    durationMs: result.durationMs,
                    exitStatus: result.exitStatus,
                    stdoutSnippet: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160).description,
                    stderrSnippet: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160).description,
                    errorType: result.errorType
                )
            }
            .sorted { $0.startedAt > $1.startedAt }
    }
}
