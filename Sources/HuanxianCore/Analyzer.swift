import Foundation

public struct DetectRecord: Codable, Equatable {
    public var at: Date
    public var active: String
    public var healthy: Bool

    public init(at: Date, active: String, healthy: Bool) {
        self.at = at
        self.active = active
        self.healthy = healthy
    }
}

public struct LineReport: Codable, Equatable {
    public var client: String
    public var label: String
    public var samples: Int
    public var availability: Double
    public var medianMs: Int?
    public var p95Ms: Int?
    public var jitterMs: Int?
    public var disconnects: Int

    public init(
        client: String,
        label: String,
        samples: Int,
        availability: Double,
        medianMs: Int?,
        p95Ms: Int?,
        jitterMs: Int?,
        disconnects: Int
    ) {
        self.client = client
        self.label = label
        self.samples = samples
        self.availability = availability
        self.medianMs = medianMs
        self.p95Ms = p95Ms
        self.jitterMs = jitterMs
        self.disconnects = disconnects
    }
}

public struct HourPick: Codable, Equatable {
    public var hour: Int
    public var client: String
    public var label: String
    public var availability: Double
    public var medianMs: Int?

    public init(hour: Int, client: String, label: String, availability: Double, medianMs: Int?) {
        self.hour = hour
        self.client = client
        self.label = label
        self.availability = availability
        self.medianMs = medianMs
    }
}

public struct Anomaly: Codable, Equatable {
    public var id: String
    public var client: String
    public var kind: String
    public var message: String

    public init(id: String, client: String, kind: String, message: String) {
        self.id = id
        self.client = client
        self.kind = kind
        self.message = message
    }
}

public struct AnalysisReport: Codable, Equatable {
    public var generatedAt: Date
    public var source: String
    public var lines: [LineReport]
    public var bestByHour: [HourPick]
    public var jittery: [String]
    public var recommended: String?
    public var recommendedLabel: String?
    public var reasons: [String]
    public var anomalies: [Anomaly]
    public var switchCount: Int

    public init(
        generatedAt: Date,
        source: String,
        lines: [LineReport],
        bestByHour: [HourPick],
        jittery: [String],
        recommended: String?,
        recommendedLabel: String?,
        reasons: [String],
        anomalies: [Anomaly],
        switchCount: Int
    ) {
        self.generatedAt = generatedAt
        self.source = source
        self.lines = lines
        self.bestByHour = bestByHour
        self.jittery = jittery
        self.recommended = recommended
        self.recommendedLabel = recommendedLabel
        self.reasons = reasons
        self.anomalies = anomalies
        self.switchCount = switchCount
    }
}

public struct SwitchLogEntry: Codable, Equatable {
    public var id: String
    public var at: Date
    public var source: String
    public var sourceLabel: String
    public var fromClient: String
    public var toClient: String
    public var reason: String
    public var ok: Bool
    public var exitCode: Int
    public var output: String

    public init(
        id: String,
        at: Date,
        source: String,
        sourceLabel: String,
        fromClient: String,
        toClient: String,
        reason: String,
        ok: Bool,
        exitCode: Int,
        output: String
    ) {
        self.id = id
        self.at = at
        self.source = source
        self.sourceLabel = sourceLabel
        self.fromClient = fromClient
        self.toClient = toClient
        self.reason = reason
        self.ok = ok
        self.exitCode = exitCode
        self.output = output
    }
}

enum AnalysisRules {
    static let window: TimeInterval = 7 * 24 * 3600
    static let minSamplesForJitter = 5
    static let jitterFlagMs = 150
    static let latencySpikeFloorMs = 250
    static let minHourSamples = 2
    static let recentWindow = 6
}

