import Darwin
import Foundation

/// Why the socket could not start (E1): the system's text for the failed
/// call (`strerror`), or nil when there is none.
struct HookServerError: Error, Equatable {
    let detail: String?

    static func errno(_ code: Int32 = Darwin.errno) -> HookServerError {
        HookServerError(detail: String(cString: strerror(code)))
    }
}

/// The Unix socket agents' hooks write to (spec "Agent hooks"). It sits in
/// a folder only the user can open, the socket itself is the user's alone,
/// and each connection is checked to come from the same user. One thread
/// accepts; each message is read to its NUL byte and handed to the main
/// queue before the connection closes, so a hook's messages keep their order.
final class HookServer: Sendable {
    let path: String
    private let socket: Int32

    /// The most a message may hold; Claude's last message can be long.
    private static let maxMessage = 4 << 20
    /// How long a connection may sit idle before it is dropped.
    private static let readTimeout = timeval(tv_sec: 2, tv_usec: 0)

    /// `$TMPDIR/workbench-<pid>/hooks.sock`: per process, as two Workbench
    /// instances can run at once, and short, as a socket path is at most 104 bytes.
    static var defaultPath: String {
        (NSTemporaryDirectory() as NSString).appendingPathComponent("workbench-\(getpid())/hooks.sock")
    }

    private init(path: String, socket: Int32) {
        self.path = path
        self.socket = socket
    }

    /// Starts listening at `path`. `onMessage` and `onOpenTab` run on the
    /// main queue. `onOpenTab` returns nil when the tab opens, or the reason it did not.
    static func start(
        path: String = defaultPath,
        onMessage: @escaping @MainActor @Sendable (HookMessage) -> Void,
        onOpenTab: @escaping @MainActor @Sendable (OpenTabRequest) -> String? = { _ in
            "This Workbench cannot open tabs."
        }
    )
        -> Result<HookServer, HookServerError>
    {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { return .failure(.errno(ENAMETOOLONG)) }

        let folder = (path as NSString).deletingLastPathComponent
        if mkdir(folder, 0o700) != 0 && errno != EEXIST { return .failure(.errno()) }
        guard chmod(folder, 0o700) == 0 else { return .failure(.errno()) }
        unlink(path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.errno()) }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.utf8CString.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 32) == 0 else {
            let error = HookServerError.errno()
            close(fd)
            return .failure(error)
        }

        let server = HookServer(path: path, socket: fd)
        let thread = Thread { server.acceptLoop(onMessage, onOpenTab) }
        thread.name = "Workbench hook socket"
        thread.qualityOfService = .userInitiated
        thread.start()
        return .success(server)
    }

    /// Closes the socket and removes its file and folder.
    func stop() {
        shutdown(socket, SHUT_RDWR)
        close(socket)
        unlink(path)
        rmdir((path as NSString).deletingLastPathComponent)
    }

    private func acceptLoop(
        _ onMessage: @escaping @MainActor @Sendable (HookMessage) -> Void,
        _ onOpenTab: @escaping @MainActor @Sendable (OpenTabRequest) -> String?
    ) {
        while true {
            let client = accept(socket, nil, nil)
            if client < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return  // the socket closed
            }
            // A slow client must not hold up the next one.
            DispatchQueue.global(qos: .userInitiated).async {
                Self.serve(client, onMessage, onOpenTab)
            }
        }
    }

    private static func serve(
        _ client: Int32,
        _ onMessage: @escaping @MainActor @Sendable (HookMessage) -> Void,
        _ onOpenTab: @escaping @MainActor @Sendable (OpenTabRequest) -> String?
    ) {
        defer { close(client) }
        var uid = uid_t()
        var gid = gid_t()
        guard getpeereid(client, &uid, &gid) == 0, uid == geteuid() else { return }
        var timeout = readTimeout
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 << 10)
        while data.count < maxMessage {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { break }
            if let end = buffer[..<count].firstIndex(of: 0) {
                data.append(contentsOf: buffer[..<end])
                if let message = HookMessage(data) {
                    // Queued before the connection closes, so the hook's next
                    // message cannot overtake this one.
                    DispatchQueue.main.async { MainActor.assumeIsolated { onMessage(message) } }
                } else if let request = OpenTabRequest(data) {
                    // Only an open-tab request gets a reply: the command reports it.
                    let reason = DispatchQueue.main.sync { MainActor.assumeIsolated { onOpenTab(request) } }
                    let reply = Array(((reason ?? "ok") + "\n").utf8)
                    _ = reply.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
                }
                return
            }
            data.append(contentsOf: buffer[..<count])
        }
    }
}
