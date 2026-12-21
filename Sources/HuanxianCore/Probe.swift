import Foundation

public struct ProbeSample: Codable, Equatable {
    public var client: String
    public var reachable: Bool
    public var latencyMs: Int?
    public var error: String?
    public var at: Date

    public init(client: String, reachable: Bool, latencyMs: Int?, error: String?, at: Date) {
        self.client = client
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.error = error
        self.at = at
    }
}

public protocol LatencyProbing: AnyObject {
    /// Speed tests call this from several threads at once. Implementations must tolerate concurrent calls.
    func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample
}

public final class HTTPProxyProber: LatencyProbing {
    public var proxyHost: String
    public var targetHost: String
    public var targetPort: Int
    public var path: String

    public init(
        proxyHost: String = "127.0.0.1",
        targetHost: String = AppConfig.default.probeTargetHost,
        targetPort: Int = AppConfig.default.probeTargetPort,
        path: String = AppConfig.default.probePath
    ) {
        self.proxyHost = proxyHost
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.path = path
    }

    public func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample {
        let started = Date()
        if !Loopback.isAllowedHost(proxyHost) {
            return ProbeSample(
                client: client,
                reachable: false,
                latencyMs: nil,
                error: "probe_host_not_loopback",
                at: started
            )
        }
        let deadline = started.addingTimeInterval(timeout)
        let milliseconds: Int?
        switch proxyProtocol {
        case .http:
            milliseconds = try? httpRoundTrip(port: port, deadline: deadline)
        case .socks:
            milliseconds = try? socksRoundTrip(port: port, deadline: deadline)
        }
        if let milliseconds {
            return ProbeSample(client: client, reachable: true, latencyMs: milliseconds, error: nil, at: started)
        }
        return ProbeSample(client: client, reachable: false, latencyMs: nil, error: "unreachable", at: started)
    }

    private func httpRoundTrip(port: Int, deadline: Date) throws -> Int {
        let started = Date()
        let fd = try Sock.tcp()
        defer { Sock.close(fd) }
        try Sock.connectLoopback(fd, port: port, deadline: deadline)
        let request = "GET http://\(targetHost):\(targetPort)\(path) HTTP/1.1\r\nHost: \(targetHost)\r\nConnection: close\r\nUser-Agent: huanxian\r\n\r\n"
        try Sock.sendAll(fd, data: Data(request.utf8), deadline: deadline)
        let status = try readStatus(fd: fd, deadline: deadline)
        guard (200...399).contains(status) else { throw SockError.failed("http \(status)") }
        return max(0, Int(Date().timeIntervalSince(started) * 1000))
    }

    private func socksRoundTrip(port: Int, deadline: Date) throws -> Int {
        let started = Date()
        let fd = try Sock.tcp()
        defer { Sock.close(fd) }
        try Sock.connectLoopback(fd, port: port, deadline: deadline)
        try Sock.sendAll(fd, data: Data([0x05, 0x01, 0x00]), deadline: deadline)
        let greet = try readExact(fd: fd, count: 2, deadline: deadline)
        guard greet[0] == 0x05, greet[1] == 0x00 else { throw SockError.failed("socks greeting") }
        let hostBytes = Array(targetHost.utf8)
        guard hostBytes.count < 256 else { throw SockError.failed("host") }
        var request: [UInt8] = [0x05, 0x01, 0x00, 0x03, UInt8(hostBytes.count)]
        request.append(contentsOf: hostBytes)
        request.append(UInt8((targetPort >> 8) & 0xff))
        request.append(UInt8(targetPort & 0xff))
        try Sock.sendAll(fd, data: Data(request), deadline: deadline)
        let head = try readExact(fd: fd, count: 4, deadline: deadline)
        guard head[0] == 0x05, head[1] == 0x00 else { throw SockError.failed("socks connect") }
        try drainAddress(fd: fd, atyp: head[3], deadline: deadline)
        let http = "GET \(path) HTTP/1.1\r\nHost: \(targetHost)\r\nConnection: close\r\nUser-Agent: huanxian\r\n\r\n"
        try Sock.sendAll(fd, data: Data(http.utf8), deadline: deadline)
        let status = try readStatus(fd: fd, deadline: deadline)
        guard (200...399).contains(status) else { throw SockError.failed("http \(status)") }
        return max(0, Int(Date().timeIntervalSince(started) * 1000))
    }

    private func drainAddress(fd: Int32, atyp: UInt8, deadline: Date) throws {
        switch atyp {
        case 0x01:
            _ = try readExact(fd: fd, count: 6, deadline: deadline)
        case 0x04:
            _ = try readExact(fd: fd, count: 18, deadline: deadline)
        case 0x03:
            let len = try readExact(fd: fd, count: 1, deadline: deadline)
            _ = try readExact(fd: fd, count: Int(len[0]) + 2, deadline: deadline)
        default:
            throw SockError.failed("socks atyp")
        }
    }

    private func readExact(fd: Int32, count: Int, deadline: Date) throws -> [UInt8] {
        var data = Data()
        while data.count < count {
            let chunk = try Sock.recvSome(fd, max: count - data.count, deadline: deadline)
            if chunk.isEmpty { throw SockError.failed("eof") }
            data.append(chunk)
        }
        return [UInt8](data.prefix(count))
    }

    private func readStatus(fd: Int32, deadline: Date) throws -> Int {
        var data = Data()
        while !data.contains(10), data.count < 512 {
            let chunk = try Sock.recvSome(fd, max: 256, deadline: deadline)
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw SockError.failed("status") }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let code = Int(parts[1]) else { throw SockError.failed("status") }
        return code
    }
}
