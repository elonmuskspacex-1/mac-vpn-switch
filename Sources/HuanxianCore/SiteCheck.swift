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
        return SiteOutcome(id: target.id, group: target.group, up: up, latencyMs: up ? latencyMs : nil)
    }
}

public protocol SiteChecking: AnyObject {
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample
}

public final class ClashAPIController {
    public var forbidSwitch: Bool
    public init(env: [String: String]? = nil) {
        let env = env ?? ProcessInfo.processInfo.environment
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
        request(port: port, path: path, method: "GET", secret: secret, body: nil)
    }

    private func put(port: Int, path: String, secret: String?, body: Data) -> (data: Data?, error: String?) {
        request(port: port, path: path, method: "PUT", secret: secret, body: body)
    }

    private func request(port: Int, path: String, method: String, secret: String?, body: Data?) -> (data: Data?, error: String?) {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            return (nil, "地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 5
        if let secret, !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.message = error.localizedDescription
            } else if let http = response as? HTTPURLResponse {
                box.status = http.statusCode
                if !(200...299).contains(http.statusCode) {
                    box.message = "mihomo API HTTP \(http.statusCode)"
                } else {
                    box.data = data ?? Data()
                }
            } else {
                box.data = data ?? Data()
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 6)
        return (box.data, box.data == nil ? (box.message ?? "mihomo API 没有响应") : nil)
    }

    /// Read-only snapshot of `/proxies`. Does not select a node.
    public func picture(port: Int) -> ClashPicture {
        guard (1...65535).contains(port) else { return .unavailable }
        let secret = Self.storedSecret()
        let proxies = get(port: port, path: "/proxies", secret: secret)
        guard let data = proxies.data, let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            return .unavailable
        }
        let providers = get(port: port, path: "/providers/proxies", secret: secret)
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
            box.status = (response as? HTTPURLResponse)?.statusCode
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 4)
        return box.status ?? 0
    }

    private static func storedSecret() -> String? {
        let env = ProcessInfo.processInfo.environment["HUANXIAN_CLASH_API_SECRET"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let env, !env.isEmpty { return env }
        let file = AppPaths.production().root.appendingPathComponent("clash.secret")
        let text = (try? String(contentsOf: file, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text?.isEmpty == false) ? text : nil
    }
}

extension ClashAPIController: ClashPicturing {}

private final class ResultBox {
    var data: Data?
    var message: String?
    var status: Int?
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
                box.message = error.localizedDescription
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                box.message = "mihomo 订阅刷新 HTTP \(http.statusCode)。若接口要求密钥，把它放在应用支持目录的 clash.secret，不要写进仓库。"
            } else {
                box.data = Data()
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 21)
        return box.data == nil ? (box.message ?? "订阅刷新没有响应") : nil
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
                box.message = error.localizedDescription
            }
            box.status = (response as? HTTPURLResponse)?.statusCode
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        session.invalidateAndCancel()
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if let status = box.status, CheckCatalog.isUp(status: status) {
            return SiteSample(target: target, status: status, latencyMs: ms, error: nil)
        }
        return SiteSample(target: target, status: box.status, latencyMs: nil, error: box.message ?? "不通")
    }
}
