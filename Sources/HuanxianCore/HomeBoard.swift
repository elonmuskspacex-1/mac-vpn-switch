import Foundation

public enum HomeButtonKind: String, CaseIterable, Equatable {
    case switchLine = "切换"
    case start = "启动"
    case quit = "退出"
    case restart = "重启"
    case tunOn = "开 TUN"
    case tunOff = "关 TUN"
    case unpause = "取消暂停"
}

public enum HomeColumn {
    public static let name = 120
    public static let metric = 88
    public static let mark = 40
    public static let button = 84
    public static let gap = 6
    public static let inset = 16
    public static let listPad = 4
    public static let rowPad = 8
    /// Content width that fits the row after the card inset and the list padding.
    public static let windowWidth = inset * 2
        + listPad * 2
        + rowPad * 2
        + name + metric + mark
        + button * HomeButtonKind.allCases.count
        + gap * (HomeButtonKind.allCases.count + 2)
    public static let columnTitles = ["名称", "状态", "当前"]
    public static let homeActions = ["选择线路", "测速", "刷新", "详细分析", "网址检测"]
    public static let homeToggles = ["自动换线", "自动 TUN", "自动管理客户端"]
    public static let settingsTitle = "设置"
    public static let accentActions = ["测速", "详细分析"]
    public static let emptyListText = "还没有线路"
    public static let rowHeight = 28
    public static let advancedTitles = ["线路", "开机自启", "全局快捷键", "外部控制", "复制令牌", "外部分析", "切换记录"]
}

public struct HomeButton: Equatable {
    public var title: String
    public var width: Int
    public var visible: Bool
    public var enabled: Bool
    public var identifier: String
}

public struct HomeFrame: Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum HomeWindow {
    public static let contentWidth = HomeColumn.windowWidth
    public static let contentHeight = 520
    public static let minContentHeight = 420
    public static let maxContentHeight = 900

    /// A frame smaller than the minimum is replaced only when the app is frontmost.
    /// Stage Manager reports a thumbnail size while the menu-bar app is still in the background; that reading must not be written back.
    /// Returns nil when the frame should be left alone. Coordinates are bottom-left.
    public static func place(current: HomeFrame, visible: HomeFrame, appIsActive: Bool) -> HomeFrame? {
        let abnormal = current.width < contentWidth || current.height < minContentHeight
        if abnormal && !appIsActive { return nil }
        var width = contentWidth
        var height = abnormal ? contentHeight : min(max(current.height, minContentHeight), maxContentHeight)
        if visible.width > 0 { width = min(width, visible.width) }
        if visible.height > 0 { height = min(height, max(visible.height, 1)) }
        if abnormal {
            return HomeFrame(
                x: visible.x + max(0, (visible.width - width) / 2),
                y: visible.y + max(0, (visible.height - height) / 2),
                width: width,
                height: height
            )
        }
        var frame = HomeFrame(x: current.x, y: current.y, width: width, height: height)
        if frame.x < visible.x { frame.x = visible.x }
        if frame.y < visible.y { frame.y = visible.y }
        if frame.x + frame.width > visible.x + visible.width {
            frame.x = visible.x + max(0, visible.width - frame.width)
        }
        if frame.y + frame.height > visible.y + visible.height {
            frame.y = visible.y + max(0, visible.height - frame.height)
        }
        return frame
    }
}

public enum HomeTone: String, Equatable {
    case green
    case yellow
    case red
    case paused
    case muted
}

public struct HomeLineRow: Equatable {
    public var id: String
    public var name: String
    public var nameWidth: Int
    public var metric: String
    public var metricWidth: Int
    public var mark: String
    public var markWidth: Int
    public var tone: HomeTone
    public var highlighted: Bool
    public var buttons: [HomeButton]
    public var tooltip: String
}

public struct HomeStatus: Equatable {
    public var line: String
    public var connectivity: String
    public var connectivityTone: HomeTone
    public var proxy: String
    public var recommendation: String
}

