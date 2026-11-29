import Foundation

enum Paths {
    static let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".shion")
    static let socket = (dir as NSString).appendingPathComponent("shion.sock")
}

/// Unix-domain socket that receives one JSON message per connection from shion-hook.sh.
final class HookServer {
    private let path: String
    private let handler: (Data) -> Void
    private var fd: Int32 = -1

    init(path: String, handler: @escaping (Data) -> Void) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        unlink(path)

        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.copyBytes(from: bytes)
            buf[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        chmod(path, 0o600)

        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "shion.hooks"
        t.start()
    }

    private func acceptLoop() {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global(qos: .utility).async { [handler] in
                Self.read(client, into: handler)
            }
        }
    }

    /// Reads until the payload parses as JSON (nc may not half-close), EOF, or a 3 s timeout.
    private static func read(_ client: Int32, into handler: (Data) -> Void) {
        defer { close(client) }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while data.count < 4_000_000 {
            let n = recv(client, &buf, buf.count, 0)
            if n <= 0 { break }
            data.append(buf, count: n)
            if (try? JSONSerialization.jsonObject(with: data)) != nil {
                handler(data)
                return
            }
        }
        if !data.isEmpty, (try? JSONSerialization.jsonObject(with: data)) != nil { handler(data) }
    }
}
