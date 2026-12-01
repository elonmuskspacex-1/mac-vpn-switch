import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Clients that can actually import or refresh an external subscription URL.
/// 极连云 only signs in with its own account, so it is not offered here.
public enum UniversalClients {
    public static let ids = ["clash", "shadowrocket"]

    public static func labels(in ids: [String]) -> [String] {
        ids.map { id in
            switch id {
            case "clash": return "mihomo"
            case "shadowrocket": return "小火箭"
            default: return id
            }
        }
    }
}

public struct SharedSubscription: Codable, Equatable {
    public var id: String
    public var label: String
    public var url: String
    public var clients: [String]

    public init(id: String, label: String, url: String, clients: [String]) {
        self.id = id
        self.label = label
        self.url = url
        self.clients = clients
    }
}

public struct SubscriptionStats: Codable, Equatable {
    public var id: String
    public var format: String
    public var nodes: Int
    public var upload: Int64?
    public var download: Int64?
    public var total: Int64?
    public var expire: Int64?
    public var notice: String

    public init(id: String, format: String, nodes: Int, upload: Int64?, download: Int64?, total: Int64?, expire: Int64?, notice: String = "") {
        self.id = id
        self.format = format
        self.nodes = nodes
        self.upload = upload
        self.download = download
        self.total = total
        self.expire = expire
        self.notice = notice
    }
}

public struct SharedSubscriptionPublic: Codable, Equatable {
    public var id: String
    public var label: String
    public var mask: String
    public var clients: [String]
    public var nodes: Int
    public var remaining: String
    public var expire: String
    public var notice: String

    public init(id: String, label: String, mask: String, clients: [String], nodes: Int, remaining: String, expire: String, notice: String = "") {
        self.id = id
        self.label = label
        self.mask = mask
        self.clients = clients
        self.nodes = nodes
        self.remaining = remaining
        self.expire = expire
        self.notice = notice
    }
}

public struct ImportPreview: Codable, Equatable {
    public var id: String
    public var label: String
    public var clients: [String]
    public var lines: [String]

    public init(id: String, label: String, clients: [String], lines: [String]) {
        self.id = id
        self.label = label
        self.clients = clients
        self.lines = lines
    }
}

public struct SubscriptionFetch {
    public var status: Int
    public var body: String
    public var userInfo: String
    public var error: String?

    public init(status: Int, body: String, userInfo: String, error: String?) {
        self.status = status
        self.body = body
        self.userInfo = userInfo
        self.error = error
    }
}

public protocol SubscriptionFetching: AnyObject {
    func fetch(url: String) -> SubscriptionFetch
}

public protocol LinkOpening: AnyObject {
    func open(url: String) -> String?
}

public enum SharedSubscriptionBook {
    public static let account = "shared.subscriptions"

    public static func list(store: SecretStoring) -> [SharedSubscription] {
        guard let raw = store.load(account: account), let data = raw.data(using: .utf8) else { return [] }
        return (try? JSONCoders.decoder().decode([SharedSubscription].self, from: data)) ?? []
    }

