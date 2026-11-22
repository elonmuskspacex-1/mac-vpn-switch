import Foundation

public enum DelayTone: Equatable {
    case unset
    case green
    case yellow
    case red
    case timeout

    public static func tone(milliseconds: Int?, timedOut: Bool) -> DelayTone {
        if timedOut { return .timeout }
        guard let milliseconds else { return .unset }
        if milliseconds < 300 { return .green }
        if milliseconds < 800 { return .yellow }
        return .red
    }

    public static func text(milliseconds: Int?, timedOut: Bool) -> String {
        if timedOut { return "超时" }
        guard let milliseconds else { return "—" }
        return "\(milliseconds)"
    }
}

public struct StoredDelay: Equatable {
    public var clientID: String
    public var node: String
    public var milliseconds: Int?
    public var timedOut: Bool

    public init(clientID: String, node: String, milliseconds: Int?, timedOut: Bool) {
        self.clientID = clientID
        self.node = node
        self.milliseconds = milliseconds
        self.timedOut = timedOut
    }
}

public struct PickerRow: Equatable {
    public enum Kind: Equatable {
        case header
        case client
        case node
    }

    public var kind: Kind
    public var clientID: String
    public var group: String
    public var node: String
    public var title: String
    public var current: Bool
    public var switchable: Bool
    public var reason: String
    public var paused: Bool
    public var delayText: String
    public var tone: DelayTone
    public var tooltip: String
    public var port: Int
    public var tunOn: Bool

    public init(
        kind: Kind,
        clientID: String,
        group: String = "",
        node: String = "",
        title: String,
        current: Bool,
        switchable: Bool,
        reason: String,
        paused: Bool,
        delayText: String,
        tone: DelayTone,
        tooltip: String,
        port: Int = 0,
        tunOn: Bool = false
    ) {
        self.kind = kind
        self.clientID = clientID
        self.group = group
        self.node = node
        self.title = title
        self.current = current
        self.switchable = switchable
        self.reason = reason
        self.paused = paused
        self.delayText = delayText
        self.tone = tone
        self.tooltip = tooltip
        self.port = port
        self.tunOn = tunOn
    }
}

public struct DelayJob: Equatable {
    public var clientID: String
    public var node: String
    public var usesController: Bool
    public var port: Int

    public init(clientID: String, node: String, usesController: Bool, port: Int = 0) {
        self.clientID = clientID
        self.node = node
        self.usesController = usesController
        self.port = port
    }
}

public enum ClashDelayJSON {
    public static func read(body: String, status: Int) -> (milliseconds: Int?, timedOut: Bool) {
        guard (200...299).contains(status),
              let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, true)
        }
        let milliseconds: Int?
        if let value = object["delay"] as? Int {
            milliseconds = value
        } else if let value = object["delay"] as? Double {
            milliseconds = Int(value)
        } else {
            milliseconds = nil
        }
        guard let milliseconds, milliseconds > 0 else { return (nil, true) }
        return (milliseconds, false)
    }
}

public enum DelayPlan {
    /// One lightweight probe per switchable row. Headers and gray rows are skipped.
    public static func jobs(rows: [PickerRow]) -> [DelayJob] {
        rows.compactMap { row in
            guard row.switchable else { return nil }
            switch row.kind {
            case .header:
                return nil
            case .client:
                return DelayJob(clientID: row.clientID, node: "", usesController: false)
            case .node:
                return DelayJob(clientID: row.clientID, node: row.node, usesController: row.port == 0, port: row.port)
            }
        }
    }
}