public enum Analyzer {
    public static func report(
        probes: [ProbeSample],
        detects: [DetectRecord],
        switches: [SwitchLogEntry],
        now: Date,
        calendar: Calendar = .current,
        clients: [ClientSpec] = ClientCatalog.defaults(vpnCtlPath: "")
    ) -> AnalysisReport {
        let useProbes = within(probes.map(\.at), now: now) ? probes.filter { now.timeIntervalSince($0.at) <= AnalysisRules.window } : probes
        let useDetects = within(detects.map(\.at), now: now) ? detects.filter { now.timeIntervalSince($0.at) <= AnalysisRules.window } : detects
        var lines: [LineReport] = []
        var jittery: [String] = []
        var anomalies: [Anomaly] = []
        let catalog = ClientCatalog.normalize(clients)
        for line in catalog {
            let samples = useProbes.filter { $0.client == line.id }
            let reached = samples.filter(\.reachable)
            let latencies = reached.compactMap(\.latencyMs).sorted()
            let availability = samples.isEmpty ? 0 : Double(reached.count) / Double(samples.count)
            let median = percentile(latencies, 0.5)
            let p95 = percentile(latencies, 0.95)
            let jitter = (median != nil && p95 != nil) ? max(0, p95! - median!) : nil
            let disconnects = disconnectCount(line.id, detects: useDetects)
            lines.append(LineReport(
                client: line.id,
                label: line.label,
                samples: samples.count,
                availability: availability,
                medianMs: median,
                p95Ms: p95,
                jitterMs: jitter,
                disconnects: disconnects
            ))
            if let jitter, samples.count >= AnalysisRules.minSamplesForJitter, jitter >= AnalysisRules.jitterFlagMs {
                jittery.append(line.id)
                anomalies.append(Anomaly(
                    id: "jitter:\(line.id)",
                    client: line.id,
                    kind: "jitter",
                    message: "\(line.label) 延迟抖动偏大（约 \(jitter) ms）。"
                ))
            }
            if let latest = samples.last, let latestMs = latest.latencyMs, latest.reachable,
               let median, samples.count >= AnalysisRules.minSamplesForJitter,
               latestMs >= max(AnalysisRules.latencySpikeFloorMs, median * 2) {
                anomalies.append(Anomaly(
                    id: "latency:\(line.id)",
                    client: line.id,
                    kind: "latency_spike",
                    message: "\(line.label) 最近延迟 \(latestMs) ms，高于平时的 \(median) ms。"
                ))
            }
            if samples.count >= 8 {
                let recent = samples.suffix(AnalysisRules.recentWindow)
                let recentOK = recent.filter(\.reachable).count
                let recentRate = Double(recentOK) / Double(recent.count)
                if availability >= 0.8 && recentRate < 0.5 {
                    anomalies.append(Anomaly(
                    id: "drop:\(line.id)",
                    client: line.id,
                        kind: "availability_drop",
                        message: "\(line.label) 最近几次测速失败变多。"
                    ))
                }
            }
        }
        if let last = useDetects.last, !last.healthy {
            let label = ClientCatalog.label(for: last.active, in: catalog)
            anomalies.append(Anomaly(
                id: "down:\(last.active)",
                client: last.active,
                kind: "disconnect",
                message: "当前线路\(label)处于断开状态。"
            ))
        }
        let hours = bestHours(probes: useProbes, calendar: calendar, clients: catalog)
        let recommended = choose(lines)
        var reasons: [String] = []
        if lines.allSatisfy({ $0.samples == 0 }) {
            reasons.append("还没有足够的测速记录。")
        } else if let recommended {
            if let row = lines.first(where: { $0.client == recommended }) {
                let rate = Int((row.availability * 100).rounded())
                let delay = row.medianMs.map { "\($0) ms" } ?? "无"
                let shake = row.jitterMs.map { "\($0) ms" } ?? "无"
                reasons.append("\(row.label) 可用率 \(rate)%，中位延迟 \(delay)，抖动 \(shake)，作为首选。")
            }
        } else {
            reasons.append("还没有测通的线路。")
        }
        for id in jittery {
            reasons.append("\(ClientCatalog.label(for: id, in: catalog)) 经常抖动。")
        }
        for hour in hours {
            reasons.append(String(format: "%02d 点 %@ 更稳。", hour.hour, hour.label))
        }
        if switches.isEmpty {
            reasons.append("还没有切换记录。")
        } else {
            reasons.append("近期切换 \(switches.count) 次。")
        }
        return AnalysisReport(
            generatedAt: now,
            source: "rules",
            lines: lines,
            bestByHour: hours,
            jittery: jittery,
            recommended: recommended,
            recommendedLabel: recommended.map { ClientCatalog.label(for: $0, in: catalog) },
            reasons: reasons,
            anomalies: anomalies,
            switchCount: switches.count
        )
    }

    static func percentile(_ sorted: [Int], _ p: Double) -> Int? {
        guard !sorted.isEmpty else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let rank = p * Double(sorted.count - 1)
        let low = Int(rank.rounded(.down))
        let high = Int(rank.rounded(.up))
        if low == high { return sorted[low] }
        let weight = rank - Double(low)
        return Int((Double(sorted[low]) * (1 - weight) + Double(sorted[high]) * weight).rounded())
    }

    private static func within(_ dates: [Date], now: Date) -> Bool {
        dates.contains { now.timeIntervalSince($0) <= AnalysisRules.window }
    }

