import Foundation

public struct LineStatus: Codable, Equatable {
    public var id: String
    public var label: String
    public var port: Int
    public var apiPort: Int?
    public var active: Bool
    public var latencyMs: Int?
    public var reachable: Bool?
    public var probedAt: Date?
    public var enabled: Bool
    public var proxyProtocol: String
    public var order: Int
    public var mode: String
    public var scriptPath: String
    public var running: Bool?
    public var scriptOK: Bool
    public var scriptError: String
    public var score: Int?
    public var band: String
    public var averageLatencyMs: Int?
    public var paused: Bool
    public var pauseReason: String
    public var tunOn: Bool
    public var tunDetail: String
    public var runState: String
    /// One line per checked site: name, up or down, HTTP status, latency. Empty until a check is stored.
    public var siteBrief: String
    public var nodes: [LineNodeChoice]
    /// The node the client says it is using. Empty when that name was not read.
    public var nodeName: String
    /// Last manual download measurement. Nil until 测速 has a result.
    public var downloadBytesPerSecond: Double?

    public init(
        id: String,
        label: String,
        port: Int,
        apiPort: Int?,
        active: Bool,
        latencyMs: Int?,
        reachable: Bool?,
        probedAt: Date?,
        enabled: Bool = true,
        proxyProtocol: String = "http",
        order: Int = 0,
        mode: String = "vpn_ctl",
        scriptPath: String = "",
        running: Bool? = nil,
        scriptOK: Bool = true,
        scriptError: String = "",
        score: Int? = nil,
        band: String = "",
        averageLatencyMs: Int? = nil,
        paused: Bool = false,
        pauseReason: String = "",
        tunOn: Bool = false,
        tunDetail: String = "",
        runState: String = "",
        siteBrief: String = "",
        nodes: [LineNodeChoice] = [],
        nodeName: String = "",
        downloadBytesPerSecond: Double? = nil
    ) {
        self.id = id
        self.label = label
        self.port = port
        self.apiPort = apiPort
        self.active = active
        self.latencyMs = latencyMs
        self.reachable = reachable
        self.probedAt = probedAt
        self.enabled = enabled
        self.proxyProtocol = proxyProtocol
        self.order = order
        self.mode = mode
        self.scriptPath = scriptPath
        self.running = running
        self.scriptOK = scriptOK
        self.scriptError = scriptError
        self.score = score
        self.band = band
        self.averageLatencyMs = averageLatencyMs
        self.paused = paused
        self.pauseReason = pauseReason
        self.tunOn = tunOn
        self.tunDetail = tunDetail
        self.runState = runState
        self.siteBrief = siteBrief
        self.nodes = nodes
        self.nodeName = nodeName
        self.downloadBytesPerSecond = downloadBytesPerSecond
    }
}

public struct LineNodeChoice: Codable, Equatable {
    public var group: String
    public var name: String

    public init(group: String, name: String) {
        self.group = group
        self.name = name
    }
}

public struct AppSnapshot: Codable, Equatable {
    public var ok: Bool
    public var title: String
    public var active: String
    public var activeLabel: String
    public var healthy: Bool
    public var proxy: String
    public var busy: Bool
    public var autoSwitch: Bool
    public var autoTun: Bool
    public var autoManage: Bool
    public var apiEnabled: Bool
    public var apiPort: Int
    public var apiMessage: String
    public var hotkeyEnabled: Bool
    public var launchAtLogin: Bool
    public var externalAIEnabled: Bool
    public var externalAIEndpoint: String
    public var cooldownRemainingSeconds: Int
    public var consecutiveDown: Int
    public var detectIntervalSeconds: Double
    public var lines: [LineStatus]
    public var lastOutput: String
    public var autoExplanation: String
    public var detail: String
    public var version: String
    public var build: String
}

public struct SwitchAttempt: Codable, Equatable {
    public var ok: Bool
    public var error: String?
    public var message: String
    public var retryAfterSeconds: Int?
    public var log: SwitchLogEntry?
    public var status: AppSnapshot
}

