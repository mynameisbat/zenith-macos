import Darwin
import Foundation
import Synchronization

/// Minimal blocking BSD-socket helpers so the proxy can be driven by a real client and a real local origin
/// without any traffic leaving the machine.
package enum Sock {
    package static func address(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return address
    }

    /// A listening socket on a free loopback port.
    package static func listen() -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = address(port: 0)
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        _ = Darwin.listen(fd, 16)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return (fd, UInt16(bigEndian: addr.sin_port))
    }

    package static func freePort() -> UInt16 {
        let (fd, port) = listen()
        close(fd)
        return port
    }

    package static func connect(to port: UInt16, timeout: TimeInterval = 20) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = address(port: port)
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return fd
    }

    /// Writing to a socket the other side has closed must fail with EPIPE, not kill the test process with SIGPIPE
    /// (`SO_NOSIGPIPE` is no use here: macOS refuses to set it on a connection that was already reset).
    package static let ignoreSigPipe: Void = { signal(SIGPIPE, SIG_IGN) }()

    package static func send(_ fd: Int32, _ data: Data) {
        _ = ignoreSigPipe
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.send(fd, buffer.baseAddress! + offset, buffer.count - offset, 0)
                if written <= 0 { return }
                offset += written
            }
        }
    }

    package static func send(_ fd: Int32, _ text: String) {
        send(fd, Data(text.utf8))
    }

    /// Reads until the peer closes (`sawEOF`, which includes a connection reset) or the receive timeout expires.
    package static func receiveAll(_ fd: Int32) -> (data: Data, sawEOF: Bool) {
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = recv(fd, &chunk, chunk.count, 0)
            if count > 0 {
                collected.append(contentsOf: chunk[0..<count])
            } else {
                return (collected, count == 0 || errno == ECONNRESET)
            }
        }
    }

    /// Reads until `marker` has been seen or the connection ends / times out.
    package static func receive(_ fd: Int32, until marker: Data) -> Data {
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while collected.range(of: marker) == nil {
            let count = recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { break }
            collected.append(contentsOf: chunk[0..<count])
        }
        return collected
    }
}

/// Runs blocking socket work on a dispatch thread. Test bodies are `async`, so blocking inside them would hold one
/// of the few cooperative-pool threads that the proxy's own `Task`s (DoH lookup, upstream connect) also need,
/// and with enough tests running at once the proxy would starve and time out.
package func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(returning: work()) }
    }
}

/// A local TCP server whose per-connection behaviour is supplied by the test.
package final class TestOrigin: Sendable {
    package let port: UInt16
    private let listenFD: Int32
    private struct State {
        var stopped = false
        var received = Data()
    }

    private let state = Mutex(State())

    package var received: Data { state.withLock { $0.received } }

    package init(handler: @escaping @Sendable (Int32, TestOrigin) -> Void) {
        let (fd, port) = Sock.listen()
        self.listenFD = fd
        self.port = port
        DispatchQueue.global().async { [self] in
            while !state.withLock({ $0.stopped }) {
                var descriptor = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
                guard poll(&descriptor, 1, 100) > 0 else { continue }
                let client = accept(listenFD, nil, nil)
                if client < 0 { continue }
                var tv = timeval(tv_sec: 20, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                DispatchQueue.global().async {
                    handler(client, self)
                    close(client)
                }
            }
            close(listenFD)
        }
    }

    package func record(_ data: Data) {
        state.withLock { $0.received.append(data) }
    }

    package func stop() {
        state.withLock { $0.stopped = true }
    }
}