public struct HomeListFrame: Equatable {
    public var flipped: Bool
    public var stretchToBottom: Bool
    public var rowMinY: [Int]
    public var emptyText: String
}

public enum ToggleGuard {
    /// Setting a checkbox from a snapshot must not write config. Only a user click that changes the saved value does.
    public static func shouldWrite(saved: Bool, next: Bool, userInitiated: Bool) -> Bool {
        userInitiated && saved != next
    }
}

public struct HomePage: Equatable {
    public var status: HomeStatus
    public var actions: [String]
    public var columnTitles: [String]
    public var rows: [HomeLineRow]
    public var toggles: [String]
    public var settingsTitle: String
    public var includesAnalysisBody: Bool
    public var includesLog: Bool
}

public struct HomeDetail: Equatable {
    public var title: String
    public var recommendation: String
    public var body: String
}

public enum HomeBoard {
    public static func page(snapshot: AppSnapshot, report: AnalysisReport) -> HomePage {
        let link = connectivity(snapshot)
        return HomePage(
            status: HomeStatus(
                line: snapshot.activeLabel.isEmpty ? "未知" : snapshot.activeLabel,
                connectivity: link.text,
                connectivityTone: link.tone,
                proxy: snapshot.proxy.isEmpty ? "未知" : snapshot.proxy,
                recommendation: sentence(snapshot: snapshot, report: report)
            ),
            actions: HomeColumn.homeActions,
            columnTitles: HomeColumn.columnTitles,
            rows: snapshot.lines.sorted { $0.order < $1.order }.map { row($0, busy: snapshot.busy) },
            toggles: HomeColumn.homeToggles,
            settingsTitle: HomeColumn.settingsTitle,
            includesAnalysisBody: false,
            includesLog: false
        )
    }

    public static func detail(snapshot: AppSnapshot, report: AnalysisReport) -> HomeDetail {
        HomeDetail(
            title: "详细分析",
            recommendation: sentence(snapshot: snapshot, report: report),
            body: AnalysisText.render(report)
        )
    }

    public static func sentence(snapshot: AppSnapshot, report: AnalysisReport) -> String {
        if let label = report.recommendedLabel, !label.isEmpty {
            let reason = report.reasons.first { $0.hasPrefix(label) && $0.contains("作为首选") }
            if snapshot.activeLabel == label {
                if let reason { return "当前 \(label) 就是分析首选。\(reason)" }
                return "当前 \(label) 就是分析首选。"
            }
            if let reason { return "建议切到 \(label)。\(reason)" }
            return "建议切到 \(label)。"
        }
        let ranked = snapshot.lines.filter { $0.enabled && !$0.paused }
        let byScore = ranked.filter { $0.score != nil }.sorted { left, right in
            if left.score != right.score { return (left.score ?? 0) > (right.score ?? 0) }
            return left.order < right.order
        }
        if let best = byScore.first, let score = best.score {
            if best.active || best.label == snapshot.activeLabel {
                return "当前 \(best.label) 评分最高，\(score) 分。"
            }
            return "建议切到 \(best.label)，评分 \(score) 分。"
        }
        let byDelay = ranked.filter { $0.reachable == true && $0.latencyMs != nil }.sorted { left, right in
            if left.latencyMs != right.latencyMs { return (left.latencyMs ?? 0) < (right.latencyMs ?? 0) }
            return left.order < right.order
        }
        if let best = byDelay.first, let milliseconds = best.latencyMs {
            if best.active || best.label == snapshot.activeLabel {
                return "当前 \(best.label) 延迟最低，\(milliseconds) ms。"
            }
            return "建议切到 \(best.label)，延迟 \(milliseconds) ms。"
        }
        if let reason = report.reasons.first, !reason.isEmpty { return reason }
        return "还没有足够的测速记录。"
    }

