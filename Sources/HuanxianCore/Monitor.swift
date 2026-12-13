import Foundation

public struct MonitorLine: Codable, Equatable {
    public var id: String
    public var label: String
    public var health: String
    public var up: Bool?
    public var checkedAt: Date?
    public var paused: Bool

    public init(id: String, label: String, health: String, up: Bool?, checkedAt: Date?, paused: Bool) {
        self.id = id
        self.label = label
        self.health = health
        self.up = up
        self.checkedAt = checkedAt
        self.paused = paused
    }
}

public struct MonitorAnomaly: Codable, Equatable {
    public var id: String
    public var message: String

    public init(id: String, message: String) {
        self.id = id
        self.message = message
    }
}

public struct MonitorStatus: Codable, Equatable {
    public var ok: Bool
    public var generatedAt: Date
    public var summary: String
    public var lines: [MonitorLine]
    public var anomalies: [MonitorAnomaly]
    public var notification: String
    public var aiCalled: Bool

    public init(ok: Bool, generatedAt: Date, summary: String, lines: [MonitorLine], anomalies: [MonitorAnomaly], notification: String, aiCalled: Bool) {
        self.ok = ok
        self.generatedAt = generatedAt
        self.summary = summary
        self.lines = lines
        self.anomalies = anomalies
        self.notification = notification
        self.aiCalled = aiCalled
    }
}

public struct MonitorRecord: Codable, Equatable {
    public var at: Date
    public var summary: String
    public var anomalyIDs: [String]

    public init(at: Date, summary: String, anomalyIDs: [String]) {
        self.at = at
        self.summary = summary
        self.anomalyIDs = anomalyIDs
    }
}

public struct MonitorPage: Codable, Equatable {
    public var ok: Bool
    public var records: [MonitorRecord]
    public var limit: Int

    public init(ok: Bool, records: [MonitorRecord], limit: Int) {
        self.ok = ok
        self.records = records
        self.limit = limit
    }
}

public enum MonitorBoard {
    public static let retain: TimeInterval = 24 * 60 * 60
    public static let maxRecords = 500
    public static let anomalyLimit = 20
    public static let pageLimit = 50
    public static let readLimit = 30
    public static let readWindow: TimeInterval = 10

    public static func make(lines: [LineStatus], checkedAt: [String: Date], now: Date, staleAfter: TimeInterval, notification: String) -> MonitorStatus {
        let rows = lines.sorted { $0.order < $1.order }.map { line -> MonitorLine in
            var row = classify(line, checkedAt: checkedAt[line.id], now: now, staleAfter: staleAfter)
            row.label = MonitorText.scrub(row.label)
            return row
        }
        let anomalies = Array(rows.compactMap { anomaly($0) }.prefix(anomalyLimit))
        var summary = sentence(rows)
        switch notification {
        case "denied":
            summary += "系统通知未授权，异常只记在本机。"
        case "granted":
            summary += "系统通知已授权。"
        default:
            summary += "系统通知权限尚未确认。"
        }
        return MonitorStatus(
            ok: true,
            generatedAt: now,
            summary: MonitorText.scrub(summary),
            lines: rows,
            anomalies: anomalies.map { MonitorAnomaly(id: $0.id, message: MonitorText.scrub($0.message)) },
            notification: notification,
            aiCalled: false
        )
    }

    public static func trim(_ records: [MonitorRecord], now: Date) -> [MonitorRecord] {
        let cutoff = now.addingTimeInterval(-retain)
        return Array(records.filter { $0.at >= cutoff }.suffix(maxRecords))
    }

    public static func page(_ records: [MonitorRecord], limit: Int, before: Date?) -> [MonitorRecord] {
        let capped = max(1, min(limit, pageLimit))
        let filtered = records.filter { record in
            guard let before else { return true }
            return record.at < before
        }
        return Array(filtered.suffix(capped))
    }

    private static func classify(_ line: LineStatus, checkedAt: Date?, now: Date, staleAfter: TimeInterval) -> MonitorLine {
        let stamp = [line.probedAt, checkedAt].compactMap { $0 }.max()
        let health: String
        let up: Bool?
        if stopped(line) {
            health = "offline"
            up = false
        } else if stamp == nil {
            health = "untested"
            up = nil
        } else if now.timeIntervalSince(stamp!) > staleAfter {
            health = "stale"
            up = nil
        } else if line.reachable == false {
            health = "offline"
            up = false
        } else if line.reachable == true || line.score != nil {
            let scoreUp = line.score.map { $0 >= 60 } ?? true
            health = "fresh"
            up = line.reachable != false && scoreUp
        } else {
            health = "untested"
            up = nil
        }
        return MonitorLine(id: line.id, label: line.label, health: health, up: up, checkedAt: stamp, paused: line.paused)
    }

    private static func stopped(_ line: LineStatus) -> Bool {
        if line.running == false { return true }
        return line.runState == "未运行" || line.runState.hasPrefix("主进程已退出")
    }

    private static func anomaly(_ line: MonitorLine) -> MonitorAnomaly? {
        switch line.health {
        case "offline":
            return MonitorAnomaly(id: "offline:\(line.id)", message: "\(line.label) 当前不在线")
        case "stale":
            return MonitorAnomaly(id: "stale:\(line.id)", message: "\(line.label) 的测量已过期")
        case "untested":
            return MonitorAnomaly(id: "untested:\(line.id)", message: "\(line.label) 还没有测过")
        case "fresh":
            if line.up == false {
                return MonitorAnomaly(id: "down:\(line.id)", message: "\(line.label) 这次测量没有通过")
            }
            return line.paused ? MonitorAnomaly(id: "paused:\(line.id)", message: "\(line.label) 已暂停") : nil
        default:
            return nil
        }
    }

    private static func sentence(_ lines: [MonitorLine]) -> String {
        if lines.isEmpty { return "没有配置线路。" }
        let offline = lines.filter { $0.health == "offline" }.count
        let stale = lines.filter { $0.health == "stale" }.count
        let untested = lines.filter { $0.health == "untested" }.count
        let down = lines.filter { $0.health == "fresh" && $0.up == false }.count
        return "在看 \(lines.count) 条。离线 \(offline)，过期 \(stale)，未测 \(untested)，这次没通过 \(down)。"
    }
}

public enum MonitorText {
    public static func scrub(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let value = String(word)
            let lower = value.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return "[链接已省略]" }
            if lower == "bearer" || lower.hasPrefix("bearer") { return "[令牌已省略]" }
            return value
        }.joined(separator: " ")
    }
}
