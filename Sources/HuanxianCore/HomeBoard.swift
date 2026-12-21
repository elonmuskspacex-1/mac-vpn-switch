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
    public static let source = 100
    public static let name = 150
    public static let latency = 88
    public static let speed = 88
    public static let detail = 84
    public static let power = 64
    public static let tun = 72
    public static let snooze = 88
    public static let gap = 6
    public static let inset = 16
    public static let listPad = 4
    public static let rowPad = 8
    /// Width of the first screen: four columns, one detail entry, and the selected row's two controls.
    public static let windowWidth = inset * 2
        + listPad * 2
        + rowPad * 2
        + source + name + latency + speed + detail + power + tun + snooze
        + gap * 9
    public static let columnTitles = ["来源", "名称", "延时", "下载速度"]
    public static let homeActions = ["测速", "刷新", "网址检测", "历史记录"]
    public static let homeToggles = ["自动换线", "自动 TUN", "自动管理客户端"]
    public static let settingsTitle = "设置"
    public static let accentActions = ["测速"]
    public static let detailEntry = "详细信息"
    public static let emptyValue = "—"
    public static let emptyListText = "还没有线路"
    public static let rowHeight = 28
    public static let advancedTitles = ["线路", "开机自启", "全局快捷键", "外部控制", "复制令牌", "外部分析", "切换记录"]
    /// Buttons that must not be copied onto every line, and must not be repeated inside 详细信息.
    public static let hiddenRowButtons = ["启动", "退出", "重启", "开 TUN", "关 TUN", "取消暂停", "切换"]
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
    public var source: String
    public var name: String
    public var latency: String
    public var speed: String
    public var tone: HomeTone
    public var highlighted: Bool
    /// Only the selected row shows the combined start/quit control and the TUN switch.
    public var showsLifeControls: Bool
    public var powerTitle: String
    public var powerEnabled: Bool
    public var tunOn: Bool
    public var detailTitle: String
    public var snoozeTitle: String
}

public struct HomeLineSheet: Equatable {
    public var id: String
    public var title: String
    public var body: String
    public var nodes: [LineNodeChoice]
    /// Uncommon actions. Not the start/quit/TUN row from the list.
    public var actions: [String]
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
    public static func page(snapshot: AppSnapshot, report: AnalysisReport, selectedID: String? = nil, snoozeActive: Bool = false, snoozeRemaining: Int = 0) -> HomePage {
        let link = connectivity(snapshot)
        let active = snapshot.lines.first { $0.active }?.id
        let selected = snapshot.lines.contains { $0.id == selectedID } ? selectedID : active
        return HomePage(
            status: HomeStatus(
                line: snapshot.activeLabel.isEmpty ? "未知" : snapshot.activeLabel,
                connectivity: link.text,
                connectivityTone: link.tone,
                proxy: snapshot.proxy.isEmpty ? "未知" : snapshot.proxy,
                recommendation: ""
            ),
            actions: HomeColumn.homeActions,
            columnTitles: HomeColumn.columnTitles,
            rows: snapshot.lines.sorted { $0.order < $1.order }.map { row($0, busy: snapshot.busy, selected: $0.id == selected, snoozeActive: snoozeActive, snoozeRemaining: snoozeRemaining) },
            toggles: HomeColumn.homeToggles,
            settingsTitle: HomeColumn.settingsTitle,
            includesAnalysisBody: false,
            includesLog: false
        )
    }

