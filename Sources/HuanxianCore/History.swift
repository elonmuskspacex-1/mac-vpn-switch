import Foundation

public enum HistoryKind: String, Codable, Equatable {
    case switched = "switch"
    case disconnect = "disconnect"
    case score = "score"
}

public enum HistoryFilter: String, Equatable, CaseIterable {
    case all
    case switches
    case disconnects
    case scores

    public var title: String {
        switch self {
        case .all: return "全部"
        case .switches: return "切换"
        case .disconnects: return "断线与异常"
        case .scores: return "评分"
        }
    }
}

public struct HistoryEvent: Equatable {
    public var at: Date
    public var kind: HistoryKind
    public var clientID: String
    public var otherClientID: String
    public var title: String
    public var detail: String

    public init(at: Date, kind: HistoryKind, clientID: String, otherClientID: String = "", title: String, detail: String) {
        self.at = at
        self.kind = kind
        self.clientID = clientID
        self.otherClientID = otherClientID
        self.title = title
        self.detail = detail
    }
}

/// Pause and recovery are not in the older log files, so they are appended here.
public struct HistoryNote: Codable, Equatable {
    public var at: Date
    public var clientID: String
    public var title: String
    public var detail: String

    public init(at: Date, clientID: String, title: String, detail: String) {
        self.at = at
        self.clientID = clientID
        self.title = title
        self.detail = detail
    }
}

public enum HistoryTimeline {
    public static func merge(
        switches: [SwitchLogEntry],
        detects: [DetectRecord],
        scores: [Scorecard],
        notes: [HistoryNote],
        labels: [String: String]
    ) -> [HistoryEvent] {
        var events: [HistoryEvent] = []
        for entry in switches {
            let from = labels[entry.fromClient] ?? entry.fromClient
            let to = labels[entry.toClient] ?? entry.toClient
            let result = entry.ok ? "成功" : "失败"
            events.append(HistoryEvent(
                at: entry.at,
                kind: .switched,
                clientID: entry.toClient,
                otherClientID: entry.fromClient,
                title: "切换 \(from) → \(to)",
                detail: "\(entry.sourceLabel) · \(result) · \(entry.reason)"
            ))
        }
        let orderedDetects = detects.sorted { $0.at < $1.at }
        var previousHealthy: Bool?
        for record in orderedDetects {
            defer { previousHealthy = record.healthy }
            guard let previousHealthy, previousHealthy != record.healthy else { continue }
            let name = labels[record.active] ?? (record.active.isEmpty ? "当前线路" : record.active)
            events.append(HistoryEvent(
                at: record.at,
                kind: .disconnect,
                clientID: record.active,
                title: record.healthy ? "\(name) 恢复" : "\(name) 断线",
                detail: record.healthy ? "检测从断变为通" : "检测从通变为断"
            ))
        }
        let orderedScores = scores.sorted { $0.at < $1.at }
        var previousScore: [String: Scorecard] = [:]
        for card in orderedScores {
            let id = card.key.clientID
            defer { previousScore[id] = card }
            guard let previous = previousScore[id] else {
                events.append(scoreEvent(card, labels: labels, detail: "首次评分 \(card.score) · \(card.band)"))
                continue
            }
            if previous.score != card.score || previous.band != card.band {
                events.append(scoreEvent(card, labels: labels, detail: "\(previous.score) → \(card.score) · \(card.band)"))
            }
            if previous.band != "断", card.band == "断" {
                let name = labels[id] ?? card.label
                events.append(HistoryEvent(
                    at: card.at,
                    kind: .disconnect,
                    clientID: id,
                    title: "\(name) 评分断开",
                    detail: "评分 \(card.score)，档位从\(previous.band)变为断"
                ))
            }
        }
        for note in notes {
            events.append(HistoryEvent(
                at: note.at,
                kind: .disconnect,
                clientID: note.clientID,
                title: note.title,
                detail: note.detail
            ))
        }
        return events.sorted { left, right in
            if left.at != right.at { return left.at > right.at }
            return left.title < right.title
        }
    }

    public static func filter(_ events: [HistoryEvent], kind: HistoryFilter, clientID: String?) -> [HistoryEvent] {
        events.filter { event in
            let kindOK: Bool
            switch kind {
            case .all: kindOK = true
            case .switches: kindOK = event.kind == .switched
            case .disconnects: kindOK = event.kind == .disconnect
            case .scores: kindOK = event.kind == .score
            }
            guard kindOK else { return false }
            guard let clientID, !clientID.isEmpty else { return true }
            return event.clientID == clientID || event.otherClientID == clientID
        }
    }

    public static func summary(_ events: [HistoryEvent]) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return events.map { event in
            let detail = event.detail.isEmpty ? "" : " \(event.detail)"
            return "\(formatter.string(from: event.at)) \(event.title)\(detail)"
        }.joined(separator: "\n")
    }

    private static func scoreEvent(_ card: Scorecard, labels: [String: String], detail: String) -> HistoryEvent {
        let name = labels[card.key.clientID] ?? card.label
        return HistoryEvent(
            at: card.at,
            kind: .score,
            clientID: card.key.clientID,
            title: "\(name) 评分 \(card.score)",
            detail: detail
        )
    }
}
