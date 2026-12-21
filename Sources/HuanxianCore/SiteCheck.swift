import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SiteSample: Equatable {
    public var target: CheckTarget
    public var status: Int?
    public var latencyMs: Int?
    public var error: String?

    public init(target: CheckTarget, status: Int?, latencyMs: Int?, error: String?) {
        self.target = target
        self.status = status
        self.latencyMs = latencyMs
        self.error = error
    }

    public var outcome: SiteOutcome {
        let up = status.map(CheckCatalog.isUp(status:)) ?? false
        return SiteOutcome(id: target.id, group: target.group, up: up, latencyMs: up ? latencyMs : nil, status: status)
    }
}

public protocol SiteChecking: AnyObject {
    /// Health checks call this from several threads at once. Implementations must tolerate concurrent calls.
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample
}

public enum SiteProbe {
    public static let telegramTimeout: TimeInterval = 8

    public static func timeout(for target: CheckTarget, fallback: TimeInterval) -> TimeInterval {
        target.group == .telegram ? telegramTimeout : fallback
    }

    /// Telegram gets one immediate retry. A 200, 204, or 3xx on either attempt counts as up.
    /// Other sites are checked once.
    public static func check(
        _ checker: SiteChecking,
        target: CheckTarget,
        proxyPort: Int?,
        proxyProtocol: ProxyProtocol?,
        timeout: TimeInterval
    ) -> SiteSample {
        let limit = Self.timeout(for: target, fallback: timeout)
        let first = checker.check(target: target, proxyPort: proxyPort, proxyProtocol: proxyProtocol, timeout: limit)
        guard target.group == .telegram, !first.outcome.up else { return first }
        return checker.check(target: target, proxyPort: proxyPort, proxyProtocol: proxyProtocol, timeout: limit)
    }
}

public final class ClashAPIController {
    public var forbidSwitch: Bool
    public init(env: [String: String]? = nil) {
        let env = env ?? AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        forbidSwitch = env["HUANXIAN_FORBID_SWITCH"] == "1"
    }

    /// Read-only. Only 127.0.0.1. Secret is read from the environment or the support directory, never from the repo.
    public func listSelectors(port: Int, secret: String?) -> (names: [String], error: String?) {
        guard (1...65535).contains(port) else { return ([], "API 端口无效") }
        let loaded = get(port: port, path: "/proxies", secret: secret)
        if let message = loaded.error { return ([], message) }
        if let data = loaded.data {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let proxies = object["proxies"] as? [String: Any] else {
                return ([], "mihomo API 没有返回节点列表")
            }
            var names: [String] = []
            for (name, value) in proxies {
                guard let info = value as? [String: Any], let type = info["type"] as? String else { continue }
                if type == "Selector" || type == "URLTest" || type == "Fallback" {
                    if let all = info["all"] as? [String] {
                        names.append(contentsOf: all)
                    }
                }
                if type != "Direct" && type != "Reject" && type != "Selector" && type != "URLTest" && type != "Fallback" && type != "Compatible" && type != "Pass" {
                    names.append(name)
                }
            }
            let unique = Array(Set(names)).sorted()
            if unique.isEmpty { return ([], "mihomo API 没有可检测的节点") }
            return (unique, nil)
        }
        return ([], "mihomo API 没有返回节点列表")
    }

