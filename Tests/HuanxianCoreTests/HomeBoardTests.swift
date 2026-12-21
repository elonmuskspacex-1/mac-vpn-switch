import XCTest
@testable import HuanxianCore

final class HomeBoardTests: XCTestCase {
    func testHomePageKeepsAnalysisAndLogsOffTheMainSurface() {
        let page = HomeBoard.page(snapshot: sampleSnapshot(), report: sampleReport(label: "小火箭"))
        XCTAssertEqual(page.actions, ["测速", "刷新", "网址检测", "历史记录"])
        XCTAssertEqual(page.columnTitles, ["来源", "名称", "延时", "下载速度"])
        XCTAssertEqual(page.columnTitles, ["来源", "名称", "延时", "下载速度"])
        XCTAssertFalse(page.actions.contains("选择线路"))
        XCTAssertFalse(page.actions.contains("详细分析"))
        let visible = page.rows.map { "\($0.source) \($0.name) \($0.latency) \($0.speed)" }.joined(separator: "\n")
        XCTAssertFalse(visible.contains("HTTP"))
        XCTAssertFalse(visible.contains("启动"))
        XCTAssertFalse(visible.contains("开 TUN"))
        XCTAssertEqual(page.rows.map(\.detailTitle), Array(repeating: "详细信息", count: page.rows.count))
        XCTAssertEqual(page.rows.filter(\.showsLifeControls).count, 1)
        XCTAssertEqual(page.toggles, ["自动换线", "自动 TUN", "自动管理客户端"])
        XCTAssertEqual(page.settingsTitle, "设置")
        XCTAssertFalse(page.includesAnalysisBody)
        XCTAssertFalse(page.includesLog)
        XCTAssertFalse(page.actions.contains("刷新分析"))
        XCTAssertTrue(Set(page.actions).isDisjoint(with: HomeColumn.advancedTitles))
        XCTAssertTrue(Set(page.toggles).isDisjoint(with: HomeColumn.advancedTitles))
        let joined = ([page.status.line, page.status.connectivity, page.status.proxy, page.status.recommendation] + page.rows.map(\.name)).joined(separator: "\n")
        XCTAssertFalse(joined.contains("本机规则，不联网"))
        XCTAssertFalse(joined.contains("切换记录"))
        XCTAssertFalse(joined.contains("复制令牌"))
    }

    func testDetailButtonOpensTheExistingRecommendation() {
        let snapshot = sampleSnapshot()
        let report = sampleReport(label: "mihomo")
        let page = HomeBoard.page(snapshot: snapshot, report: report)
        XCTAssertFalse(page.actions.contains("详细分析"))
        XCTAssertEqual(page.status.recommendation, "")
        let detail = HomeBoard.detail(snapshot: snapshot, report: report)
        XCTAssertEqual(detail.title, "详细分析")
        XCTAssertEqual(detail.recommendation, "当前 小火箭 延迟 30 ms。")
        XCTAssertFalse(detail.recommendation.contains("建议切到"))
        XCTAssertEqual(detail.body, AnalysisText.render(report))
        XCTAssertTrue(detail.body.contains("首选：mihomo"))
        XCTAssertFalse(page.status.recommendation.contains("本机规则，不联网"))
    }

    func testCurrentBestLineDoesNotRecommendSwitchingAway() {
        var snapshot = sampleSnapshot()
        snapshot.activeLabel = "小火箭"
        snapshot.lines[0].active = true
        let text = HomeBoard.sentence(snapshot: snapshot, report: sampleReport(label: "小火箭"))
        XCTAssertEqual(text, "当前 小火箭 延迟 30 ms。")
        XCTAssertFalse(text.contains("建议切到"))
    }

