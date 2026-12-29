import Darwin
import Foundation

/// The yabai that answers right now, whoever started it. Checking takes well under a millisecond
/// and starts no process.
enum RunningYabai {
    static var isRunning: Bool { pid != nil }

    /// Whether launchd has a yabai going, even one that doesn't answer yet. As it starts, yabai looks
    /// for the windows of every app, which has taken it nine seconds.
    static var processExists: Bool {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&query, 4, nil, &size, nil, 0) == 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 16)
        size = processes.count * stride
        guard sysctl(&query, 4, &processes, &size, nil, 0) == 0 else { return false }
        return processes.prefix(size / stride).contains { process in
            // Commands sent to yabai are processes of the same name, but not launchd's.
            process.kp_eproc.e_ppid == 1 && withUnsafeBytes(of: process.kp_proc.p_comm) { $0.prefix { $0 != 0 }.elementsEqual("yabai".utf8) }
        }
    }

    /// Whether it still runs yabairc, its only child process as it starts.
    static func isReadingConfig(pid: pid_t) -> Bool {
        var children = [pid_t](repeating: 0, count: 8)
        return proc_listchildpids(pid, &children, Int32(MemoryLayout<pid_t>.size * children.count)) > 0
    }

    static var pid: pid_t? {
        UnixSocket.connected(to: "/tmp/yabai_\(NSUserName()).socket") { descriptor in
            var pid: pid_t = 0
            var length = socklen_t(MemoryLayout<pid_t>.size)
            return getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 && pid > 0 ? pid : nil
        } ?? nil
    }
}