    public static func save(store: SecretStoring, id: String?, label: String, url: String, clients: [String]) -> String? {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "请填写订阅名称" }
        let chosen = clients.filter { UniversalClients.ids.contains($0) }
        if chosen.count != clients.count || chosen.isEmpty {
            return "只能分配给 mihomo 或小火箭"
        }
        var rows = list(store: store)
        let keptURL: String
        let storedID: String
        if let id {
            guard ClientID.isSafe(id), let index = rows.firstIndex(where: { $0.id == id }) else { return "没有这条订阅" }
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                keptURL = rows[index].url
            } else if URL(string: trimmed)?.host == nil {
                return "订阅需要是带主机名的链接"
            } else {
                keptURL = trimmed
            }
            storedID = id
            rows[index] = SharedSubscription(id: id, label: name, url: keptURL, clients: chosen)
        } else {
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard URL(string: trimmed)?.host != nil else { return "订阅需要是带主机名的链接" }
            keptURL = trimmed
            storedID = freshID(existing: rows.map(\.id))
            rows.append(SharedSubscription(id: storedID, label: name, url: keptURL, clients: chosen))
        }
        return write(rows, store: store)
    }

    public static func delete(store: SecretStoring, id: String) -> String? {
        var rows = list(store: store)
        let before = rows.count
        rows.removeAll { $0.id == id }
        if rows.count == before { return "没有这条订阅" }
        return write(rows, store: store)
    }

    public static func publish(_ rows: [SharedSubscription], stats: [SubscriptionStats]) -> [SharedSubscriptionPublic] {
        rows.map { row in
            let stat = stats.first { $0.id == row.id }
            return SharedSubscriptionPublic(
                id: row.id,
                label: row.label,
                mask: SecretMask.subscription(row.url),
                clients: row.clients,
                nodes: stat?.nodes ?? 0,
                remaining: SubscriptionText.remaining(upload: stat?.upload, download: stat?.download, total: stat?.total),
                expire: SubscriptionText.expire(stat?.expire),
                notice: stat?.notice ?? ""
            )
        }
    }

    private static func write(_ rows: [SharedSubscription], store: SecretStoring) -> String? {
        guard let data = try? JSONCoders.encoder().encode(rows), let text = String(data: data, encoding: .utf8) else {
            return "订阅没有写成记录"
        }
        do {
            try store.save(account: account, value: text)
            return nil
        } catch {
            return "钥匙串写入失败"
        }
    }

    private static func freshID(existing: [String]) -> String {
        var candidate = "s" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        while existing.contains(candidate) || !ClientID.isSafe(candidate) {
            candidate = "s" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        }
        return candidate
    }
}

public enum SubscriptionNodes {
    public static func isAnnouncement(_ name: String) -> Bool {
        let keys = ["套餐到期", "剩余流量", "关站", "公告", "到期时间", "流量已用", "流量用完", "官网地址", "套餐已到期", "距离下次", "重置日期", "流量剩余"]
        return keys.contains { name.contains($0) }
    }
}

public enum SubscriptionText {
    private static let schemes = ["ss://", "ssr://", "vmess://", "vless://", "trojan://", "hysteria2://", "hysteria://", "hy2://", "tuic://", "anytls://"]

    public static func summarize(body: String, userInfo: String) -> SubscriptionStats {
        let info = parseUserInfo(userInfo)
        let (format, nodes) = classify(body)
        return SubscriptionStats(
            id: "",
            format: format,
            nodes: nodes,
            upload: info.upload,
            download: info.download,
            total: info.total,
            expire: info.expire,
            notice: groupNotices(body).joined(separator: " ")
        )
    }

    public static func remaining(upload: Int64?, download: Int64?, total: Int64?) -> String {
        guard let upload, let download, let total else { return "流量未知" }
        return "剩余 \(ByteText.format(total - upload - download))"
    }

    public static func expire(_ unix: Int64?) -> String {
        guard let unix, unix > 0 else { return "未提供到期时间" }
        return "到期 \(utcDay(unix))"
    }

    public static func parseUserInfo(_ header: String) -> (upload: Int64?, download: Int64?, total: Int64?, expire: Int64?) {
        var upload: Int64?
        var download: Int64?
        var total: Int64?
        var expire: Int64?
        for part in header.split(separator: ";") {
            let bits = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard bits.count == 2, let value = Int64(bits[1]) else { continue }
            switch bits[0].lowercased() {
            case "upload": upload = value
            case "download": download = value
            case "total": total = value
            case "expire": expire = value
            default: break
            }
        }
        return (upload, download, total, expire)
    }