    func testScoreAndLatencyAreUsedOnlyWhenAnalysisHasNoPick() {
        var report = sampleReport(label: nil)
        report.reasons = ["还没有足够的测速记录。"]
        var snapshot = sampleSnapshot()
        snapshot.lines[1].score = 80
        snapshot.lines[2].score = 80
        snapshot.lines[2].order = 0
        snapshot.lines[1].order = 2
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "当前 小火箭 延迟 30 ms。")
        XCTAssertFalse(HomeBoard.sentence(snapshot: snapshot, report: report).contains("建议切到"))
        snapshot.lines[0].score = 70
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "当前 小火箭 70 分。")
        snapshot.lines[0].score = nil
        snapshot.lines[0].latencyMs = nil
        snapshot.lines[0].reachable = nil
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "当前 小火箭。")
    }

    func testFirstScreenIsFourColumnsAndDetailIsSeparate() {
        var snapshot = sampleSnapshot()
        snapshot.lines[0].siteBrief = "google 通 HTTP 204 30 ms"
        snapshot.lines[2].paused = true
        snapshot.lines[2].pauseReason = "已暂停（3 次失败）"
        snapshot.lines[2].running = false
        snapshot.lines[0].running = true
        snapshot.lines[0].averageLatencyMs = 40
        snapshot.busy = true
        let page = HomeBoard.page(snapshot: snapshot, report: sampleReport(label: nil))
        let rows = page.rows
        XCTAssertEqual(page.columnTitles, ["来源", "名称", "延时", "下载速度"])
        XCTAssertEqual(rows.map(\.id), ["shadowrocket", "clash", "jilianyun"])
        XCTAssertEqual(rows.map(\.source), ["小火箭", "mihomo", "极连云"])
        XCTAssertEqual(rows.map(\.name), ["—", "—", "—"])
        XCTAssertEqual(rows.map(\.latency), ["30 ms", "—", "—"])
        XCTAssertEqual(rows.map(\.speed), ["—", "—", "—"])
        XCTAssertEqual(rows.map(\.showsLifeControls), [true, false, false])
        XCTAssertEqual(rows[0].powerTitle, "退出")
        XCTAssertEqual(rows[2].powerTitle, "启动")
        XCTAssertFalse(rows[0].powerEnabled)
        let list = rows.map { "\($0.source) \($0.name) \($0.latency) \($0.speed) \($0.detailTitle)" }.joined(separator: "\n")
        XCTAssertFalse(list.contains("HTTP"))
        XCTAssertFalse(list.contains("已暂停"))
        for title in HomeColumn.hiddenRowButtons where title != "启动" && title != "退出" {
            XCTAssertFalse(list.contains(title), title)
        }
        let sheet = HomeBoard.lineSheet(snapshot: snapshot, id: "jilianyun")
        XCTAssertEqual(sheet?.title, "详细信息")
        XCTAssertTrue(sheet?.body.contains("已暂停（3 次失败）") == true)
        XCTAssertTrue(sheet?.body.contains("HTTP") == false)
        XCTAssertEqual(sheet?.actions, ["重启", "取消暂停"])
        for banned in ["启动", "退出", "开 TUN", "关 TUN"] {
            XCTAssertFalse(sheet?.actions.contains(banned) == true, banned)
            XCTAssertFalse(sheet?.body.contains(banned) == true, banned)
        }
        let rocket = HomeBoard.lineSheet(snapshot: snapshot, id: "shadowrocket")
        XCTAssertTrue(rocket?.body.contains("google 通 HTTP 204") == true)
        XCTAssertEqual(rocket?.actions, ["重启"])
        snapshot.lines[1].latencyMs = nil
        snapshot.lines[1].reachable = nil
        snapshot.lines[1].averageLatencyMs = 55
        XCTAssertEqual(HomeBoard.latencyText(snapshot.lines[1]), "55 ms")
        snapshot.lines[1].averageLatencyMs = nil
        XCTAssertEqual(HomeBoard.latencyText(snapshot.lines[1]), "—")
        XCTAssertEqual(HomeBoard.speedText(snapshot.lines[1]), "—")
        snapshot.lines[1].nodeName = "香港 01"
        let named = HomeBoard.page(snapshot: snapshot, report: sampleReport(label: nil))
        XCTAssertEqual(named.rows[1].source, "mihomo")
        XCTAssertEqual(named.rows[1].name, "香港 01")
        XCTAssertNotEqual(named.rows[1].name, named.rows[1].source)
        XCTAssertEqual(HomeWindow.minContentHeight, 420)
        XCTAssertEqual(HomeWindow.contentHeight, 520)
    }

    func testTinySavedWindowIsReplacedAndCentered() {
        let screen = HomeFrame(x: 0, y: 0, width: 1512, height: 900)
        let placed = HomeWindow.place(current: HomeFrame(x: 16, y: 318, width: 107, height: 100), visible: screen, appIsActive: true)!
        let thumbnail = HomeWindow.place(current: HomeFrame(x: 16, y: 318, width: 107, height: 100), visible: screen, appIsActive: false)
        XCTAssertNil(thumbnail)
        XCTAssertEqual(placed.width, HomeWindow.contentWidth)
        XCTAssertEqual(placed.height, HomeWindow.contentHeight)
        XCTAssertEqual(placed.width, HomeWindow.contentWidth)
        XCTAssertGreaterThanOrEqual(placed.height, HomeWindow.minContentHeight)
        XCTAssertEqual(placed.x, (screen.width - placed.width) / 2)
        XCTAssertEqual(placed.y, (screen.height - placed.height) / 2)
        let kept = HomeWindow.place(
            current: HomeFrame(x: 40, y: 80, width: HomeWindow.contentWidth, height: 640),
            visible: screen,
            appIsActive: true
        )
        XCTAssertEqual(kept, HomeFrame(x: 40, y: 80, width: HomeWindow.contentWidth, height: 640) as HomeFrame?)
    }

    func testFirstLineSitsAtTheTopOfTheList() {
        let frame = HomeBoard.listFrame(rowCount: 3)
        XCTAssertTrue(frame.flipped)
        XCTAssertFalse(frame.stretchToBottom)
        XCTAssertEqual(frame.rowMinY.first, 0)
        XCTAssertEqual(frame.rowMinY, [0, HomeColumn.rowHeight + HomeColumn.gap, (HomeColumn.rowHeight + HomeColumn.gap) * 2])
        XCTAssertEqual(frame.emptyText, "")
        let empty = HomeBoard.listFrame(rowCount: 0)
        XCTAssertEqual(empty.emptyText, "还没有线路")
        XCTAssertTrue(empty.rowMinY.isEmpty)
        XCTAssertEqual(HomeBoard.page(snapshot: AppSnapshot(
            ok: true, title: "", active: "", activeLabel: "", healthy: false, proxy: "", busy: false,
            autoSwitch: false, autoTun: false, autoManage: false, apiEnabled: false, apiPort: 12721,
            apiMessage: "", hotkeyEnabled: false, launchAtLogin: false, externalAIEnabled: false,
            externalAIEndpoint: "", cooldownRemainingSeconds: 0, consecutiveDown: 0, detectIntervalSeconds: 20,
            lines: [], lastOutput: "", autoExplanation: "", detail: "",
            version: AppVersion.short, build: AppVersion.build
        ), report: sampleReport(label: nil)).rows.count, 0)
    }

    func testStatusAndRowsReuseScoreAndDelayTones() {
        var snapshot = sampleSnapshot()
        snapshot.lines[0].band = "部分通"
        snapshot.lines[0].score = 70
        snapshot.lines[1].latencyMs = 100
        snapshot.lines[1].reachable = true
        snapshot.lines[2].score = 40
        snapshot.lines[2].band = "断"
        let page = HomeBoard.page(snapshot: snapshot, report: sampleReport(label: nil))
        XCTAssertEqual(page.status.connectivity, "部分通")
        XCTAssertEqual(page.status.connectivityTone, .yellow)
        XCTAssertEqual(page.rows[0].tone, .yellow)
        XCTAssertTrue(page.rows[0].highlighted)
        XCTAssertEqual(page.rows[1].tone, .green)
        snapshot.lines[1].latencyMs = 500
        XCTAssertEqual(HomeBoard.metricTone(snapshot.lines[1]), .yellow)
        snapshot.lines[1].latencyMs = 900
        XCTAssertEqual(HomeBoard.metricTone(snapshot.lines[1]), .red)
        snapshot.lines[2].paused = true
        XCTAssertEqual(HomeBoard.metricTone(snapshot.lines[2]), .paused)
        XCTAssertEqual(HomeColumn.accentActions, ["测速"])
    }

    func testRefreshingCheckboxesDoesNotTurnSavedSwitchesOn() throws {
        let dir = makeTempDir()
        var stored = AppConfig.default
        stored.autoSwitchEnabled = false
        stored.autoManageClients = false
        stored.autoTunEnabled = false
        stored.save(to: AppPaths(root: dir).config)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            env: ["HUANXIAN_FORBID_SWITCH": "1"]
        )
        let snap = engine.snapshot()
        XCTAssertFalse(snap.autoSwitch)
        XCTAssertFalse(snap.autoManage)
        XCTAssertFalse(snap.autoTun)
        XCTAssertFalse(ToggleGuard.shouldWrite(saved: snap.autoSwitch, next: snap.autoSwitch, userInitiated: false))
        XCTAssertFalse(ToggleGuard.shouldWrite(saved: snap.autoManage, next: true, userInitiated: false))
        XCTAssertFalse(ToggleGuard.shouldWrite(saved: false, next: false, userInitiated: true))
        XCTAssertTrue(ToggleGuard.shouldWrite(saved: false, next: true, userInitiated: true))
        let loaded = AppConfig.load(from: AppPaths(root: dir).config)
        XCTAssertFalse(loaded.autoSwitchEnabled)
        XCTAssertFalse(loaded.autoManageClients)
    }
}

