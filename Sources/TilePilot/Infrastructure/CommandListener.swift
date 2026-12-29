import Darwin
import Foundation

/// Takes commands from the "yabai" script over a socket. That is about 70 ms faster than opening a
/// link, and the script hears how the command went.
final class CommandListener: @unchecked Sendable {
    struct Reply: Sendable, Equatable {
        let succeeded: Bool
        let text: String
    }

    private let queue = DispatchQueue(label: "TilePilot.CommandListener", qos: .userInitiated)
    private var source: DispatchSourceRead?

    /// "answer" gets the words of one command, such as window, --focus, west.
    @discardableResult
    func start(path: String, answer: @escaping @Sendable ([String]) async -> Reply) -> Bool {
        stop()
        guard let descriptor = UnixSocket.listening(at: path) else { return false }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let words = Self.readCommand(from: client) else {
                    close(client)
                    return
                }
                Task(priority: .userInitiated) {
                    Self.write(await answer(words), to: client)
                    close(client)
                }
            }
        }
        source.setCancelHandler {
            close(descriptor)
            unlink(path)
        }
        source.resume()
        self.source = source
        return true
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    /// One line, with slashes between the words.
    private static func readCommand(from client: Int32) -> [String]? {
        var patience = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        // A script that gave up must not take TilePilot down with it.
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var line: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 512)
        while line.count < 4096 {
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else { return nil }
            line += chunk.prefix(count)
            if let end = line.firstIndex(of: UInt8(ascii: "\n")) {
                let words = String(decoding: line[..<end], as: UTF8.self).split(separator: "/").map(String.init)
                return words.isEmpty ? nil : words
            }
        }
        return nil
    }

    /// 0 or 1 for how it went, then the text.
    private static func write(_ reply: Reply, to client: Int32) {
        var bytes = Array("\(reply.succeeded ? 0 : 1)\n\(reply.text)".utf8)[...]
        while !bytes.isEmpty {
            let count = bytes.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
            guard count > 0 else { return }
            bytes = bytes.dropFirst(count)
        }
    }
}