public struct MetricsDump: Codable, Equatable {
    public var ok: Bool
    public var probes: [ProbeSample]
    public var detects: [DetectRecord]
    public var switches: [SwitchLogEntry]
}

public struct AnalyzeEnvelope: Codable, Equatable {
    public var ok: Bool
    public var report: AnalysisReport
}

public struct SecretStatusEnvelope: Codable, Equatable {
    public var ok: Bool
    public var items: [SecretPresence]
}

public struct SharedSubscriptionEnvelope: Codable, Equatable {
    public var ok: Bool
    public var items: [SharedSubscriptionPublic]
    public var message: String
}

public struct ImportPreviewEnvelope: Codable, Equatable {
    public var ok: Bool
    public var preview: ImportPreview?
    public var message: String
}

public struct ModeEnvelope: Codable, Equatable {
    public var ok: Bool
    public var mode: String
    public var title: String
}

public struct SnoozeEnvelope: Codable, Equatable {
    public var ok: Bool
    public var active: Bool
    public var remainingSeconds: Int
    public var switchedAway: Bool
    public var message: String
}

public struct PlainMessage: Codable, Equatable {
    public var ok: Bool
    public var message: String
}

public struct ClientListEnvelope: Codable, Equatable {
    public var ok: Bool
    public var clients: [ClientSpec]
}

public struct DetectOneEnvelope: Codable, Equatable {
    public var ok: Bool
    public var line: LineStatus?
    public var message: String
}

public struct LogEnvelope: Codable, Equatable {
    public var ok: Bool
    public var logs: [SwitchLogEntry]
    public var text: String
}

public struct AppEvent: Equatable {
    public var title: String
    public var body: String
    public var key: String

    public init(title: String, body: String, key: String) {
        self.title = title
        self.body = body
        self.key = key
    }
}

