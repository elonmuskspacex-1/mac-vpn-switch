import Foundation

public struct HTTPRequest: Equatable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, query: [String: String] = [:], headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse {
    public var status: Int
    public var body: Data
    public var contentType: String

    public init(status: Int, body: Data, contentType: String = "application/json; charset=utf-8") {
        self.status = status
        self.body = body
        self.contentType = contentType
    }

    public static func json(_ status: Int, _ value: some Encodable) -> HTTPResponse {
        let data = (try? JSONCoders.encoder().encode(value)) ?? Data("{\"ok\":false}".utf8)
        return HTTPResponse(status: status, body: data)
    }

    public static func message(_ status: Int, error: String, message: String) -> HTTPResponse {
        json(status, APIErrorBody(error: error, message: message))
    }
}

private struct APIErrorBody: Encodable {
    var ok: Bool = false
    var error: String
    var message: String
}

public enum HTTPCodec {
    public static func parse(_ data: Data) -> HTTPRequest? {
        guard let range = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data.subdata(in: 0..<range.lowerBound)
        let body = data.subdata(in: range.upperBound..<data.count)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        return parse(header: headerText, body: body)
    }

    public static func parse(header: String, body: Data) -> HTTPRequest? {
        let lines = header.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let rawPath = String(parts[1])
        let split = rawPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(split[0])
        var query: [String: String] = [:]
        if split.count == 2 {
            for pair in split[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if kv.count == 2 {
                    query[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                }
            }
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let index = line.firstIndex(of: ":") else { continue }
            let key = line[..<index].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let length = Int(headers["content-length"] ?? "") ?? body.count
        let limited = length >= 0 ? min(length, body.count) : body.count
        return HTTPRequest(method: method, path: path, query: query, headers: headers, body: Data(body.prefix(limited)))
    }

    public static func encode(_ response: HTTPResponse) -> Data {
        let reason: String
        switch response.status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 500: reason = "Error"
        default: reason = "OK"
        }
        let head = "HTTP/1.1 \(response.status) \(reason)\r\nContent-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        return data
    }
}

public struct BoundAddress: Equatable {
    public var host: String
    public var port: Int
}

public final class LocalAPIServer {
    public typealias Handler = (HTTPRequest) -> HTTPResponse

    private let handler: Handler
    private let queue = DispatchQueue(label: "huanxian.api.listen")
    private let stateLock = NSLock()
    private var listenFD: Int32 = -1
    private var running = false
    private var stopped: DispatchSemaphore?
    private let inflight = DispatchGroup()
    public private(set) var bound = BoundAddress(host: "", port: 0)

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    public func start(port: Int, host: String = "127.0.0.1") throws -> BoundAddress {
        guard host == "127.0.0.1" else {
            throw SockError.failed("只允许监听 127.0.0.1")
        }
        guard port == 0 || (1...65535).contains(port) else {
            throw SockError.failed("端口无效")
        }
        let fd = try Sock.tcp()
        do {
            try Sock.bindLoopback(fd, port: port)
        } catch {
            Sock.close(fd)
            throw error
        }
        if listen(fd, 16) != 0 {
            let message = "listen \(errno)"
            Sock.close(fd)
            throw SockError.failed(message)
        }
        let endpoint = try Sock.endpoint(fd)
        guard endpoint.host == "127.0.0.1" else {
            Sock.close(fd)
            throw SockError.failed("绑定地址不是 127.0.0.1")
        }
        stateLock.lock()
        listenFD = fd
        running = true
        bound = BoundAddress(host: endpoint.host, port: endpoint.port)
        let semaphore = DispatchSemaphore(value: 0)
        stopped = semaphore
        stateLock.unlock()
        queue.async { [weak self] in
            self?.loop()
            semaphore.signal()
        }
        return bound
    }

    public func stop() {
        stateLock.lock()
        let semaphore = stopped
        let fd = listenFD
        listenFD = -1
        running = false
        stateLock.unlock()
        guard semaphore != nil else { return }
        if fd >= 0 {
            _ = shutdown(fd, Int32(SHUT_RDWR))
            Sock.close(fd)
        }
        semaphore?.wait()
        inflight.wait()
        stateLock.lock()
        stopped = nil
        stateLock.unlock()
    }

    private func shouldRun() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    private func currentFD() -> Int32 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return listenFD
    }

    private func loop() {
        while shouldRun() {
            let fd = currentFD()
            if fd < 0 { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let rc = poll(&pfd, 1, 200)
            if rc < 0 {
                if errno == EINTR { continue }
                break
            }
            if rc == 0 { continue }
            let client = accept(fd, nil, nil)
            if client < 0 { continue }
            if !Sock.peerIsLoopback(client) {
                Sock.close(client)
                continue
            }
            inflight.enter()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                defer { self?.inflight.leave() }
                self?.handle(client)
                Sock.close(client)
            }
        }
    }

    private func handle(_ fd: Int32) {
        let deadline = Date().addingTimeInterval(5)
        var data = Data()
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            if data.count > 32_768 { return }
            guard let chunk = try? Sock.recvSome(fd, max: 4096, deadline: deadline), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard var request = HTTPCodec.parse(data) else { return }
        let length = Int(request.headers["content-length"] ?? "0") ?? 0
        if length > 256 * 1024 { return }
        while request.body.count < length {
            guard let chunk = try? Sock.recvSome(fd, max: min(4096, length - request.body.count), deadline: deadline),
                  !chunk.isEmpty else { break }
            request.body.append(chunk)
        }
        if request.body.count > length {
            request.body = request.body.prefix(length)
        }
        let response = handler(request)
        _ = try? Sock.sendAll(fd, data: HTTPCodec.encode(response), deadline: Date().addingTimeInterval(5))
    }
}

public enum LocalHTTPClient {
    public static func call(
        port: Int,
        method: String,
        path: String,
        token: String,
        body: Data?,
        timeout: TimeInterval = 30
    ) -> (Int, Data) {
        let deadline = Date().addingTimeInterval(timeout)
        guard let fd = try? Sock.tcp() else { return (-1, Data()) }
        defer { Sock.close(fd) }
        do {
            try Sock.connectLoopback(fd, port: port, deadline: deadline)
            var payload = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nAuthorization: Bearer \(token)\r\nX-Huanxian-Source: cli\r\n"
            if let body {
                payload += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n"
                var data = Data(payload.utf8)
                data.append(body)
                try Sock.sendAll(fd, data: data, deadline: deadline)
            } else {
                payload += "\r\n"
                try Sock.sendAll(fd, data: Data(payload.utf8), deadline: deadline)
            }
            var data = Data()
            while data.count < 1_000_000 {
                let chunk = try Sock.recvSome(fd, max: 8192, deadline: deadline)
                if chunk.isEmpty { break }
                data.append(chunk)
            }
            guard let range = data.range(of: Data("\r\n\r\n".utf8)) else { return (-1, data) }
            let header = String(data: data.subdata(in: 0..<range.lowerBound), encoding: .utf8) ?? ""
            let status = Int(header.split(separator: " ").dropFirst().first ?? "") ?? -1
            let rawBody = data.subdata(in: range.upperBound..<data.count)
            return (status, rawBody)
        } catch {
            return (-1, Data())
        }
    }
}