public enum NodePicker {
    /// Groups follow the given line order. A client with nodes lists those nodes; otherwise it is one client row.
    /// Switchable nodes stay in their original order, then unswitchable ones.
    public static func rows(lines: [LineStatus], nodesByClient: [String: [ClashNode]], delays: [StoredDelay]) -> [PickerRow] {
        var listed: [PickerRow] = []
        for line in lines where line.enabled {
            let tip = tooltip(line)
            let offline = blockReason(line)
            listed.append(PickerRow(
                kind: .header,
                clientID: line.id,
                title: line.label,
                current: false,
                switchable: false,
                reason: "",
                paused: line.paused,
                delayText: line.tunOn ? "TUN 开" : "TUN 关",
                tone: .unset,
                tooltip: [tip, line.tunDetail].filter { !$0.isEmpty }.joined(separator: "\n"),
                tunOn: line.tunOn
            ))
            let nodes = ordered(nodesByClient[line.id] ?? [], offline: offline)
            if nodes.isEmpty {
                let delay = display(clientID: line.id, node: "", delays: delays, line: line)
                listed.append(PickerRow(
                    kind: .client,
                    clientID: line.id,
                    title: line.label,
                    current: line.active,
                    switchable: offline == nil,
                    reason: offline ?? "",
                    paused: false,
                    delayText: delay.text,
                    tone: delay.tone,
                    tooltip: tip
                ))
                continue
            }
            for node in nodes {
                let blocked = node.port > 0 && offline == "需要密钥" ? nil : offline
                let reason = nodeReason(node, offline: blocked)
                let delay = display(clientID: line.id, node: node.name, delays: delays, line: nil)
                listed.append(PickerRow(
                    kind: .node,
                    clientID: line.id,
                    group: node.group,
                    node: node.name,
                    title: node.name,
                    current: line.active && node.selected && reason == nil,
                    switchable: reason == nil,
                    reason: reason ?? "",
                    paused: false,
                    delayText: delay.text,
                    tone: delay.tone,
                    tooltip: tip,
                    port: node.port
                ))
            }
        }
        return listed
    }

    private static func ordered(_ nodes: [ClashNode], offline: String?) -> [ClashNode] {
        nodes.enumerated().sorted { lhs, rhs in
            let leftBlocked = nodeReason(lhs.element, offline: offline) != nil
            let rightBlocked = nodeReason(rhs.element, offline: offline) != nil
            if leftBlocked != rightBlocked { return !leftBlocked && rightBlocked }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func blockReason(_ line: LineStatus) -> String? {
        if line.scriptError.contains("未连接") || line.reachable == false { return "未连接" }
        if line.scriptError.contains("需要密钥") { return "需要密钥" }
        if line.scriptError.contains("没有响应") { return "没有响应" }
        return nil
    }

    private static func nodeReason(_ node: ClashNode, offline: String?) -> String? {
        if let offline { return offline }
        if SubscriptionNodes.isAnnouncement(node.name) { return "信息节点" }
        if !node.selectable { return "不在任何组" }
        return nil
    }

    private static func display(clientID: String, node: String, delays: [StoredDelay], line: LineStatus?) -> (text: String, tone: DelayTone) {
        if let stored = delays.last(where: { $0.clientID == clientID && $0.node == node }) {
            return (DelayTone.text(milliseconds: stored.milliseconds, timedOut: stored.timedOut), DelayTone.tone(milliseconds: stored.milliseconds, timedOut: stored.timedOut))
        }
        if let line {
            if let milliseconds = line.latencyMs {
                return (DelayTone.text(milliseconds: milliseconds, timedOut: false), DelayTone.tone(milliseconds: milliseconds, timedOut: false))
            }
            if line.reachable == false {
                return ("超时", .timeout)
            }
        }
        return ("—", .unset)
    }

    private static func tooltip(_ line: LineStatus) -> String {
        var parts: [String] = []
        if let score = line.score {
            parts.append(line.band.isEmpty ? "\(score) 分" : "\(score) 分 \(line.band)")
        }
        if let average = line.averageLatencyMs { parts.append("平均 \(average) ms") }
        if !line.pauseReason.isEmpty { parts.append(line.pauseReason) }
        if !line.scriptError.isEmpty { parts.append(line.scriptError) }
        return parts.joined(separator: "\n")
    }
}
