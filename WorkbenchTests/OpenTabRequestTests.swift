import Darwin
import Foundation
import Testing

@testable import Workbench

/// An agent asks Workbench to open a tab with an `open-tab` message on the
/// hook socket, and Workbench answers with one line: `ok` or the reason.
@Suite(.serialized)
final class OpenTabRequestTests {
    private let folder: URL

    init() throws {
        // Short: a socket path is at most 104 bytes.
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
            "wbo-\(UUID().uuidString.prefix(8))"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Sends `message` and a NUL byte to the socket, and returns what the server writes before it closes.
    /// Runs off the main thread, as the server answers from the main queue.
    private static func send(_ message: String, to path: String) async throws -> String {
        try await Task.detached { try sendNow(message, to: path) }.value
    }

    private static func sendNow(_ message: String, to path: String) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.utf8CString.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(connected == 0)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let bytes = Array(message.utf8) + [0]
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            reply.append(contentsOf: buffer[..<count])
        }
        return String(decoding: reply, as: UTF8.self)
    }

    @Test func `An open-tab message gives the tab and the text`() throws {
        let tab = UUID()
        let request = try #require(
            OpenTabRequest(Data("\(tab.uuidString) open-tab\nFix the header\nwith 'quotes'".utf8))
        )
        #expect(request.tabID == tab)
        #expect(request.text == "Fix the header\nwith 'quotes'")
    }

    @Test func `Other messages are not open-tab requests`() {
        let tab = UUID().uuidString
        #expect(OpenTabRequest(Data("\(tab) close-tab\ntext".utf8)) == nil)
        #expect(OpenTabRequest(Data("\(tab) 4242 claude\n{}".utf8)) == nil)
        #expect(OpenTabRequest(Data("not-a-tab open-tab\ntext".utf8)) == nil)
        #expect(HookMessage(Data("\(tab) open-tab\ntext".utf8)) == nil)
    }

    @Test(
        .disabled(
            if: ProcessInfo.processInfo.environment["WORKBENCH_CI"] != nil,
            "No reply on the macos-26 CI runner: issue #46"
        )
    )
    func `The server replies with the callback's result`() async throws {
        let path = folder.appendingPathComponent("hooks.sock").path
        let server = try HookServer.start(
            path: path,
            onMessage: { _ in },
            onOpenTab: { request in
                request.text == "good" ? nil : "The handoff text is empty."
            }
        ).get()
        defer { server.stop() }
        let tab = UUID().uuidString
        #expect(try await Self.send("\(tab) open-tab\ngood", to: path) == "ok\n")
        #expect(try await Self.send("\(tab) open-tab\n ", to: path) == "The handoff text is empty.\n")
    }

    @Test func `A hook message gets no reply`() async throws {
        let path = folder.appendingPathComponent("hooks.sock").path
        let (messages, continuation) = AsyncStream<HookMessage>.makeStream()
        let server = try HookServer.start(
            path: path,
            onMessage: { continuation.yield($0) },
            onOpenTab: { _ in
                Issue.record("a hook message reached onOpenTab")
                return nil
            }
        ).get()
        defer { server.stop() }
        let tab = UUID()
        #expect(try await Self.send("\(tab.uuidString) 4242 claude\n{\"hook_event_name\":\"Stop\"}", to: path).isEmpty)

        let timeout = Task {
            try? await Task.sleep(for: .seconds(3))
            continuation.finish()
        }
        defer { timeout.cancel() }
        var received: HookMessage?
        for await message in messages {
            received = message
            break
        }
        #expect(received?.tabID == tab)
    }
}
