import Foundation

public struct SelectionEntry: Equatable {
    public var clientID: String
    public var node: String?
    public var label: String
    public var detail: String
    public var scoreText: String
    public var paused: Bool
    public var current: Bool

    public init(clientID: String, node: String? = nil, label: String, detail: String, scoreText: String, paused: Bool, current: Bool) {
        self.clientID = clientID
        self.node = node
        self.label = label
        self.detail = detail
        self.scoreText = scoreText
        self.paused = paused
        self.current = current
    }
}

public enum SelectionList {
    /// Client rows come from the snapshot immediately. Scorecards replace the score when a check exists.
    /// mihomo nodes are extra rows. A missing node list still keeps the reason on the client row.
    public static func entries(
        lines: [LineStatus],
        cards: [Scorecard],
        nodes: [ClashNode] = [],
        nodesByClient: [String: [ClashNode]] = [:],
        clashNote: String = "",
        notesByClient: [String: String] = [:],
        currentID: String
    ) -> [SelectionEntry] {
        var rows: [SelectionEntry] = []
        for line in lines where line.enabled {
            let card = cards.first { $0.key.clientID == line.id && ($0.key.node == nil || $0.key.node?.isEmpty == true) }
            let score = card?.score ?? line.score
            let band = card?.band ?? line.band
            var parts = [line.pauseReason, line.scriptError]
            let note = line.id == "clash" && !clashNote.isEmpty ? clashNote : (notesByClient[line.id] ?? "")
            if !note.isEmpty, !line.scriptError.contains(note) {
                parts.append(note)
            }
            let detail = parts.filter { !$0.isEmpty }.joined(separator: " ")
            rows.append(SelectionEntry(
                clientID: line.id,
                label: line.label,
                detail: detail,
                scoreText: score.map { "\($0) 分 \(band)" } ?? "未测",
                paused: line.paused,
                current: line.id == currentID || line.active
            ))
        }
        var grouped = nodesByClient
        if !nodes.isEmpty { grouped["clash", default: []].append(contentsOf: nodes) }
        for (clientID, clientNodes) in grouped.sorted(by: { $0.key < $1.key }) {
            for node in clientNodes {
                rows.append(SelectionEntry(
                    clientID: clientID,
                    node: node.name,
                    label: "\(node.name) · \(node.group)",
                    detail: node.selectable ? "节点" : "不在任何组，无法切换",
                    scoreText: "节点",
                    paused: false,
                    current: false
                ))
            }
        }
        return rows
    }
}
