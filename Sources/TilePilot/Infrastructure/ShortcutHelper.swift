import Darwin
import Foundation

/// Runs the bundled skhd.zig for the shortcuts TilePilot can't listen for itself. As TilePilot's
/// child it uses TilePilot's Accessibility access, so macOS has nothing more to ask.
@MainActor
final class ShortcutHelper {
    enum State: Equatable {
        case off
        case running
        case stopped(String)
    }

    var onStateChange: (() -> Void)?
    /// skhd.zig turned down a line, named by its place in the config it was given.
    var onUnreadableLine: ((_ index: Int, _ reason: String) -> Void)?
    private(set) var state = State.off {
        didSet { if state != oldValue { onStateChange?() } }
    }

    private let executable: URL?
    private let configURL: URL
    private var config: String?
    private var process: Process? {
        didSet { CrashRecovery.childToEnd = process?.processIdentifier ?? 0 }
    }
    private var restartTask: Task<Void, Never>?
    private var quickExits = 0

    init(executable: URL?, configURL: URL) {
        self.executable = executable
        self.configURL = configURL
    }

    /// Starts, updates, or with nil stops skhd.zig.
    func listen(to config: String?, environment: [String: String]) {
        guard config != self.config || (config != nil && process == nil) else { return }
        self.config = config
        quickExits = 0
        stopProcess()
        guard config != nil else {
            state = .off
            return
        }
        start(environment)
    }

    /// Starts it again with the same shortcuts, if it has any.
    func restart(environment: [String: String]) {
        guard let config else { return }
        self.config = nil
        listen(to: config, environment: environment)
    }

    func stop() {
        config = nil
        stopProcess()
        state = .off
    }

    private func stopProcess() {
        restartTask?.cancel()
        restartTask = nil
        let running = process
        process = nil
        running?.terminationHandler = nil
        running?.terminate()
        stopLeftovers()
    }

    /// One that outlived an earlier TilePilot, after a crash, would take the same keys.
    func stopLeftovers() {
        for pid in Self.pids(running: executable?.path) where pid != process?.processIdentifier { kill(pid, SIGTERM) }
    }

    private func start(_ environment: [String: String]) {
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            state = .stopped("This copy of TilePilot doesn’t include skhd.zig.")
            return
        }
        guard let config else { return }
        do {
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try config.write(to: configURL, atomically: true, encoding: .utf8)
        } catch {
            state = .stopped("TilePilot couldn’t write skhd.zig’s settings.")
            return
        }

        let process = Process()
        process.executableURL = executable
        // TilePilot restarts it after a change, so it only needs to watch files that skhdrc loads.
        process.arguments = ["--config", configURL.path] + (config.contains("\n.load ") ? [] : ["--no-hotload"])
        // This is how skhd.zig tells that launchd didn't start it. Under launchd it asks for access itself.
        process.environment = environment.merging(["XPC_SERVICE_NAME": "0"]) { $1 }
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = ErrorText()
        process.standardError = errors.pipe
        let startedAt = Date()
        process.terminationHandler = { [weak self] ended in
            let text = errors.finish()
            DispatchQueue.main.async {
                self?.ended(ended, after: Date().timeIntervalSince(startedAt), errors: text, environment: environment)
            }
        }
        do {
            try process.run()
            self.process = process
            state = .running
        } catch {
            state = .stopped("skhd.zig didn’t start: \(error.localizedDescription)")
        }
    }

    private func ended(_ ended: Process, after seconds: TimeInterval, errors: String, environment: [String: String]) {
        guard ended === process else { return }
        process = nil
        if let problem = Self.unreadableLine(in: errors) {
            onUnreadableLine?(problem.index, problem.reason)
            return
        }
        quickExits = seconds < 30 ? quickExits + 1 : 1
        guard quickExits < 4 else {
            let reason = errors.split(separator: "\n").last.map(String.init) ?? "It quit without saying why."
            state = .stopped("skhd.zig keeps quitting. \(reason.prefix(160))")
            return
        }
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.start(environment)
        }
    }

    /// Reads "…/skhdrc:12:5: error: …", counting lines from 0.
    nonisolated static func unreadableLine(in errors: String) -> (index: Int, reason: String)? {
        for line in errors.split(separator: "\n") {
            guard let match = line.firstMatch(of: /:(\d+):\d+: error: (.+)$/), let number = Int(match.1), number > 0 else { continue }
            return (number - 1, String(match.2))
        }
        return nil
    }

    // MARK: - Processes

    /// Where the user's own shortcut tool runs from.
    static func otherListener(ours: [String]) -> String? {
        // One without a path is on its way out, such as TilePilot's own from before a restart.
        pids().lazy.compactMap(path(of:)).first { !ours.contains($0) }
    }

    private static func pids(running path: String?) -> [pid_t] {
        guard let path else { return [] }
        return pids().filter { Self.path(of: $0) == path }
    }

    private static func pids() -> [pid_t] {
        let name = ManagedHelperKind.shortcutListener.executableName
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&query, 4, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 16)
        size = processes.count * stride
        guard sysctl(&query, 4, &processes, &size, nil, 0) == 0 else { return [] }
        return processes.prefix(size / stride).compactMap { process in
            withUnsafeBytes(of: process.kp_proc.p_comm) { $0.prefix { $0 != 0 }.elementsEqual(name.utf8) } ? process.kp_proc.p_pid : nil
        }
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}

/// Keeps the end of what a process says about its errors.
private final class ErrorText: @unchecked Sendable {
    let pipe = Pipe()
    private let lock = NSLock()
    private var data = Data()

    init() {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.append(chunk)
        }
    }

    private func append(_ chunk: Data) {
        lock.withLock { data = (data + chunk).suffix(8192) }
    }

    func finish() -> String {
        pipe.fileHandleForReading.readabilityHandler = nil
        // A command it started may still hold the pipe, so take what's there without waiting for the end.
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = read(descriptor, &buffer, buffer.count), count > 0 { append(Data(buffer.prefix(count))) }
        return lock.withLock { String(decoding: data, as: UTF8.self) }
    }
}
