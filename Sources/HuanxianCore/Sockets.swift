import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum Loopback {
    static func contains(networkOrder addr: UInt32) -> Bool {
        let host = UInt32(bigEndian: addr)
        return (host & 0xff00_0000) == 0x7f00_0000
    }

    static func isAllowedHost(_ host: String) -> Bool {
        host == "127.0.0.1"
    }
}

enum SockError: Error, Equatable, CustomStringConvertible {
    case timeout
    case refused
    case failed(String)

    var description: String {
        switch self {
        case .timeout: return "timeout"
        case .refused: return "refused"
        case .failed(let message): return message
        }
    }
}

enum Sock {
    private static let once: Void = {
        signal(SIGPIPE, SIG_IGN)
    }()

    static func prepare() {
        _ = once
    }

    static func tcp() throws -> Int32 {
        prepare()
        #if canImport(Glibc)
        let socketType = Int32(SOCK_STREAM.rawValue)
        #else
        let socketType = SOCK_STREAM
        #endif
        let fd = socket(AF_INET, socketType, 0)
        if fd < 0 { throw SockError.failed("socket") }
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        return fd
    }

    static func setNonblocking(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags < 0 { throw SockError.failed("fcntl") }
        if fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 { throw SockError.failed("nonblock") }
    }

    static func bindLoopback(_ fd: Int32, port: Int) throws {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = UInt32(0x7f00_0001).bigEndian
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(fd, raw, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 { throw SockError.failed("bind \(errno)") }
    }

    static func endpoint(_ fd: Int32) throws -> (host: String, port: Int) {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                getsockname(fd, raw, &len)
            }
        }
        if result != 0 { throw SockError.failed("getsockname") }
        let port = Int(UInt16(bigEndian: addr.sin_port))
        let hostOrder = UInt32(bigEndian: addr.sin_addr.s_addr)
        let host = "\((hostOrder >> 24) & 0xff).\((hostOrder >> 16) & 0xff).\((hostOrder >> 8) & 0xff).\(hostOrder & 0xff)"
        return (host, port)
    }

    static func peerIsLoopback(_ fd: Int32) -> Bool {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                getpeername(fd, raw, &len)
            }
        }
        if result != 0 { return false }
        return Loopback.contains(networkOrder: addr.sin_addr.s_addr)
    }

    static func connectLoopback(_ fd: Int32, port: Int, deadline: Date) throws {
        try setNonblocking(fd)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = UInt32(0x7f00_0001).bigEndian
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                connect(fd, raw, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return }
        if errno != EINPROGRESS { throw errno == ECONNREFUSED ? SockError.refused : SockError.failed("connect") }
        try wait(fd, events: Int16(POLLOUT), deadline: deadline)
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        if err == ECONNREFUSED { throw SockError.refused }
        if err != 0 { throw SockError.failed("soerror \(err)") }
    }

    static func wait(_ fd: Int32, events: Int16, deadline: Date) throws {
        while true {
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { throw SockError.timeout }
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let rc = poll(&pfd, 1, Int32(min(remain * 1000, 60_000)))
            if rc == 0 { throw SockError.timeout }
            if rc < 0 {
                if errno == EINTR { continue }
                throw SockError.failed("poll")
            }
            return
        }
    }

    static func sendAll(_ fd: Int32, data: Data, deadline: Date) throws {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            try wait(fd, events: Int16(POLLOUT), deadline: deadline)
            let sent = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return write(fd, base.advanced(by: offset), bytes.count - offset)
            }
            if sent > 0 {
                offset += sent
                continue
            }
            if sent < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) { continue }
            throw SockError.failed("write")
        }
    }

    static func recvSome(_ fd: Int32, max: Int, deadline: Date) throws -> Data {
        try wait(fd, events: Int16(POLLIN), deadline: deadline)
        var buffer = [UInt8](repeating: 0, count: max)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return read(fd, base, max)
            }
            if count > 0 { return Data(buffer.prefix(count)) }
            if count == 0 { return Data() }
            if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw SockError.failed("read")
        }
    }

    static func close(_ fd: Int32) {
        _ = DarwinClose(fd)
    }
}

private func DarwinClose(_ fd: Int32) -> Int32 {
    close(fd)
}
