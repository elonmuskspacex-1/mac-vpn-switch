import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct URLCheckPreset: Equatable {
    public var id: String
    public var title: String
    public var url: String

    public init(id: String, title: String, url: String) {
        self.id = id
        self.title = title
        self.url = url
    }
}

public struct URLCheckCustom: Codable, Equatable {
    public var id: String
    public var url: String
    public var on: Bool

    public init(id: String, url: String, on: Bool) {
        self.id = id
        self.url = url
        self.on = on
    }
}

public struct URLCheckBoard: Codable, Equatable {
    public var presetOn: [String: Bool]
    public var custom: [URLCheckCustom]
    /// Missing means checked. False means the user turned that line off.
    public var lineOn: [String: Bool]

    public init(presetOn: [String: Bool], custom: [URLCheckCustom], lineOn: [String: Bool] = [:]) {
        self.presetOn = presetOn
        self.custom = custom
        self.lineOn = lineOn
    }

    public static var standard: URLCheckBoard {
        var presetOn: [String: Bool] = [:]
        for preset in URLCheckCatalog.presets {
            presetOn[preset.id] = preset.id != "telegram-site"
        }
        return URLCheckBoard(presetOn: presetOn, custom: [], lineOn: [:])
    }

    public static func load(from url: URL) -> URLCheckBoard {
        guard let data = try? Data(contentsOf: url),
              let board = try? JSONCoders.decoder().decode(URLCheckBoard.self, from: data) else {
            return .standard
        }
        return board
    }

    public func save(to url: URL) {
        guard let data = try? JSONCoders.encoder().encode(self) else { return }
        FileStore.write(data, to: url, mode: 0o600)
    }
}

public enum URLCheckCatalog {
    public static let presets: [URLCheckPreset] = [
        URLCheckPreset(id: "google", title: "Google", url: "https://www.google.com/generate_204"),
        URLCheckPreset(id: "youtube", title: "YouTube", url: "https://www.youtube.com/generate_204"),
        URLCheckPreset(id: "github", title: "GitHub", url: "https://github.com"),
        URLCheckPreset(id: "telegram-site", title: "Telegram 官网", url: "https://telegram.org"),
        URLCheckPreset(id: "telegram-web", title: "Telegram 网页版", url: "https://web.telegram.org"),
    ]

    public static let notice = "一次性检测，不计入自动换线，也不会改系统代理或启动客户端。只走所选线路当前正在监听的本地代理；代理没在听就直接说明，不会改走直连。不会登录，也不读取网站账号。HTTPS 网页能打开，不能证明 Telegram 客户端的 MTProto 可用。"

    public static let maxCustom = 20
    public static let maxURLs = 12
    public static let maxLines = 8
    public static let maxHits = 40
    public static let timeout: TimeInterval = 8
    public static let concurrency = 3

    public static func selectedItems(_ board: URLCheckBoard) -> [URLCheckItem] {
        var items: [URLCheckItem] = []
        for preset in presets where board.presetOn[preset.id] == true {
            items.append(URLCheckItem(title: preset.title, url: preset.url))
        }
        for custom in board.custom where custom.on {
            items.append(URLCheckItem(title: custom.url, url: custom.url))
        }
        return items
    }
}

public struct URLCheckItem: Equatable {
    public var title: String
    public var url: String

    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }
}

public struct URLCheckLine: Equatable {
    public var id: String
    public var label: String
    public var port: Int
    public var kind: ProxyProtocol
    public var listening: Bool

    public init(id: String, label: String, port: Int, kind: ProxyProtocol, listening: Bool) {
        self.id = id
        self.label = label
        self.port = port
        self.kind = kind
        self.listening = listening
    }
}

public enum URLCheckTone: String, Codable, Equatable {
    case up
    case redirect
    case responded
    case down
    case timeout
    case tls
    case noProxy
    case cancelled
}

public struct URLCheckHit: Codable, Equatable {
    public var lineID: String
    public var lineLabel: String
    public var title: String
    public var url: String
    public var tone: URLCheckTone
    public var status: Int?
    public var milliseconds: Int?
    public var at: Date
    public var detail: String

    public init(lineID: String, lineLabel: String, title: String, url: String, tone: URLCheckTone, status: Int?, milliseconds: Int?, at: Date, detail: String) {
        self.lineID = lineID
        self.lineLabel = lineLabel
        self.title = title
        self.url = url
        self.tone = tone
        self.status = status
        self.milliseconds = milliseconds
        self.at = at
        self.detail = detail
    }

    public var summary: String {
        let clock = URLCheckText.clock(at)
        let http = status.map { "HTTP \($0)" } ?? "无 HTTP"
        let cost = milliseconds.map { "\($0) ms" } ?? "—"
        return "\(lineLabel) · \(title) · \(URLCheckText.title(tone)) · \(http) · \(cost) · \(clock) · \(detail)"
    }
}