    /// Changes the selected node inside mihomo. Refuses when tests set HUANXIAN_FORBID_SWITCH.
    public func select(port: Int, secret: String?, group: String, node: String) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        let payload = try? JSONSerialization.data(withJSONObject: ["name": node])
        let saved = put(port: port, path: "/proxies/\(group.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? group)", secret: secret, body: payload ?? Data())
        if let message = saved.error {
            return CtlResult(code: 1, stdout: "", stderr: message + "\n")
        }
        return CtlResult(code: 0, stdout: "selected \(node)\n", stderr: "")
    }

    private func get(port: Int, path: String, secret: String?) -> (data: Data?, error: String?) {
        let result = request(port: port, path: path, method: "GET", secret: secret, body: nil)
        return (result.data, result.error)
    }

    private func put(port: Int, path: String, secret: String?, body: Data) -> (data: Data?, error: String?) {
        let result = request(port: port, path: path, method: "PUT", secret: secret, body: body)
        return (result.data, result.error)
    }

    private func request(port: Int, path: String, method: String, secret: String?, body: Data?, timeout: TimeInterval = 5) -> (data: Data?, status: Int, error: String?) {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            return (nil, 0, "地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let secret, !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.setMessage(error.localizedDescription)
            } else if let http = response as? HTTPURLResponse {
                box.setStatus(http.statusCode)
                if !(200...299).contains(http.statusCode) {
                    box.setMessage("mihomo API HTTP \(http.statusCode)")
                } else {
                    box.setData(data ?? Data())
                }
            } else {
                box.setData(data ?? Data())
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        let saved = box.snapshot()
        let status = saved.status ?? 0
        if saved.data == nil {
            return (nil, status, saved.message ?? "mihomo API 没有响应")
        }
        return (saved.data, status, nil)
    }

    /// Read-only snapshot of `/proxies`. Does not select a node. The secret stays in this call.
    public func picture(port: Int, secret: String?) -> ClashPicture {
        guard (1...65535).contains(port) else { return .unavailable }
        let proxies = request(port: port, path: "/proxies", method: "GET", secret: secret, body: nil)
        if proxies.status == 401 || proxies.status == 403 { return .needsSecret }
        guard (200...299).contains(proxies.status),
              let data = proxies.data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else {
            return .unavailable
        }
        let providers = request(port: port, path: "/providers/proxies", method: "GET", secret: secret, body: nil)
        let providerText = providers.data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let delay = httpStatus(port: port, path: "/proxies/GLOBAL/delay?timeout=1&url=http://www.gstatic.com/generate_204", secret: secret)
        return ClashJSON.picture(proxiesJSON: text, providersJSON: providerText, delayStatus: delay)
    }

    private func httpStatus(port: Int, path: String, secret: String?) -> Int {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return 0 }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3
        if let secret, !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { _, response, _ in
            box.setStatus((response as? HTTPURLResponse)?.statusCode)
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 4)
        return box.snapshot().status ?? 0
    }
}

extension ClashAPIController: ClashPicturing {
    public func pictureUnix(path: String, secret: String?) -> ClashPicture {
        let loaded = UnixControl.get(socketPath: path, path: "/proxies", secret: secret)
        if loaded.status == 401 || loaded.status == 403 { return .needsSecret }
        guard (200...299).contains(loaded.status), !loaded.body.isEmpty else { return .unavailable }
        let providers = UnixControl.get(socketPath: path, path: "/providers/proxies", secret: secret)
        return ClashJSON.picture(proxiesJSON: loaded.body, providersJSON: providers.body, delayStatus: 0)
    }

    public func selectNode(port: Int, unixPath: String, secret: String?, group: String, node: String) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        if port > 0 {
            return select(port: port, secret: secret, group: group, node: node)
        }
        if unixPath.isEmpty {
            return CtlResult(code: 1, stdout: "", stderr: "没有控制器\n")
        }
        let payload = (try? JSONSerialization.data(withJSONObject: ["name": node])) ?? Data()
        let saved = UnixControl.put(socketPath: unixPath, path: "/proxies/\(Self.encode(group))", secret: secret, body: payload)
        if (200...299).contains(saved.status) {
            return CtlResult(code: 0, stdout: "selected \(node)\n", stderr: "")
        }
        return CtlResult(code: 1, stdout: "", stderr: "切换节点失败\n")
    }

    public func nodeDelay(port: Int, unixPath: String, secret: String?, node: String) -> (milliseconds: Int?, timedOut: Bool) {
        let path = "/proxies/\(Self.encode(node))/delay?timeout=4000&url=http://www.gstatic.com/generate_204"
        if port > 0 {
            let loaded = request(port: port, path: path, method: "GET", secret: secret, body: nil, timeout: 6)
            let body = loaded.data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return ClashDelayJSON.read(body: body, status: loaded.status)
        }
        if unixPath.isEmpty { return (nil, true) }
        let loaded = UnixControl.get(socketPath: unixPath, path: path, secret: secret)
        return ClashDelayJSON.read(body: loaded.body, status: loaded.status)
    }

    public func setTun(port: Int, unixPath: String, secret: String?, enabled: Bool) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        let payload = TunConfigJSON.patchBody(enabled: enabled)
        let saved: (status: Int, body: String)
        if port > 0 {
            let response = request(port: port, path: "/configs", method: "PATCH", secret: secret, body: payload, timeout: 6)
            let body = response.data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            saved = (response.status, body)
        } else if !unixPath.isEmpty {
            saved = UnixControl.patch(socketPath: unixPath, path: "/configs", secret: secret, body: payload)
        } else {
            return CtlResult(code: 1, stdout: "", stderr: "没有控制器\n")
        }
        guard (200...299).contains(saved.status) else {
            return CtlResult(code: 1, stdout: "", stderr: "TUN 开关失败\n")
        }
        let confirmed: Bool?
        if port > 0 {
            let read = request(port: port, path: "/configs", method: "GET", secret: secret, body: nil, timeout: 4)
            let body = read.data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            confirmed = TunConfigJSON.enabled(in: body)
        } else {
            let read = UnixControl.get(socketPath: unixPath, path: "/configs", secret: secret)
            confirmed = TunConfigJSON.enabled(in: read.body)
        }
        guard confirmed == enabled else {
            return CtlResult(code: 1, stdout: "", stderr: "TUN 读回和设置不一致\n")
        }
        return CtlResult(code: 0, stdout: enabled ? "tun on\n" : "tun off\n", stderr: "")
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}

