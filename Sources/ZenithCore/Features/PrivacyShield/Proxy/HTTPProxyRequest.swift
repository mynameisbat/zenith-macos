import Foundation

/// Collects a request head, however many TCP segments it arrives in, up to the blank line that ends it.
struct RequestHeadBuffer: Sendable {
    static let maxBytes = 16 * 1024
    private static let terminator = Data("\r\n\r\n".utf8)

    enum Step: Equatable {
        case needMore
        /// `head` is everything before the blank line, `leftover` whatever came behind it.
        case complete(head: Data, leftover: Data)
        case tooLarge
    }

    private var buffer = Data()

    mutating func append(_ data: Data) -> Step {
        buffer.append(data)
        if let terminator = buffer.range(of: Self.terminator) {
            return .complete(head: Data(buffer[..<terminator.lowerBound]), leftover: Data(buffer[terminator.upperBound...]))
        }
        return buffer.count > Self.maxBytes ? .tooLarge : .needMore
    }
}

/// One request to the proxy: where it goes, and what is done once the destination is connected.
struct HTTPProxyRequest: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// HTTPS `CONNECT`: answer 200, then relay. `leftover` is what the client sent right behind its request.
        case tunnel(leftover: Data)
        /// Plain HTTP: send the rewritten request upstream, then relay.
        case forward(payload: Data)
    }

    let host: String
    let port: UInt16
    let kind: Kind

    init(host: String, port: UInt16, kind: Kind) {
        self.host = host
        self.port = port
        self.kind = kind
    }

    /// Nil when there is no destination to be had from the request.
    init?(head: Data, leftover: Data) {
        // ISO Latin-1 maps every byte to one character, so header bytes survive the round trip unchanged.
        let headString = String(data: head, encoding: .isoLatin1) ?? ""
        if headString.hasPrefix("CONNECT ") {
            guard let target = Self.parseConnectTarget(headString) else { return nil }
            self.init(host: target.host, port: target.port, kind: .tunnel(leftover: leftover))
        } else {
            guard let request = Self.rewritePlainHttpRequest(headString: headString, leftover: leftover) else { return nil }
            self.init(host: request.host, port: request.port, kind: .forward(payload: request.payload))
        }
    }

    /// The protocol name the traffic log shows.
    var protocolLabel: String {
        switch kind {
        case .tunnel: return "HTTPS"
        case .forward: return "HTTP"
        }
    }

    /// Only HTTPS requests update the DoH latency shown in the shield's statistics.
    var measuresLatency: Bool {
        if case .tunnel = kind { return true }
        return false
    }

    /// Host and port from "CONNECT domain.com:443 HTTP/1.1" or "CONNECT [::1]:8080 HTTP/1.1".
    static func parseConnectTarget(_ head: String) -> (host: String, port: UInt16)? {
        let parts = head.components(separatedBy: " ")
        guard parts.count >= 2 else { return nil }
        return parseHostPort(parts[1], defaultPort: 443)
    }

    /// Splits "host", "host:port" or "[v6]:port" into host and port; an unparsable port falls back to `defaultPort`.
    static func parseHostPort(_ value: String, defaultPort: UInt16) -> (host: String, port: UInt16)? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), let closingBracket = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closingBracket])
            var port = defaultPort
            let afterBracket = trimmed[closingBracket...]
            if let colonIndex = afterBracket.firstIndex(of: ":") {
                port = UInt16(afterBracket[afterBracket.index(after: colonIndex)...]) ?? defaultPort
            }
            return host.isEmpty ? nil : (host, port)
        }
        let components = trimmed.components(separatedBy: ":")
        let host = components[0]
        let port = components.count > 1 ? (UInt16(components[1]) ?? defaultPort) : defaultPort
        return host.isEmpty ? nil : (host, port)
    }

    /// Rewrites a proxy-form request into the origin-form request an origin server expects.
    ///
    /// The upstream connection is dedicated to this one request (`Connection: close`), so a client that reuses its
    /// proxy connection for a different host gets a fresh upstream instead of having its bytes sent to the first host.
    /// Header bytes are preserved exactly and any body bytes already read are appended unchanged.
    static func rewritePlainHttpRequest(headString: String, leftover: Data) -> (host: String, port: UInt16, payload: Data)? {
        let lines = headString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }

        let method = parts[0]
        let uri = parts[1]
        let version = parts.count > 2 ? parts[2] : "HTTP/1.1"
        let headerLines = lines.dropFirst().filter { !$0.isEmpty }

        func headerName(_ line: String) -> String {
            (line.split(separator: ":", maxSplits: 1).first.map(String.init) ?? "")
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
        }

        var authority: String?
        var originPath = uri
        if uri.lowercased().hasPrefix("http://") {
            let rest = String(uri.dropFirst(7))
            let pathStart = rest.firstIndex(where: { $0 == "/" || $0 == "?" })
            var rawAuthority = pathStart.map { String(rest[..<$0]) } ?? rest
            if let at = rawAuthority.lastIndex(of: "@") {
                rawAuthority = String(rawAuthority[rawAuthority.index(after: at)...])
            }
            authority = rawAuthority
            let path = pathStart.map { String(rest[$0...]) } ?? "/"
            originPath = path.hasPrefix("?") ? "/" + path : path
        } else if let hostLine = headerLines.first(where: { headerName($0) == "host" }) {
            authority = String(hostLine.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        guard let authority = authority, let target = parseHostPort(authority, defaultPort: 80) else { return nil }

        // An upgraded connection (e.g. WebSocket) is dedicated to its origin anyway, so keep its handshake headers.
        let isUpgrade = headerLines.contains { headerName($0) == "upgrade" }
        let hopByHop: Set<String> = isUpgrade
            ? ["proxy-connection", "proxy-authorization"]
            : ["proxy-connection", "proxy-authorization", "connection", "keep-alive"]

        var forwarded = headerLines.filter { !hopByHop.contains(headerName($0)) }
        if !forwarded.contains(where: { headerName($0) == "host" }) {
            forwarded.insert("Host: \(authority)", at: 0)
        }
        if !isUpgrade {
            forwarded.append("Connection: close")
        }

        let head = ([ "\(method) \(originPath) \(version)" ] + forwarded).joined(separator: "\r\n") + "\r\n\r\n"
        var payload = head.data(using: .isoLatin1) ?? Data(head.utf8)
        payload.append(leftover)
        return (target.host, target.port, payload)
    }
}