public enum APIRouter {
    public static func response(to request: HTTPRequest, engine: Engine, token: String) -> HTTPResponse {
        let presented = bearer(request.headers["authorization"])
        guard let presented, TokenStore.equals(presented, token) else {
            return .message(401, error: "unauthorized", message: "需要本机令牌")
        }
        let source = externalSource(request.headers["x-huanxian-source"])
        switch (request.method, request.path) {
        case ("GET", "/v1/status"):
            return .json(200, engine.snapshot())
        case ("GET", "/v1/monitor"):
            guard engine.allowMonitorRead(now: Date()) else {
                return .message(429, error: "rate_limited", message: "监控查询过于频繁")
            }
            return .json(200, engine.monitorStatus())
        case ("GET", "/v1/monitor/log"):
            guard engine.allowMonitorRead(now: Date()) else {
                return .message(429, error: "rate_limited", message: "监控查询过于频繁")
            }
            let limit: Int
            if let raw = request.query["limit"] {
                guard let parsed = Int(raw), (1...MonitorBoard.pageLimit).contains(parsed) else {
                    return .message(400, error: "bad_request", message: "limit 需要是 1 到 \(MonitorBoard.pageLimit)")
                }
                limit = parsed
            } else {
                limit = 20
            }
            let before: Date?
            if let raw = request.query["before"] {
                guard let date = ISO8601DateFormatter().date(from: raw) else {
                    return .message(400, error: "bad_request", message: "before 需要是 ISO8601 时间")
                }
                before = date
            } else {
                before = nil
            }
            return .json(200, engine.monitorPage(limit: limit, before: before))
        case ("POST", "/v1/speedtest"):
            return .json(200, engine.speedtest().0)
        case ("POST", "/v1/switch"):
            guard let client = jsonString(request.body, key: "client") else {
                return .message(400, error: "bad_request", message: "需要 client")
            }
            return .json(200, engine.switchLine(client, source: source, reason: nil))
        case ("GET", "/v1/logs"):
            let limit = Int(request.query["limit"] ?? "") ?? 100
            let logs = engine.recentLogs(limit: limit)
            return .json(200, LogEnvelope(ok: true, logs: logs, text: LogText.render(logs)))
        case ("POST", "/v1/check"):
            return .json(200, engine.checkNow())
        case ("POST", "/v1/unpause"):
            guard let client = jsonString(request.body, key: "client") else {
                return .message(400, error: "bad_request", message: "需要 client")
            }
            engine.unpause(clientID: client)
            return .json(200, engine.snapshot())
        case ("POST", "/v1/pin"):
            if jsonBool(request.body, key: "enabled") == false {
                engine.pin(clientID: nil)
            } else if let client = jsonString(request.body, key: "client") {
                engine.pin(clientID: client)
            } else {
                return .message(400, error: "bad_request", message: "需要 client 或 enabled=false")
            }
            return .json(200, engine.snapshot())
        case ("GET", "/v1/mode"):
            return .json(200, ModeEnvelope(ok: true, mode: engine.switchMode().rawValue, title: engine.switchMode().title))
        case ("POST", "/v1/mode"):
            guard let raw = jsonString(request.body, key: "mode"), let mode = SwitchMode(rawValue: raw) else {
                return .message(400, error: "bad_request", message: "mode 需要是 steady、standard、fast 或 smart")
            }
            _ = engine.setSwitchMode(mode)
            return .json(200, ModeEnvelope(ok: true, mode: mode.rawValue, title: mode.title))
        case ("GET", "/v1/shadowrocket/snooze"):
            let state = engine.snoozeStatus()
            return .json(200, SnoozeEnvelope(ok: true, active: state.active, remainingSeconds: state.remainingSeconds(now: Date()), switchedAway: state.switchedAway, message: ""))
        case ("POST", "/v1/shadowrocket/snooze"):
            guard let minutes = jsonInt(request.body, key: "minutes") else {
                return .message(400, error: "bad_request", message: "需要 minutes")
            }
            let message = engine.startSnooze(minutes: minutes)
            let state = engine.snoozeStatus()
            return .json(message.contains("禁止") ? 403 : 200, SnoozeEnvelope(ok: state.active, active: state.active, remainingSeconds: state.remainingSeconds(now: Date()), switchedAway: state.switchedAway, message: message))
        case ("POST", "/v1/shadowrocket/snooze/cancel"):
            let message = engine.cancelSnooze()
            let state = engine.snoozeStatus()
            return .json(message.contains("禁止") ? 403 : 200, SnoozeEnvelope(ok: !message.contains("禁止"), active: state.active, remainingSeconds: state.remainingSeconds(now: Date()), switchedAway: state.switchedAway, message: message))
        case ("POST", "/v1/auto"):
            guard let enabled = jsonBool(request.body, key: "enabled") else {
                return .message(400, error: "bad_request", message: "需要 enabled")
            }
            return .json(200, engine.setAuto(enabled))
        case ("GET", "/v1/analyze"):
            return .json(200, AnalyzeEnvelope(ok: true, report: engine.analyze()))
        case ("GET", "/v1/metrics"):
            let limit = Int(request.query["limit"] ?? "") ?? 200
            return .json(200, engine.metrics(limit: limit))
        case ("GET", "/v1/secrets"):
            return .json(200, SecretStatusEnvelope(ok: true, items: engine.secretPresence()))
        case ("GET", "/v1/subscriptions"):
            return .json(200, SharedSubscriptionEnvelope(ok: true, items: engine.sharedSubscriptions(), message: ""))
        case ("POST", "/v1/subscriptions"):
            let clients = jsonStringArray(request.body, key: "clients") ?? []
            if let error = engine.saveSharedSubscription(
                id: jsonString(request.body, key: "id"),
                label: jsonString(request.body, key: "label") ?? "",
                url: jsonString(request.body, key: "url") ?? "",
                clients: clients
            ) {
                return .message(400, error: "bad_request", message: error)
            }
            return .json(200, SharedSubscriptionEnvelope(ok: true, items: engine.sharedSubscriptions(), message: "已写入钥匙串"))
        case ("POST", "/v1/subscriptions/delete"):
            guard let id = jsonString(request.body, key: "id") else {
                return .message(400, error: "bad_request", message: "需要 id")
            }
            if let error = engine.deleteSharedSubscription(id: id) {
                return .message(400, error: "bad_request", message: error)
            }
            return .json(200, SharedSubscriptionEnvelope(ok: true, items: engine.sharedSubscriptions(), message: "已删除"))
        case ("POST", "/v1/subscriptions/inspect"):
            guard let id = jsonString(request.body, key: "id") else {
                return .message(400, error: "bad_request", message: "需要 id")
            }
            return .json(200, SharedSubscriptionEnvelope(ok: true, items: engine.sharedSubscriptions(), message: engine.inspectSharedSubscription(id: id)))
        case ("POST", "/v1/subscriptions/import"):
            guard let id = jsonString(request.body, key: "id") else {
                return .message(400, error: "bad_request", message: "需要 id")
            }
            guard jsonBool(request.body, key: "confirm") == true else {
                guard let preview = engine.previewSharedImport(id: id) else {
                    return .message(400, error: "bad_request", message: "没有这条订阅")
                }
                return .json(200, ImportPreviewEnvelope(ok: true, preview: preview, message: "确认后才会写入或打开客户端"))
            }
            return .json(200, SharedSubscriptionEnvelope(ok: true, items: engine.sharedSubscriptions(), message: engine.confirmSharedImport(id: id, home: NSHomeDirectory())))
        case ("GET", "/v1/tun"):
            return .json(200, PlainMessage(ok: true, message: engine.tunStatus(clientID: request.query["client"])))
        case ("POST", "/v1/tun"):
            guard let client = jsonString(request.body, key: "client"),
                  let enabled = jsonBool(request.body, key: "enabled") else {
                return .message(400, error: "bad_request", message: "需要 client 和 enabled")
            }
            let message = engine.setTun(clientID: client, enabled: enabled)
            let ok = message != "禁止切换" && !message.hasPrefix("未知")
            return .json(200, PlainMessage(ok: ok, message: message))
        case ("POST", "/v1/tun/auto"):
            guard let enabled = jsonBool(request.body, key: "enabled") else {
                return .message(400, error: "bad_request", message: "需要 enabled")
            }
            return .json(200, PlainMessage(ok: true, message: engine.setAutoTun(enabled)))
        case ("POST", "/v1/secrets/refresh"):
            return .json(200, PlainMessage(ok: true, message: engine.refreshSavedSubscriptions()))
        case ("POST", "/v1/secrets/relogin"):
            let client = jsonString(request.body, key: "client") ?? "jilianyun"
            return .json(200, PlainMessage(ok: true, message: engine.relogin(client)))
        case ("GET", "/v1/clients"):
            return .json(200, ClientListEnvelope(ok: true, clients: engine.currentClients()))
        case ("POST", "/v1/detect"):
            guard let id = jsonString(request.body, key: "id") else {
                return .message(400, error: "bad_request", message: "需要 id")
            }
            guard let line = engine.testDetect(id) else {
                return .message(200, error: "unknown_client", message: "线路列表里没有 \(id)")
            }
            let snap = engine.snapshot().lines.first { $0.id == id }
            return .json(200, DetectOneEnvelope(ok: line.ok, line: snap, message: line.error ?? line.output))
        default:
            return .message(404, error: "not_found", message: "未知路径")
        }
    }

    static func bearer(_ header: String?) -> String? {
        guard let header else { return nil }
        let parts = header.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return String(parts[1])
    }

    static func externalSource(_ header: String?) -> SwitchOrigin {
        if header?.lowercased() == "cli" { return .cli }
        return .api
    }

    private static func jsonObject(_ body: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }

    private static func jsonString(_ body: Data, key: String) -> String? {
        jsonObject(body)?[key] as? String
    }

    private static func jsonBool(_ body: Data, key: String) -> Bool? {
        jsonObject(body)?[key] as? Bool
    }

    private static func jsonInt(_ body: Data, key: String) -> Int? {
        if let value = jsonObject(body)?[key] as? Int { return value }
        if let value = jsonObject(body)?[key] as? Double { return Int(value) }
        return nil
    }

    private static func jsonStringArray(_ body: Data, key: String) -> [String]? {
        jsonObject(body)?[key] as? [String]
    }
}