private func sampleReport(label: String?) -> AnalysisReport {
    let reason: String
    if let label {
        let delay = label == "小火箭" ? "30 ms" : "40 ms"
        reason = "\(label) 可用率 \(label == "小火箭" ? 100 : 90)%，中位延迟 \(delay)，抖动 无，作为首选。"
    } else {
        reason = "还没有足够的测速记录。"
    }
    return AnalysisReport(
        generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
        source: "rules",
        lines: [],
        bestByHour: [],
        jittery: [],
        recommended: label == "小火箭" ? "shadowrocket" : (label == "mihomo" ? "clash" : nil),
        recommendedLabel: label,
        reasons: [reason],
        anomalies: [],
        switchCount: 0
    )
}

private func sampleSnapshot() -> AppSnapshot {
    AppSnapshot(
        ok: true,
        title: "换线·通",
        active: "shadowrocket",
        activeLabel: "小火箭",
        healthy: true,
        proxy: "127.0.0.1:1082",
        busy: false,
        autoSwitch: false,
        autoTun: false,
        autoManage: false,
        apiEnabled: false,
        apiPort: 12721,
        apiMessage: "",
        hotkeyEnabled: false,
        launchAtLogin: false,
        externalAIEnabled: false,
        externalAIEndpoint: "",
        cooldownRemainingSeconds: 0,
        consecutiveDown: 0,
        detectIntervalSeconds: 20,
        lines: [
            line("shadowrocket", "小火箭", order: 0, active: true, latency: 30, reachable: true),
            line("clash", "mihomo", order: 1, active: false, latency: nil, reachable: nil),
            line("jilianyun", "极连云", order: 2, active: false, latency: nil, reachable: nil),
        ],
        lastOutput: "",
        autoExplanation: "",
        detail: "",
        version: AppVersion.short,
        build: AppVersion.build
    )
}

private func line(_ id: String, _ label: String, order: Int, active: Bool, latency: Int?, reachable: Bool?) -> LineStatus {
    LineStatus(
        id: id,
        label: label,
        port: id == "shadowrocket" ? 1082 : 7890,
        apiPort: nil,
        active: active,
        latencyMs: latency,
        reachable: reachable,
        probedAt: nil,
        enabled: true,
        proxyProtocol: "http",
        order: order,
        mode: "native",
        scriptPath: ""
    )
}