    private static func classify(_ body: String) -> (String, Int) {
        if let count = clashProxyCount(body) { return ("clash", count) }
        if let count = linkCount(body) { return ("links", count) }
        if let decoded = decodeBase64(body), let count = linkCount(decoded) { return ("base64", count) }
        return ("unknown", 0)
    }

    private static func clashProxyCount(_ body: String) -> Int? {
        var inProxies = false
        var headerIndent = 0
        var count = 0
        var saw = false
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxies:" && indent == 0 {
                inProxies = true
                saw = true
                headerIndent = indent
                continue
            }
            if inProxies && indent <= headerIndent && trimmed.hasSuffix(":") && !trimmed.hasPrefix("-") {
                inProxies = false
            }
            if inProxies && trimmed.hasPrefix("-") {
                let name = nodeName(trimmed)
                if let name, SubscriptionNodes.isAnnouncement(name) { continue }
                count += 1
            }
        }
        return saw ? count : nil
    }

    private static func linkCount(_ body: String) -> Int? {
        var count = 0
        for raw in body.split(whereSeparator: \.isNewline) {
            let trimmed = String(raw).trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()
            guard schemes.contains(where: { lower.hasPrefix($0) }) else { continue }
            if let name = linkRemark(trimmed), SubscriptionNodes.isAnnouncement(name) { continue }
            count += 1
        }
        return count > 0 ? count : nil
    }

    private static func nodeName(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let range = trimmed.range(of: "name:") else { return nil }
        var value = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") || value.hasPrefix("'") {
            let quote = value.removeFirst()
            if let end = value.firstIndex(of: quote) { value = String(value[..<end]) }
        } else if let comma = value.firstIndex(of: ",") {
            value = String(value[..<comma]).trimmingCharacters(in: .whitespaces)
        }
        return value.isEmpty ? nil : value
    }

    private static func linkRemark(_ line: String) -> String? {
        guard let hash = line.lastIndex(of: "#") else { return nil }
        let raw = String(line[line.index(after: hash)...])
        return raw.removingPercentEncoding ?? raw
    }

    private static func groupNotices(_ body: String) -> [String] {
        let names = proxyNames(body).filter { !SubscriptionNodes.isAnnouncement($0) }
        var notices: [String] = []
        var inGroups = false
        var group: String?
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxy-groups:" && indent == 0 {
                inGroups = true
                continue
            }
            if inGroups && indent == 0 && trimmed.hasSuffix(":") && !trimmed.hasPrefix("-") { inGroups = false }
            guard inGroups else { continue }
            if trimmed.hasPrefix("-") {
                group = nodeName(trimmed)
            }
            guard trimmed.hasPrefix("filter:") else { continue }
            var pattern = String(trimmed.dropFirst("filter:".count)).trimmingCharacters(in: .whitespaces)
            if pattern.hasPrefix("\"") || pattern.hasPrefix("'") {
                let quote = pattern.removeFirst()
                if let end = pattern.firstIndex(of: quote) { pattern = String(pattern[..<end]) }
            }
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let matched = names.contains { name in
                let range = NSRange(name.startIndex..., in: name)
                return expression.firstMatch(in: name, range: range) != nil
            }
            if !matched {
                notices.append("代理组「\(group ?? "未命名")」的筛选没有匹配到节点")
            }
        }
        return notices
    }

    private static func proxyNames(_ body: String) -> [String] {
        var inProxies = false
        var names: [String] = []
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxies:" && indent == 0 { inProxies = true; continue }
            if inProxies && indent == 0 && trimmed.hasSuffix(":") && !trimmed.hasPrefix("-") { inProxies = false }
            guard inProxies, trimmed.hasPrefix("-"), let name = nodeName(trimmed) else { continue }
            names.append(name)
        }
        return names
    }

    private static func decodeBase64(_ body: String) -> String? {
        let compact = body.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard let data = Data(base64Encoded: String(String.UnicodeScalarView(compact)), options: [.ignoreUnknownCharacters]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func utcDay(_ unix: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(unix)))
    }
}