public struct URLCheckReport: Codable, Equatable {
    public var started: Date
    public var finished: Date
    public var cancelled: Bool
    public var note: String
    public var hits: [URLCheckHit]

    public init(started: Date, finished: Date, cancelled: Bool, note: String, hits: [URLCheckHit]) {
        self.started = started
        self.finished = finished
        self.cancelled = cancelled
        self.note = note
        self.hits = hits
    }

    public var text: String {
        var lines = hits.map(\.summary)
        let seconds = String(format: "%.1f", finished.timeIntervalSince(started))
        lines.append("总耗时 \(seconds) 秒 · 检测时间 \(URLCheckText.clock(finished))")
        if !note.isEmpty { lines.append(note) }
        return lines.joined(separator: "\n")
    }

    public static func load(from url: URL) -> URLCheckReport? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoders.decoder().decode(URLCheckReport.self, from: data)
    }

    public func save(to url: URL) {
        var copy = self
        if copy.hits.count > URLCheckCatalog.maxHits {
            copy.hits = Array(copy.hits.prefix(URLCheckCatalog.maxHits))
        }
        guard let data = try? JSONCoders.encoder().encode(copy) else { return }
        FileStore.write(data, to: url, mode: 0o600)
    }
}

public enum URLCheckAddress {
    private static let sensitive: Set<String> = [
        "token", "key", "secret", "password", "passwd", "pwd", "access_token", "auth",
        "signature", "sig", "credential", "session", "apikey", "api_key",
    ]

    public static func normalize(_ raw: String) -> (url: String?, message: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (nil, "请输入网址") }
        if trimmed.count > 300 { return (nil, "网址太长，没有保存") }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (nil, "只接受 http 或 https 网址")
        }
        if components.user != nil || components.password != nil {
            return (nil, "网址里不能带账号或密码，没有保存")
        }
        guard let host = components.host?.lowercased(), !host.isEmpty, !host.contains(" ") else {
            return (nil, "网址缺少主机名")
        }
        if let items = components.queryItems {
            for item in items where sensitive.contains(item.name.lowercased()) {
                return (nil, "查询参数里有敏感字段，没有保存")
            }
        }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = components.port
        clean.path = components.path
        clean.queryItems = components.queryItems
        clean.fragment = nil
        guard var text = clean.string, text.count <= 300 else { return (nil, "网址无效") }
        if text.hasSuffix("?") { text.removeLast() }
        return (text, "")
    }

    public static func add(_ raw: String, to board: URLCheckBoard) -> (board: URLCheckBoard?, message: String) {
        if board.custom.count >= URLCheckCatalog.maxCustom {
            return (nil, "自定义网址已有 \(URLCheckCatalog.maxCustom) 条")
        }
        let normalized = normalize(raw)
        guard let url = normalized.url else { return (nil, normalized.message) }
        if board.custom.contains(where: { $0.url == url }) || URLCheckCatalog.presets.contains(where: { $0.url == url }) {
            return (nil, "这个网址已经在列表里")
        }
        var copy = board
        copy.custom.append(URLCheckCustom(id: UUID().uuidString, url: url, on: true))
        return (copy, "")
    }
}

public enum URLCheckText {
    public static func title(_ tone: URLCheckTone) -> String {
        switch tone {
        case .up: return "通"
        case .redirect: return "可达（重定向）"
        case .responded: return "收到响应"
        case .down: return "不通"
        case .timeout: return "超时"
        case .tls: return "TLS 错误"
        case .noProxy: return "代理未就绪"
        case .cancelled: return "已取消"
        }
    }

    public static func explain(status: Int?, failure: URLCheckFailure?) -> (tone: URLCheckTone, detail: String) {
        if let failure {
            switch failure {
            case .cancelled: return (.cancelled, "已取消，没有继续下载")
            case .timeout: return (.timeout, "超时，没有收到 HTTP 响应")
            case .tls(let message): return (.tls, message)
            case .down(let message):
                if let status { return statusDetail(status) }
                return (.down, message)
            }
        }
        guard let status else { return (.down, "没有 HTTP 响应") }
        return statusDetail(status)
    }

    public static func redact(_ text: String) -> String {
        var output = ""
        var skippingUser = false
        var skippingQuery = false
        for character in text {
            if skippingQuery {
                if character.isWhitespace { skippingQuery = false; output.append(character) }
                continue
            }
            if character == "?" {
                skippingQuery = true
                continue
            }
            if character == "@" { skippingUser = false; output = ""; continue }
            if skippingUser { continue }
            output.append(character)
            if character == ":" { skippingUser = output.hasSuffix("://") ? false : true }
        }
        if output.count > 180 { return String(output.prefix(180)) }
        return output
    }