enum UnixControl {
    static func get(socketPath: String, path: String, secret: String?) -> (status: Int, body: String) {
        exchange(socketPath: socketPath, method: "GET", path: path, secret: secret, body: Data())
    }

    static func put(socketPath: String, path: String, secret: String?, body: Data) -> (status: Int, body: String) {
        exchange(socketPath: socketPath, method: "PUT", path: path, secret: secret, body: body)
    }

    static func patch(socketPath: String, path: String, secret: String?, body: Data) -> (status: Int, body: String) {
        exchange(socketPath: socketPath, method: "PATCH", path: path, secret: secret, body: body)
    }

    private static func exchange(socketPath: String, method: String, path: String, secret: String?, body: Data) -> (status: Int, body: String) {
        #if canImport(Darwin)
        return DarwinUnixHTTP.exchange(socketPath: socketPath, method: method, path: path, secret: secret, body: body)
        #else
        _ = (socketPath, method, path, secret, body)
        return (0, "")
        #endif
    }
}

#if canImport(Darwin)
private enum DarwinUnixHTTP {
    static func exchange(socketPath: String, method: String, path: String, secret: String?, body: Data) -> (status: Int, body: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return (0, "") }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let copied = socketPath.withCString { source -> Bool in
            withUnsafeMutablePointer(to: &address.sun_path) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: 104) { destination in
                    strncpy(destination, source, 103)
                    destination[103] = 0
                    return true
                }
            }
        }
        if !copied { return (0, "") }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                connect(fd, raw, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connected != 0 { return (0, "") }
        var header = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: \(body.count)\r\n"
        if let secret, !secret.isEmpty {
            header += "Authorization: Bearer \(secret)\r\n"
        }
        header += "\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        let sent = packet.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return send(fd, base, raw.count, 0)
        }
        if sent < 0 { return (0, "") }
        var buffer = [UInt8](repeating: 0, count: 8192)
        var collected = Data()
        while collected.count < 1_000_000 {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count <= 0 { break }
            collected.append(buffer, count: count)
        }
        let text = String(data: collected, encoding: .utf8) ?? ""
        let status = Int(text.split(separator: " ").dropFirst().first ?? "") ?? 0
        let bodyText = text.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")
        return (status, bodyText)
    }
}
#endif

private final class ResultBox {
    private let lock = NSLock()
    private var data: Data?
    private var message: String?
    private var status: Int?

    func setData(_ data: Data?) {
        lock.lock()
        self.data = data
        lock.unlock()
    }

    func setMessage(_ message: String?) {
        lock.lock()
        self.message = message
        lock.unlock()
    }

    func setStatus(_ status: Int?) {
        lock.lock()
        self.status = status
        lock.unlock()
    }

    func snapshot() -> (data: Data?, message: String?, status: Int?) {
        lock.lock()
        defer { lock.unlock() }
        return (data, message, status)
    }
}

public final class ClashSubscriptionWorker: SubscriptionApplying {
    public init() {}

    public func refreshClashProvider(port: Int, provider: String) -> String? {
        guard (1...65535).contains(port) else { return "API 端口无效" }
        guard let encoded = provider.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "http://127.0.0.1:\(port)/providers/proxies/\(encoded)") else {
            return "地址无效"
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error {
                box.setMessage(error.localizedDescription)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                box.setMessage("mihomo 订阅刷新 HTTP \(http.statusCode)。若接口要求密钥，把它放在应用支持目录的 clash.secret，不要写进仓库。")
            } else {
                box.setData(Data())
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 21)
        let saved = box.snapshot()
        return saved.data == nil ? (saved.message ?? "订阅刷新没有响应") : nil
    }