public enum ByteText {
    public static func format(_ bytes: Int64) -> String {
        if bytes < 0 { return "已超出 \(format(-bytes))" }
        if bytes < 1024 { return "\(bytes) B" }
        let value = Double(bytes)
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", locale: Locale(identifier: "en_US_POSIX"), value / 1024) }
        if bytes < 1024 * 1024 * 1024 { return String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), value / 1024 / 1024) }
        return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), value / 1024 / 1024 / 1024)
    }
}

public enum ShadowrocketLink {
    /// `shadowrocket://add/sub://` plus standard base64 of the subscription URL.
    public static func addSubscription(url: String, remark: String) -> String? {
        guard URL(string: url)?.host != nil else { return nil }
        let encoded = Data(url.utf8).base64EncodedString()
        let name = remark.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "换线"
        return "shadowrocket://add/sub://\(encoded)?remark=\(name)"
    }
}

public enum ConfigFileBackup {
    public static func replace(at path: String, with contents: String) -> String? {
        let original = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return "读不到 mihomo 配置" }
        let backup = original.appendingPathExtension("huanxian-backup")
        do {
            if FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.copyItem(at: original, to: backup)
            try contents.write(to: original, atomically: true, encoding: .utf8)
        } catch {
            return "写入配置前的备份失败"
        }
        return nil
    }
}

extension MihomoConfigEdit {
    /// Writes the provider with `proxy: DIRECT` and puts `DOMAIN,host,DIRECT` first in rules.
    public static func installingDirectProvider(yaml: String, provider: String, url: String) -> String? {
        guard ClientID.isSafe(provider), let host = URL(string: url)?.host, !host.isEmpty else { return nil }
        let quoted = url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let lines = yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let withProvider = upsertProvider(lines, provider: provider, quotedURL: quoted)
        return upsertDirectRule(withProvider, host: host).joined(separator: "\n")
    }

    private static func upsertProvider(_ lines: [String], provider: String, quotedURL: String) -> [String] {
        var output: [String] = []
        var inProviders = false
        var providerIndent = 0
        var inNamed = false
        var namedIndent = 0
        var sawURL = false
        var sawProxy = false
        var sawSection = false
        var inserted = false

        func closeNamed() {
            let pad = String(repeating: " ", count: namedIndent + 2)
            if !sawURL { output.append("\(pad)url: \"\(quotedURL)\"") }
            if !sawProxy { output.append("\(pad)proxy: DIRECT") }
            inNamed = false
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxy-providers:" {
                if inNamed { closeNamed() }
                inProviders = true
                sawSection = true
                providerIndent = indent
                output.append(line)
                continue
            }
            if inProviders && !trimmed.isEmpty && !trimmed.hasPrefix("#") && indent <= providerIndent && trimmed.hasSuffix(":") {
                if inNamed { closeNamed() }
                inProviders = false
            }
            if inProviders && trimmed == "\(provider):" {
                if inNamed { closeNamed() }
                inNamed = true
                namedIndent = indent
                sawURL = false
                sawProxy = false
                inserted = true
                output.append(line)
                continue
            }
            if inNamed && !trimmed.isEmpty && !trimmed.hasPrefix("#") && indent <= namedIndent {
                closeNamed()
            }
            if inNamed && trimmed.hasPrefix("url:") {
                output.append("\(String(repeating: " ", count: indent))url: \"\(quotedURL)\"")
                sawURL = true
                continue
            }
            if inNamed && trimmed.hasPrefix("proxy:") {
                output.append("\(String(repeating: " ", count: indent))proxy: DIRECT")
                sawProxy = true
                continue
            }
            output.append(line)
        }
        if inNamed { closeNamed() }
        if sawSection && !inserted, let index = output.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "proxy-providers:" }) {
            output.insert(contentsOf: providerBlock(provider, indent: providerIndent, quotedURL: quotedURL), at: index + 1)
        }
        if !sawSection {
            let block = ["proxy-providers:"] + providerBlock(provider, indent: 0, quotedURL: quotedURL)
            if let index = output.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "rules:" }) {
                output.insert(contentsOf: block + [""], at: index)
            } else {
                if output.last?.isEmpty == false { output.append("") }
                output.append(contentsOf: block)
            }
        }
        return output
    }

    private static func providerBlock(_ provider: String, indent: Int, quotedURL: String) -> [String] {
        let pad = String(repeating: " ", count: indent + 2)
        let deep = String(repeating: " ", count: indent + 4)
        return [
            "\(pad)\(provider):",
            "\(deep)type: http",
            "\(deep)url: \"\(quotedURL)\"",
            "\(deep)path: ./providers/\(provider).yaml",
            "\(deep)interval: 3600",
            "\(deep)proxy: DIRECT",
        ]
    }

    private static func upsertDirectRule(_ lines: [String], host: String) -> [String] {
        let marker = "DOMAIN,\(host),DIRECT"
        var output: [String] = []
        var inRules = false
        var rulesIndent = 0
        var placed = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "rules:" {
                inRules = true
                rulesIndent = indent
                output.append(line)
                output.append("\(String(repeating: " ", count: indent + 2))- \(marker)")
                placed = true
                continue
            }
            if inRules && !trimmed.isEmpty && !trimmed.hasPrefix("#") && indent <= rulesIndent && !trimmed.hasPrefix("-") {
                inRules = false
            }
            if inRules && trimmed.replacingOccurrences(of: " ", with: "").contains(marker) {
                continue
            }
            output.append(line)
        }
        if !placed {
            if output.last?.isEmpty == false { output.append("") }
            output.append("rules:")
            output.append("  - \(marker)")
        }
        return output
    }
}

