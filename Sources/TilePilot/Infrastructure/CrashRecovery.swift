import Darwin
import Foundation

/// Opens TilePilot again if it crashes, because its shortcuts work only while it runs. A small shell
/// waits on a pipe that closes with TilePilot. A normal quit says so first, and then nothing happens.
@MainActor
final class CrashRecovery {
    static let restartArgument = "--tilepilot-after-crash"
    private static let restartsDefaultsKey = "TilePilot.crashRestarts"

    private var pipe: Pipe?
    /// Read by the signal handler, so it is set once and never changes after.
    private nonisolated(unsafe) static var descriptor: Int32 = -1
    /// A process that must not outlive TilePilot. The signal handler reads this one too.
    nonisolated(unsafe) static var childToEnd: pid_t = 0

    /// Returns false after several crashes in a row, when another restart would only crash again.
    func start(arguments: [String] = ProcessInfo.processInfo.arguments, defaults: UserDefaults = .standard) -> Bool {
        guard pipe == nil, Bundle.main.bundleURL.pathExtension == "app" else { return true }
        if arguments.contains(Self.restartArgument) {
            let restarts = Self.recent(defaults.array(forKey: Self.restartsDefaultsKey) as? [Date] ?? [], now: Date()) + [Date()]
            defaults.set(restarts, forKey: Self.restartsDefaultsKey)
            guard restarts.count < 3 else { return false }
        }
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", "read -r _ && exit; sleep 1; exec /usr/bin/open -g -a \"$0\" --args \"$@\"",
            Bundle.main.bundlePath, TilePilotLaunchPolicy.loginLaunchArgument, Self.restartArgument,
        ]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return true }
        try? pipe.fileHandleForReading.close()
        self.pipe = pipe
        Self.descriptor = pipe.fileHandleForWriting.fileDescriptor
        // Commands TilePilot starts must not keep the pipe open after it is gone.
        _ = fcntl(Self.descriptor, F_SETFD, FD_CLOEXEC)
        // Installers and logout end TilePilot with this signal, which is a normal quit too.
        signal(SIGTERM) { _ in
            CrashRecovery.sayGoodbye()
            if CrashRecovery.childToEnd > 0 { kill(CrashRecovery.childToEnd, SIGTERM) }
            signal(SIGTERM, SIG_DFL)
            raise(SIGTERM)
        }
        return true
    }

    func stop() {
        Self.sayGoodbye()
        pipe = nil
    }

    nonisolated static func recent(_ restarts: [Date], now: Date) -> [Date] {
        restarts.filter { now.timeIntervalSince($0) < 300 }
    }

    private nonisolated static func sayGoodbye() {
        guard descriptor >= 0 else { return }
        _ = "quit\n".utf8CString.withUnsafeBufferPointer { write(descriptor, $0.baseAddress, 5) }
    }
}