    public func backupAndWriteProviderURL(configPath: String, provider: String, url: String) -> String? {
        let original = URL(fileURLWithPath: configPath)
        guard let text = try? String(contentsOf: original, encoding: .utf8) else { return "读不到 mihomo 配置" }
        guard let updated = MihomoConfigEdit.replacingProviderURL(yaml: text, provider: provider, url: url) else {
            return "配置里没有找到这个订阅项"
        }
        let backup = original.appendingPathExtension("huanxian-backup")
        do {
            if FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.copyItem(at: original, to: backup)
            try updated.write(to: original, atomically: true, encoding: .utf8)
        } catch {
            return "写入配置前的备份失败"
        }
        return nil
    }
}

public final class ProxySiteChecker: SiteChecking {
    public init() {}

    public func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        guard let url = URL(string: target.url) else {
            return SiteSample(target: target, status: nil, latencyMs: nil, error: "地址无效")
        }
        if let proxyPort, !((1...65535).contains(proxyPort)) {
            return SiteSample(target: target, status: nil, latencyMs: nil, error: "代理端口无效")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        if let proxyPort, let proxyProtocol {
            switch proxyProtocol {
            case .http:
                config.connectionProxyDictionary = [
                    "HTTPEnable": 1,
                    "HTTPProxy": "127.0.0.1",
                    "HTTPPort": proxyPort,
                    "HTTPSEnable": 1,
                    "HTTPSProxy": "127.0.0.1",
                    "HTTPSPort": proxyPort,
                ]
            case .socks:
                config.connectionProxyDictionary = [
                    "SOCKSEnable": 1,
                    "SOCKSProxy": "127.0.0.1",
                    "SOCKSPort": proxyPort,
                ]
            }
        }
        let session = URLSession(configuration: config)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        let started = Date()
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        session.dataTask(with: request) { _, response, error in
            if let error {
                box.setMessage(error.localizedDescription)
            }
            box.setStatus((response as? HTTPURLResponse)?.statusCode)
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        session.invalidateAndCancel()
        let saved = box.snapshot()
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if let status = saved.status, CheckCatalog.isUp(status: status) {
            return SiteSample(target: target, status: status, latencyMs: ms, error: nil)
        }
        return SiteSample(target: target, status: saved.status, latencyMs: nil, error: saved.message ?? "不通")
    }
}

/// Classifies loopback listeners. `/version` Unauthorized marks the controller. A generate_204 through the port marks a mixed listener. Secrets are never read.
public final class LoopbackPortClassifier: PortClassifying {
    private static let queue = DispatchQueue(label: "huanxian.classify", attributes: .concurrent)

    public init() {}

    public func classify(ports: [Int]) -> [Int: PortRole] {
        let box = RoleBox()
        let group = DispatchGroup()
        for port in Set(ports) where (1...65535).contains(port) {
            group.enter()
            Self.queue.async {
                let version = Self.get(url: "http://127.0.0.1:\(port)/version", proxy: nil)
                let unauthorized = ListenerLayout.isController(status: version.status, body: version.body)
                let alive = unauthorized ? false : Self.proxyAlive(port: port)
                box.set(port, PortRole(unauthorized: unauthorized, proxyAlive: alive))
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 8)
        return box.values
    }

    private static func proxyAlive(port: Int) -> Bool {
        let loaded = get(url: "http://www.gstatic.com/generate_204", proxy: port)
        return loaded.status == 204 || loaded.status == 200
    }

    private static func get(url: String, proxy: Int?) -> (status: Int, body: String) {
        guard let target = URL(string: url) else { return (0, "") }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.8
        config.timeoutIntervalForResource = 1
        if let proxy {
            config.connectionProxyDictionary = [
                "HTTPEnable": 1,
                "HTTPProxy": "127.0.0.1",
                "HTTPPort": proxy,
                "HTTPSEnable": 1,
                "HTTPSProxy": "127.0.0.1",
                "HTTPSPort": proxy,
            ]
        }
        let session = URLSession(configuration: config)
        var request = URLRequest(url: target)
        request.timeoutInterval = 0.8
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        session.dataTask(with: request) { data, response, _ in
            box.setStatus((response as? HTTPURLResponse)?.statusCode)
            box.setData(data)
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 1.2)
        session.invalidateAndCancel()
        let saved = box.snapshot()
        let body = saved.data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return (saved.status ?? 0, body)
    }
}

private final class RoleBox {
    private let lock = NSLock()
    private var roles: [Int: PortRole] = [:]
    func set(_ port: Int, _ role: PortRole) {
        lock.lock()
        roles[port] = role
        lock.unlock()
    }
    var values: [Int: PortRole] {
        lock.lock()
        let copy = roles
        lock.unlock()
        return copy
    }
}