public final class DirectSubscriptionFetcher: SubscriptionFetching {
    public init() {}

    public func fetch(url: String) -> SubscriptionFetch {
        guard let target = URL(string: url), target.host != nil, target.scheme == "https" || target.scheme == "http" else {
            return SubscriptionFetch(status: 0, body: "", userInfo: "", error: "订阅需要是 http 或 https 链接")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        config.connectionProxyDictionary = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "SOCKSEnable": 0,
        ]
        let session = URLSession(configuration: config)
        var request = URLRequest(url: target)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        let semaphore = DispatchSemaphore(value: 0)
        let box = FetchBox()
        session.dataTask(with: request) { data, response, error in
            if let error {
                box.finish(status: 0, body: "", userInfo: "", error: error.localizedDescription)
            } else if let http = response as? HTTPURLResponse {
                let info = http.value(forHTTPHeaderField: "subscription-userinfo") ?? ""
                if (200...299).contains(http.statusCode) {
                    box.finish(status: http.statusCode, body: String(data: data ?? Data(), encoding: .utf8) ?? "", userInfo: info, error: nil)
                } else {
                    box.finish(status: http.statusCode, body: "", userInfo: info, error: "订阅服务器 HTTP \(http.statusCode)")
                }
            } else {
                box.finish(status: 0, body: "", userInfo: "", error: "订阅没有响应")
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 16)
        var saved = box.snapshot()
        if saved.status == 0 && saved.error == nil { saved.error = "订阅没有响应" }
        return SubscriptionFetch(status: saved.status, body: saved.body, userInfo: saved.userInfo, error: saved.error)
    }
}

private final class FetchBox {
    private let lock = NSLock()
    private var status = 0
    private var body = ""
    private var userInfo = ""
    private var error: String?

    func finish(status: Int, body: String, userInfo: String, error: String?) {
        lock.lock()
        self.status = status
        self.body = body
        self.userInfo = userInfo
        self.error = error
        lock.unlock()
    }

    func snapshot() -> (status: Int, body: String, userInfo: String, error: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (status, body, userInfo, error)
    }
}