    private static func disconnectCount(_ client: String, detects: [DetectRecord]) -> Int {
        var count = 0
        var wasUp = false
        for record in detects where record.active == client {
            if record.healthy {
                wasUp = true
            } else if wasUp {
                count += 1
                wasUp = false
            }
        }
        return count
    }

    private static func choose(_ lines: [LineReport]) -> String? {
        let ranked = lines.compactMap { line -> (LineReport, Double)? in
            guard line.samples > 0, line.availability > 0 else { return nil }
            var score = line.availability * 1000
            if let median = line.medianMs { score -= Double(median) }
            if let jitter = line.jitterMs { score -= Double(max(0, jitter - 80)) }
            if line.availability < 0.5 { score -= 500 }
            return (line, score)
        }
        return ranked.max { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.client > rhs.0.client
        }?.0.client
    }

    private static func bestHours(probes: [ProbeSample], calendar: Calendar, clients: [ClientSpec]) -> [HourPick] {
        var buckets: [Int: [ProbeSample]] = [:]
        for sample in probes {
            let hour = calendar.component(.hour, from: sample.at)
            buckets[hour, default: []].append(sample)
        }
        var picks: [HourPick] = []
        for hour in buckets.keys.sorted() {
            let samples = buckets[hour] ?? []
            var best: (String, Double, Double, Int?)?
            for line in clients where line.enabled {
                let rows = samples.filter { $0.client == line.id }
                guard rows.count >= AnalysisRules.minHourSamples else { continue }
                let ok = rows.filter(\.reachable)
                let availability = Double(ok.count) / Double(rows.count)
                let median = percentile(ok.compactMap(\.latencyMs).sorted(), 0.5)
                var score = availability * 1000
                if let median { score -= Double(median) }
                if best == nil || score > best!.1 {
                    best = (line.id, score, availability, median)
                }
            }
            if let best {
                picks.append(HourPick(
                    hour: hour,
                    client: best.0,
                    label: ClientCatalog.label(for: best.0, in: clients),
                    availability: best.2,
                    medianMs: best.3
                ))
            }
        }
        return picks
    }
}

public enum AnalysisText {
    public static func render(_ report: AnalysisReport) -> String {
        var lines: [String] = []
        if report.source == "external" {
            lines.append("本次首选参考了外部分析。线路数字仍来自本机记录。")
        } else {
            lines.append("本机规则，不联网。统计最近 7 天；没有近 7 天记录时使用全部记录。")
        }
        if let label = report.recommendedLabel {
            lines.append("首选：\(label)")
        } else {
            lines.append("首选：还没有")
        }
        for row in report.lines {
            let rate = row.samples == 0 ? "无样本" : "\(Int((row.availability * 100).rounded()))%"
            let delay = row.medianMs.map { "\($0) ms" } ?? "—"
            let shake = row.jitterMs.map { "\($0) ms" } ?? "—"
            lines.append("\(row.label)  样本 \(row.samples)  可用率 \(rate)  中位 \(delay)  抖动 \(shake)  断线 \(row.disconnects) 次")
        }
        if report.jittery.isEmpty {
            lines.append("抖动：没有明显经常抖动的线路。")
        } else {
            lines.append("抖动：\(report.jittery.joined(separator: "、"))")
        }
        if report.bestByHour.isEmpty {
            lines.append("时段：样本还不够。")
        } else {
            let text = report.bestByHour.map { String(format: "%02d 点 %@", $0.hour, $0.label) }.joined(separator: "，")
            lines.append("时段：\(text)")
        }
        if report.anomalies.isEmpty {
            lines.append("异常：没有。")
        } else {
            lines.append("异常：")
            for anomaly in report.anomalies {
                lines.append("- \(anomaly.message)")
            }
        }
        lines.append("说明：")
        for reason in report.reasons {
            lines.append("- \(reason)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum LogText {
    public static func render(_ entries: [SwitchLogEntry]) -> String {
        if entries.isEmpty { return "还没有切换记录。" }
        let formatter = ISO8601DateFormatter()
        return entries.map { entry in
            let mark = entry.ok ? "成功" : "未完成"
            let from = entry.fromClient.isEmpty ? "未知" : entry.fromClient
            let to = entry.toClient.isEmpty ? "未知" : entry.toClient
            var block = "\(formatter.string(from: entry.at))  \(entry.sourceLabel)  \(from) -> \(to)  \(mark)"
            block += "\n原因：\(entry.reason)"
            if !entry.output.isEmpty {
                block += "\n输出：\n\(entry.output)"
            }
            return block
        }.joined(separator: "\n\n")
    }
}
