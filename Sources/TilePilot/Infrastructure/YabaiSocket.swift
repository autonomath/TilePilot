import Darwin
import Foundation

/// Sends commands to yabai the way its command line tool does. Starting that tool takes about 80 ms
/// each time, and tiling a desktop takes dozens of commands.
///
/// This is what yabai 7.1.25 expects, the version TilePilot includes. Compare client_send_message in
/// its yabai.c before including another one.
enum YabaiSocket {
    enum Answer: Equatable, Sendable {
        case success(String)
        case failure(String)
        case timedOut
        /// yabai isn't listening. Its command line tool says so better.
        case unreachable
    }

    static var path: String { "/tmp/yabai_\(NSUserName()).socket" }

    /// `words` are what follows "yabai -m".
    static func send(_ words: [String], timeout: TimeInterval, path: String = YabaiSocket.path) -> Answer {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .unreachable }
        defer { close(descriptor) }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8) + [0]
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return .unreachable }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return .unreachable }

        let message = message(words)
        guard Darwin.send(descriptor, message, message.count, 0) == message.count else { return .unreachable }
        shutdown(descriptor, SHUT_WR)

        // yabai answers once it has done the work, then hangs up.
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var answer: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return .timedOut }
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, Int32(left * 1000) + 1) > 0 else { continue }
            let count = recv(descriptor, &buffer, buffer.count, 0)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return read(answer) }
            answer += buffer.prefix(count)
        }
    }

    /// The length, then each word with a zero after it, and one more zero.
    static func message(_ words: [String]) -> [UInt8] {
        var body: [UInt8] = []
        for word in words { body += Array(word.utf8) + [0] }
        body.append(0)
        return withUnsafeBytes(of: Int32(body.count)) { Array($0) } + body
    }

    /// A failure starts with a bell.
    static func read(_ answer: [UInt8]) -> Answer {
        answer.first == 7
            ? .failure(String(decoding: answer.dropFirst(), as: UTF8.self))
            : .success(String(decoding: answer, as: UTF8.self))
    }
}