    public static func lineSheet(snapshot: AppSnapshot, id: String) -> HomeLineSheet? {
        guard let line = snapshot.lines.first(where: { $0.id == id }) else { return nil }
        var parts = [
            "来源 \(source(of: line))",
            "名称 \(name(of: line))",
            "延时 \(latencyText(line))",
            "下载速度 \(speedText(line))",
            line.score.map { "分数 \($0) \(line.band)" } ?? "分数 —",
            line.siteBrief.isEmpty ? "各站 —" : line.siteBrief,
        ]
        if !line.runState.isEmpty { parts.append(line.runState) }
        if !line.pauseReason.isEmpty { parts.append(line.pauseReason) }
        if !line.scriptError.isEmpty { parts.append(line.scriptError) }
        if line.active, !snapshot.proxy.isEmpty { parts.append("系统代理 \(snapshot.proxy)") }
        var actions = ["重启"]
        if line.paused { actions.append("取消暂停") }
        return HomeLineSheet(id: line.id, title: HomeColumn.detailEntry, body: parts.joined(separator: "\n"), nodes: line.nodes, actions: actions)
    }

    public static func source(of line: LineStatus) -> String {
        switch line.id {
        case "shadowrocket": return "小火箭"
        case "clash": return "mihomo"
        case "jilianyun": return "极连云"
        case "swiftgate": return "SwiftGate"
        case "clashverge": return "Clash Verge"
        default:
            if !line.label.isEmpty { return line.label }
            return line.id.isEmpty ? HomeColumn.emptyValue : line.id
        }
    }

    /// The node the client reports as current. The client display name stays in 来源.
    public static func name(of line: LineStatus) -> String {
        let node = line.nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return node.isEmpty ? HomeColumn.emptyValue : node
    }

    /// Probe delay when that sample succeeded. Otherwise the average from stored site checks. Never a made-up number.
    public static func latencyText(_ line: LineStatus) -> String {
        if line.reachable == true, let milliseconds = line.latencyMs {
            return "\(milliseconds) ms"
        }
        if let average = line.averageLatencyMs {
            return "\(average) ms"
        }
        return HomeColumn.emptyValue
    }

    /// Last manual download measurement. Unmeasured or failed stays empty.
    public static func snoozeButton(active: Bool, remaining: Int) -> String {
        guard active else { return "暂休" }
        let minutes = remaining / 60
        let seconds = remaining % 60
        return String(format: "拉起 %d:%02d", minutes, seconds)
    }

    public static func speedText(_ line: LineStatus) -> String {
        DownloadRate.format(line.downloadBytesPerSecond)
    }

    public static func detail(snapshot: AppSnapshot, report: AnalysisReport) -> HomeDetail {
        HomeDetail(
            title: "详细分析",
            recommendation: sentence(snapshot: snapshot, report: report),
            body: AnalysisText.render(report)
        )
    }

    /// The status line describes the line that is in use. A higher score elsewhere is not a suggestion.
    public static func sentence(snapshot: AppSnapshot, report: AnalysisReport) -> String {
        _ = report
        let current = snapshot.lines.first { $0.active } ?? snapshot.lines.first { $0.label == snapshot.activeLabel && !snapshot.activeLabel.isEmpty }
        if let current {
            if let score = current.score {
                return "当前 \(current.label) \(score) 分。"
            }
            if current.reachable == true, let milliseconds = current.latencyMs {
                return "当前 \(current.label) 延迟 \(milliseconds) ms。"
            }
            return "当前 \(current.label)。"
        }
        if snapshot.activeLabel.isEmpty || snapshot.activeLabel == "未知" {
            return "还没有当前线路。"
        }
        return "当前 \(snapshot.activeLabel)。"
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

    private static func row(_ line: LineStatus, busy: Bool, selected: Bool, snoozeActive: Bool = false, snoozeRemaining: Int = 0) -> HomeLineRow {
        HomeLineRow(
            id: line.id,
            source: source(of: line),
            name: name(of: line),
            latency: latencyText(line),
            speed: speedText(line),
            tone: metricTone(line),
            highlighted: line.active,
            showsLifeControls: selected,
            powerTitle: line.running == true ? "退出" : "启动",
            powerEnabled: !busy,
            tunOn: line.tunOn,
            detailTitle: HomeColumn.detailEntry,
            snoozeTitle: selected && line.id == "shadowrocket" ? snoozeButton(active: snoozeActive, remaining: snoozeRemaining) : ""
        )
    }
}
