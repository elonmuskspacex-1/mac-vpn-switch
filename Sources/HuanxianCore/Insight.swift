import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum InsightError: Error, Equatable {
    case disabled
    case missingKey
    case badEndpoint
    case transport(String)
    case unreadable
}

public protocol InsightTransport: AnyObject {
    func post(url: URL, body: Data, apiKey: String) -> Result<Data, InsightError>
}

public final class URLSessionInsightTransport: InsightTransport {
    public init() {}

    public func post(url: URL, body: Data, apiKey: String) -> Result<Data, InsightError> {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        request.timeoutInterval = 15
        let box = InsightResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.result = .failure(.transport(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                box.result = .failure(.transport("HTTP \(http.statusCode)"))
            } else if let data {
                box.result = .success(data)
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 20)
        return box.result
    }
}

private final class InsightResultBox {
    var result: Result<Data, InsightError> = .failure(.transport("no response"))
}

public struct ModelAdvice: Codable, Equatable {
    public var recommended: String?
    public var reasons: [String]?
    public var anomalies: [Anomaly]?
}

public enum InsightMerge {
    public static func payload(report: AnalysisReport, probes: [ProbeSample], detects: [DetectRecord]) -> Data {
        let lines: [[String: Any]] = report.lines.map { line in
            var item: [String: Any] = [
                "client": line.client,
                "label": line.label,
                "samples": line.samples,
                "availability": line.availability,
                "disconnects": line.disconnects,
            ]
            if let median = line.medianMs { item["medianMs"] = median }
            if let p95 = line.p95Ms { item["p95Ms"] = p95 }
            if let jitter = line.jitterMs { item["jitterMs"] = jitter }
            return item
        }
        let recentProbes: [[String: Any]] = probes.suffix(60).map { sample in
            var item: [String: Any] = [
                "client": sample.client,
                "reachable": sample.reachable,
            ]
            if let latency = sample.latencyMs { item["latencyMs"] = latency }
            return item
        }
        let recentDetects: [[String: Any]] = detects.suffix(60).map { record in
            [
                "active": record.active,
                "healthy": record.healthy,
            ]
        }
        let body: [String: Any] = [
            "model_instruction": "只根据这些本机统计给出建议。不要索取订阅、密钥或节点。",
            "lines": lines,
            "recentProbes": recentProbes,
            "recentDetects": recentDetects,
        ]
        let envelope: [String: Any] = [
            "messages": [
                [
                    "role": "system",
                    "content": "你是本机线路分析器。只输出 JSON，字段 recommended、reasons、anomalies。recommended 只能是 shadowrocket、clash、jilianyun 之一。不要输出订阅、密钥、节点名或代理地址。",
                ],
                [
                    "role": "user",
                    "content": jsonText(body),
                ],
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])) ?? Data()
    }

    public static func parse(_ data: Data) -> ModelAdvice? {
        if let advice = try? JSONCoders.decoder().decode(ModelAdvice.self, from: data), advice.recommended != nil || advice.reasons != nil {
            return advice
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let content = (((object["choices"] as? [Any])?.first as? [String: Any])?["message"] as? [String: Any])?["content"] as? String {
            return parseContent(content)
        }
        if let text = object["content"] as? String {
            return parseContent(text)
        }
        return nil
    }

    public static func apply(rules: AnalysisReport, advice: ModelAdvice, now: Date) -> AnalysisReport {
        var report = rules
        var used = false
        let known = Set(rules.lines.map(\.client))
        if let recommended = advice.recommended, known.contains(recommended) {
            report.recommended = recommended
            report.recommendedLabel = rules.lines.first { $0.client == recommended }?.label ?? recommended
            used = true
        }
        if let reasons = advice.reasons?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }), !reasons.isEmpty {
            report.reasons.insert(contentsOf: reasons, at: 0)
            used = true
        }
        if let anomalies = advice.anomalies {
            for anomaly in anomalies where known.contains(anomaly.client) && !anomaly.message.isEmpty {
                report.anomalies.append(anomaly)
                used = true
            }
        }
        if used {
            report.source = "external"
            report.generatedAt = now
            report.reasons.insert("线路数字来自本机记录。", at: 0)
            report.reasons.insert("本次首选参考了外部分析。", at: 0)
        }
        return report
    }

    private static func parseContent(_ text: String) -> ModelAdvice? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("```") {
            raw = raw.replacingOccurrences(of: "```json", with: "")
            raw = raw.replacingOccurrences(of: "```", with: "")
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONCoders.decoder().decode(ModelAdvice.self, from: data)
    }

    private static func jsonText(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}

public enum EndpointCheck {
    public static func validate(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }
}