    public static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func statusDetail(_ status: Int) -> (URLCheckTone, String) {
        if (200...299).contains(status) { return (.up, "收到 HTTP \(status)") }
        if (300...399).contains(status) { return (.redirect, "收到 HTTP \(status)，这是重定向，不算失败") }
        if (400...499).contains(status) { return (.responded, "收到 HTTP \(status)。站点拒绝了这次访问，不能据此说线路不通") }
        if (500...599).contains(status) { return (.responded, "收到 HTTP \(status)。站点自己报错，不能据此说线路不通") }
        return (.down, "收到 HTTP \(status)")
    }
}

public struct ProxyRoute: Equatable {
    public var kind: ProxyProtocol
    public var host: String
    public var port: Int
    public var httpOn: Bool
    public var httpsOn: Bool
    public var socksOn: Bool

    public var allowsDirect: Bool {
        let loopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        guard loopback, (1...65535).contains(port) else { return true }
        switch kind {
        case .http:
            return !(httpOn && httpsOn) || socksOn
        case .socks:
            return !socksOn || httpOn || httpsOn
        }
    }

    public var dictionary: [String: Any] {
        switch kind {
        case .http:
            return [
                "HTTPEnable": 1,
                "HTTPProxy": host,
                "HTTPPort": port,
                "HTTPSEnable": 1,
                "HTTPSProxy": host,
                "HTTPSPort": port,
            ]
        case .socks:
            return [
                "SOCKSEnable": 1,
                "SOCKSProxy": host,
                "SOCKSPort": port,
            ]
        }
    }

    public static func make(port: Int, kind: ProxyProtocol) -> ProxyRoute? {
        guard (1...65535).contains(port) else { return nil }
        switch kind {
        case .http:
            return ProxyRoute(kind: .http, host: "127.0.0.1", port: port, httpOn: true, httpsOn: true, socksOn: false)
        case .socks:
            return ProxyRoute(kind: .socks, host: "127.0.0.1", port: port, httpOn: false, httpsOn: false, socksOn: true)
        }
    }
}

public enum URLCheckFailure: Equatable {
    case timeout
    case tls(String)
    case down(String)
    case cancelled
}

public struct URLFetchResult: Equatable {
    public var status: Int?
    public var milliseconds: Int
    public var failure: URLCheckFailure?

    public init(status: Int?, milliseconds: Int, failure: URLCheckFailure?) {
        self.status = status
        self.milliseconds = milliseconds
        self.failure = failure
    }
}

public protocol URLFetching: AnyObject {
    func fetch(url: String, port: Int, kind: ProxyProtocol, timeout: TimeInterval, cancel: URLCheckCancel) -> URLFetchResult
}

public final class URLCheckCancel {
    private let lock = NSLock()
    private var flag = false

    public init() {}

    public func cancel() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

public enum URLCheckRunner {
    public static func run(
        lines: [URLCheckLine],
        items: [URLCheckItem],
        fetch: URLFetching,
        timeout: TimeInterval = URLCheckCatalog.timeout,
        now: Date = Date(),
        cancel: URLCheckCancel = URLCheckCancel()
    ) -> URLCheckReport {
        let started = now
        if items.isEmpty || lines.isEmpty {
            return URLCheckReport(started: started, finished: started, cancelled: false, note: "先勾选至少一个网址和一条线路", hits: [])
        }
        if items.count > URLCheckCatalog.maxURLs || lines.count > URLCheckCatalog.maxLines {
            return URLCheckReport(
                started: started,
                finished: started,
                cancelled: false,
                note: "一次最多 \(URLCheckCatalog.maxURLs) 个网址、\(URLCheckCatalog.maxLines) 条线路",
                hits: []
            )
        }
        var jobs: [(URLCheckLine, URLCheckItem)] = []
        for line in lines {
            for item in items { jobs.append((line, item)) }
        }
        let bag = HitBag()
        let slots = DispatchSemaphore(value: URLCheckCatalog.concurrency)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "huanxian.urlcheck", attributes: .concurrent)
        for job in jobs {
            if cancel.isCancelled { break }
            slots.wait()
            if cancel.isCancelled {
                slots.signal()
                break
            }
            group.enter()
            queue.async {
                defer {
                    slots.signal()
                    group.leave()
                }
                let hit = probe(line: job.0, item: job.1, fetch: fetch, timeout: timeout, cancel: cancel)
                bag.add(hit)
            }
        }
        group.wait()
        let finished = Date()
        var hits = bag.items
        if hits.count > URLCheckCatalog.maxHits { hits = Array(hits.prefix(URLCheckCatalog.maxHits)) }
        hits.sort { lhs, rhs in
            if lhs.lineLabel != rhs.lineLabel { return lhs.lineLabel < rhs.lineLabel }
            return lhs.title < rhs.title
        }
        return URLCheckReport(started: started, finished: finished, cancelled: cancel.isCancelled, note: "", hits: hits)
    }

