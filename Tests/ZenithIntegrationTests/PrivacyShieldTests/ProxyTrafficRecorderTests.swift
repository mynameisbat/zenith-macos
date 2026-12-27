import Darwin
import Foundation
import Synchronization
import Testing
import ZenithTestSupport

@testable import ZenithCore

private final class RecordingRecorder: ProxyTrafficRecorder {
    private let log = Mutex<[String]>([])
    var entries: [String] { log.withLock { $0 } }

    private func add(_ entry: String) { log.withLock { $0.append(entry) } }

    func recordProtectedRequest(
        domain: String,
        bytes: Int64,
        chunkSize: Int,
        port: UInt16,
        protocolType: String,
        resolvedIP: String?,
        status: PrivacyRequestStatus
    ) {
        add("\(protocolType) \(status.rawValue) \(domain) chunk=\(chunkSize)")
    }
    func recordBlockedRequest(domain: String, port: UInt16, protocolType: String) { add("\(protocolType) BLOCKED \(domain)") }
    func recordFailedRequest(domain: String, port: UInt16, protocolType: String) { add("\(protocolType) FAILED \(domain)") }
    func updateLatency(_ ms: Int) async { add("latency") }
}

private struct NoAddressResolver: DoHResolverProtocol {
    func resolve(domain: String, provider: DoHProvider) async throws -> String {
        if domain == "127.0.0.1" { return domain }
        throw DoHResolverError.noAddress(domain: domain)
    }
}

@Suite("Proxy traffic recording")
struct ProxyTrafficRecorderTests {
    private func ask(_ request: Data, port: UInt16) async {
        await offPool {
            let client = Sock.connect(to: port)
            defer { close(client) }
            Sock.send(client, request)
            shutdown(client, SHUT_WR)
            _ = Sock.receiveAll(client)
        }
    }

    @Test("PTR-01: Each outcome is reported with its protocol; only HTTPS reports latency")
    func outcomes() async throws {
        let origin = TestOrigin { fd, _ in
            _ = Sock.receive(fd, until: Data("\r\n\r\n".utf8))
            Sock.send(fd, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        }
        defer { origin.stop() }
        let recorder = RecordingRecorder()
        let server = LocalProxyServer(recorder: recorder)
        server.resolver = NoAddressResolver()
        server.blocklist = TrackerBlocklist(blocked: ["ads.listed.example"])
        try await server.startAndAwaitReady(port: 0)
        defer { server.stop() }
        let port = server.port
        let local = "127.0.0.1:\(origin.port)"

        await ask(Data("CONNECT ads.listed.example:443 HTTP/1.1\r\n\r\n".utf8), port: port)
        await ask(Data("CONNECT gone.example:443 HTTP/1.1\r\n\r\n".utf8), port: port)
        await ask(Data("GET http://gone.example/ HTTP/1.1\r\n\r\n".utf8), port: port)
        await ask(Data("GET http://\(local)/ HTTP/1.1\r\n\r\n".utf8), port: port)
        // A ClientHello behind the CONNECT is split in two and counted as shielded.
        var hello = Data("CONNECT \(local) HTTP/1.1\r\n\r\n".utf8)
        hello.append(contentsOf: [0x16, 0x03, 0x01, 0x00, 0x05, 0x01, 0x0D, 0x0A, 0x0D, 0x0A])
        await ask(hello, port: port)

        #expect(recorder.entries == [
            "HTTPS BLOCKED ads.listed.example",
            "HTTPS FAILED gone.example",
            "HTTP FAILED gone.example",
            "HTTP DIRECT 127.0.0.1 chunk=0",
            "latency",
            "HTTPS SHIELDED 127.0.0.1 chunk=2",
        ])
    }
}
