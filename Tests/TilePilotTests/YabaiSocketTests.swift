import Darwin
import XCTest
@testable import TilePilot

final class YabaiSocketTests: XCTestCase {
    func testMessageIsWhatYabaiExpects() {
        XCTAssertEqual(YabaiSocket.message(["space", "--balance"]), [17, 0, 0, 0] + Array("space\0--balance\0\0".utf8))
    }

    func testFailuresStartWithABell() {
        XCTAssertEqual(YabaiSocket.read(Array("[]\n".utf8)), .success("[]\n"))
        XCTAssertEqual(YabaiSocket.read([]), .success(""))
        XCTAssertEqual(YabaiSocket.read([7] + Array("no such window\n".utf8)), .failure("no such window\n"))
    }

    func testAsksAndReads() throws {
        let server = try Server(answer: Array("{\"id\":1}\n".utf8), after: 0)
        XCTAssertEqual(YabaiSocket.send(["query", "--spaces"], timeout: 2, path: server.path), .success("{\"id\":1}\n"))
        XCTAssertEqual(server.received(), YabaiSocket.message(["query", "--spaces"]))
    }

    func testGivesUpOnABusyYabai() throws {
        let server = try Server(answer: [], after: 1)
        let start = Date()
        XCTAssertEqual(YabaiSocket.send(["space", "--balance"], timeout: 0.1, path: server.path), .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.8)
    }

    func testNobodyListening() {
        XCTAssertEqual(YabaiSocket.send(["query"], timeout: 1, path: "/tmp/tilepilot-no-such-socket"), .unreachable)
        XCTAssertEqual(YabaiSocket.send(["query"], timeout: 1, path: String(repeating: "x", count: 200)), .unreachable)
    }

    /// Takes one message, like yabai.
    private final class Server: @unchecked Sendable {
        let path = "/tmp/tilepilot-test-\(UInt32.random(in: 0...UInt32.max)).socket"
        private let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        private let done = DispatchSemaphore(value: 0)
        private var message: [UInt8] = []

        init(answer: [UInt8], after delay: TimeInterval) throws {
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard bound == 0, Darwin.listen(descriptor, 1) == 0 else { throw POSIXError(.EADDRINUSE) }
            Thread.detachNewThread { [self] in
                let client = Darwin.accept(descriptor, nil, nil)
                var buffer = [UInt8](repeating: 0, count: 1024)
                while case let count = recv(client, &buffer, buffer.count, 0), count > 0 { message += buffer.prefix(count) }
                done.signal()
                Thread.sleep(forTimeInterval: delay)
                _ = Darwin.send(client, answer, answer.count, 0)
                close(client)
            }
        }

        func received() -> [UInt8] {
            done.wait()
            return message
        }

        deinit {
            close(descriptor)
            unlink(path)
        }
    }
}