    private static func probe(line: URLCheckLine, item: URLCheckItem, fetch: URLFetching, timeout: TimeInterval, cancel: URLCheckCancel) -> URLCheckHit {
        let at = Date()
        if cancel.isCancelled {
            return URLCheckHit(lineID: line.id, lineLabel: line.label, title: item.title, url: item.url, tone: .cancelled, status: nil, milliseconds: nil, at: at, detail: "已取消")
        }
        if !line.listening || line.port <= 0 {
            let seen = line.port > 0 ? "发现端口 \(line.port)，但现在没有在监听" : "没有发现正在监听的代理端口"
            return URLCheckHit(
                lineID: line.id,
                lineLabel: line.label,
                title: item.title,
                url: item.url,
                tone: .noProxy,
                status: nil,
                milliseconds: nil,
                at: at,
                detail: "\(line.label)\(seen)。没有发起连接，也没有改系统代理。"
            )
        }
        let result = fetch.fetch(url: item.url, port: line.port, kind: line.kind, timeout: timeout, cancel: cancel)
        let explained = URLCheckText.explain(status: result.status, failure: result.failure)
        return URLCheckHit(
            lineID: line.id,
            lineLabel: line.label,
            title: item.title,
            url: item.url,
            tone: explained.tone,
            status: result.status,
            milliseconds: result.milliseconds,
            at: at,
            detail: URLCheckText.redact(explained.detail)
        )
    }
}

private final class HitBag {
    private let lock = NSLock()
    private var storage: [URLCheckHit] = []

    func add(_ hit: URLCheckHit) {
        lock.lock()
        storage.append(hit)
        lock.unlock()
    }

    var items: [URLCheckHit] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

public final class ProxyURLFetcher: URLFetching {
    public init() {}

    public func fetch(url: String, port: Int, kind: ProxyProtocol, timeout: TimeInterval, cancel: URLCheckCancel) -> URLFetchResult {
        let started = Date()
        guard let route = ProxyRoute.make(port: port, kind: kind), !route.allowsDirect else {
            return URLFetchResult(status: nil, milliseconds: 0, failure: .down("没有可用的本地代理，已拒绝直连"))
        }
        guard let target = URL(string: url), target.host != nil else {
            return URLFetchResult(status: nil, milliseconds: 0, failure: .down("网址无效"))
        }
        let state = FetchState()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 1
        config.connectionProxyDictionary = route.dictionary
        let session = URLSession(configuration: config, delegate: state, delegateQueue: nil)
        var request = URLRequest(url: target)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        let task = session.dataTask(with: request)
        task.resume()
        while Date().timeIntervalSince(started) < timeout + 1 {
            if cancel.isCancelled {
                task.cancel()
                session.invalidateAndCancel()
                return URLFetchResult(status: nil, milliseconds: elapsed(started), failure: .cancelled)
            }
            if state.isFinished { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        session.invalidateAndCancel()
        let saved = state.snapshot()
        if saved.finished == false {
            return URLFetchResult(status: nil, milliseconds: elapsed(started), failure: .timeout)
        }
        return URLFetchResult(status: saved.status, milliseconds: elapsed(started), failure: saved.failure)
    }

    private func elapsed(_ started: Date) -> Int {
        Int(Date().timeIntervalSince(started) * 1000)
    }
}

/// One fetch owns this state. URL checks call the shared fetcher from several threads, so the fetcher itself keeps no request fields.
private final class FetchState: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var status: Int?
    private var failure: URLCheckFailure?
    private var finished = false

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func snapshot() -> (status: Int?, failure: URLCheckFailure?, finished: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (status, failure, finished)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode
        finished = true
        lock.unlock()
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {}

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        if status == nil, let error {
            failure = Self.failure(from: error)
        }
        finished = true
        lock.unlock()
    }

    private static func failure(from error: Error) -> URLCheckFailure {
        let code = (error as? URLError)?.code
        if code == .timedOut { return .timeout }
        if code == .cancelled { return .cancelled }
        if code == .secureConnectionFailed || code == .serverCertificateUntrusted || code == .serverCertificateHasBadDate || code == .serverCertificateNotYetValid || code == .clientCertificateRejected || code == .clientCertificateRequired {
            return .tls(URLCheckText.redact(error.localizedDescription))
        }
        return .down(URLCheckText.redact(error.localizedDescription))
    }
}
