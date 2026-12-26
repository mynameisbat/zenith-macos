import Foundation
import Testing

@testable import ZenithCore

@Suite("Proxy request parsing")
struct HTTPProxyRequestTests {
    private func parse(_ head: String, leftover: String = "") -> HTTPProxyRequest? {
        HTTPProxyRequest(head: Data(head.utf8), leftover: Data(leftover.utf8))
    }

    @Test("PRQ-01: A head split across segments, even inside the blank line, is completed once")
    func splitHead() {
        var buffer = RequestHeadBuffer()
        #expect(buffer.append(Data("CONNECT a.example:443 HT".utf8)) == .needMore)
        #expect(buffer.append(Data("TP/1.1\r\n\r".utf8)) == .needMore)
        #expect(buffer.append(Data("\nextra".utf8))
            == .complete(head: Data("CONNECT a.example:443 HTTP/1.1".utf8), leftover: Data("extra".utf8)))
    }

    @Test("PRQ-02: A head over 16 KiB without its end is too large; one that ends is accepted however big")
    func oversizedHead() {
        var exact = RequestHeadBuffer()
        #expect(exact.append(Data(repeating: 0x61, count: RequestHeadBuffer.maxBytes)) == .needMore)
        #expect(exact.append(Data("a".utf8)) == .tooLarge)

        var ended = RequestHeadBuffer()
        let head = Data(repeating: 0x61, count: RequestHeadBuffer.maxBytes + 10)
        #expect(ended.append(head + Data("\r\n\r\n".utf8)) == .complete(head: head, leftover: Data()))
    }

    @Test("PRQ-03: CONNECT takes IPv6 addresses in brackets and defaults to port 443")
    func connectTargets() {
        #expect(parse("CONNECT [2606:4700::1111]:8443 HTTP/1.1", leftover: "tls")
            == HTTPProxyRequest(host: "2606:4700::1111", port: 8443, kind: .tunnel(leftover: Data("tls".utf8))))
        #expect(parse("CONNECT [::1] HTTP/1.1")?.port == 443)
        #expect(parse("CONNECT example.com HTTP/1.1")?.port == 443)
        #expect(parse("CONNECT example.com:abc HTTP/1.1")?.port == 443)
        #expect(parse("CONNECT example.com:443 HTTP/1.1")?.protocolLabel == "HTTPS")
        #expect(parse("CONNECT example.com:443 HTTP/1.1")?.measuresLatency == true)
    }

    @Test("PRQ-04: A request without a destination is refused")
    func missingHost() {
        #expect(parse("CONNECT  HTTP/1.1") == nil)
        #expect(parse("CONNECT :443 HTTP/1.1") == nil)
        #expect(parse("CONNECT []:443 HTTP/1.1") == nil)
        #expect(parse("GET /path HTTP/1.1\r\nAccept: */*") == nil)
        #expect(parse("GET http:///path HTTP/1.1") == nil)
        #expect(parse("") == nil)
    }

    @Test("PRQ-05: Userinfo in the URI is neither the host nor forwarded")
    func userinfo() throws {
        let request = try #require(parse("GET http://user:p@ss@example.com:8000/a HTTP/1.1"))
        #expect(request.host == "example.com" && request.port == 8000)
        #expect(request.protocolLabel == "HTTP" && !request.measuresLatency)
        guard case .forward(let payload) = request.kind else {
            Issue.record("not forwarded")
            return
        }
        let text = String(decoding: payload, as: UTF8.self)
        #expect(text == "GET /a HTTP/1.1\r\nHost: example.com:8000\r\nConnection: close\r\n\r\n")
    }

    @Test("PRQ-06: An upgrade keeps its Connection header and gets no Connection: close")
    func upgrade() throws {
        let request = try #require(parse(
            "GET http://example.com/ws HTTP/1.1\r\nHost: example.com\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nProxy-Connection: x"))
        guard case .forward(let payload) = request.kind else {
            Issue.record("not forwarded")
            return
        }
        #expect(String(decoding: payload, as: UTF8.self)
            == "GET /ws HTTP/1.1\r\nHost: example.com\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
    }
}