    /// Flipped list: the first row starts at the top. The stack is not stretched to the bottom of the scroll area.
    public static func listFrame(rowCount: Int, rowHeight: Int = HomeColumn.rowHeight, spacing: Int = HomeColumn.gap) -> HomeListFrame {
        var origins: [Int] = []
        if rowCount > 0 {
            var y = 0
            for index in 0..<rowCount {
                origins.append(y)
                if index + 1 < rowCount { y += rowHeight + spacing }
            }
        }
        return HomeListFrame(
            flipped: true,
            stretchToBottom: false,
            rowMinY: origins,
            emptyText: rowCount == 0 ? HomeColumn.emptyListText : ""
        )
    }

    public static func connectivity(_ snapshot: AppSnapshot) -> (text: String, tone: HomeTone) {
        let current = snapshot.lines.first { $0.active } ?? snapshot.lines.first { $0.label == snapshot.activeLabel && !snapshot.activeLabel.isEmpty }
        if let current {
            switch current.band {
            case "通": return ("通", .green)
            case "部分通": return ("部分通", .yellow)
            case "断": return ("断", .red)
            default: break
            }
        }
        if snapshot.healthy { return ("通", .green) }
        return ("断", .red)
    }

    public static func metricTone(_ line: LineStatus) -> HomeTone {
        if !line.enabled { return .muted }
        if line.paused { return .paused }
        if line.score != nil {
            let band = line.band.isEmpty ? ScoreRules.band(for: line.score ?? 0) : line.band
            switch band {
            case "通": return .green
            case "部分通": return .yellow
            case "断": return .red
            default: break
            }
        }
        if line.reachable == false { return .red }
        if line.latencyMs == nil { return .muted }
        switch DelayTone.tone(milliseconds: line.latencyMs, timedOut: false) {
        case .green: return .green
        case .yellow: return .yellow
        case .red, .timeout: return .red
        case .unset: return .muted
        }
    }

    public static func metric(_ line: LineStatus) -> String {
        if !line.enabled { return "停用" }
        if line.paused { return "暂停" }
        if let score = line.score { return "\(score) 分" }
        if let milliseconds = line.latencyMs, line.reachable != false { return "\(milliseconds) ms" }
        if line.reachable == false { return "不可达" }
        return "未测"
    }

    private static func row(_ line: LineStatus, busy: Bool) -> HomeLineRow {
        var notes: [String] = []
        if !line.runState.isEmpty { notes.append(line.runState) }
        if !line.pauseReason.isEmpty { notes.append(line.pauseReason) }
        if !line.scriptError.isEmpty { notes.append(line.scriptError) }
        if line.tunOn { notes.append("TUN 开") }
        if !line.tunDetail.isEmpty { notes.append(line.tunDetail) }
        let buttons = HomeButtonKind.allCases.map { kind -> HomeButton in
            let visible = kind != .unpause || line.paused
            let enabled: Bool
            switch kind {
            case .switchLine:
                enabled = line.enabled && !line.active && !busy
            case .start, .quit, .restart, .unpause:
                enabled = !busy
            case .tunOn, .tunOff:
                enabled = true
            }
            let identifier: String
            switch kind {
            case .start: identifier = "start:\(line.id)"
            case .quit: identifier = "quit:\(line.id)"
            case .restart: identifier = "restart:\(line.id)"
            default: identifier = line.id
            }
            return HomeButton(title: kind.rawValue, width: HomeColumn.button, visible: visible, enabled: enabled, identifier: identifier)
        }
        return HomeLineRow(
            id: line.id,
            name: line.label,
            nameWidth: HomeColumn.name,
            metric: metric(line),
            metricWidth: HomeColumn.metric,
            mark: line.active ? "当前" : "",
            markWidth: HomeColumn.mark,
            tone: metricTone(line),
            highlighted: line.active,
            buttons: buttons,
            tooltip: notes.joined(separator: "\n")
        )
    }
}
