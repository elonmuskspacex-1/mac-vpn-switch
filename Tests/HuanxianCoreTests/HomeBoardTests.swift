import XCTest
@testable import HuanxianCore

final class HomeBoardTests: XCTestCase {
    func testHomePageKeepsAnalysisAndLogsOffTheMainSurface() {
        let page = HomeBoard.page(snapshot: sampleSnapshot(), report: sampleReport(label: "小火箭"))
        XCTAssertEqual(page.actions, ["选择线路", "测速", "刷新", "详细分析", "网址检测"])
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
        XCTAssertTrue(page.actions.contains("详细分析"))
        let detail = HomeBoard.detail(snapshot: snapshot, report: report)
        XCTAssertEqual(detail.title, "详细分析")
        XCTAssertEqual(detail.recommendation, page.status.recommendation)
        XCTAssertEqual(detail.recommendation, "建议切到 mihomo。mihomo 可用率 90%，中位延迟 40 ms，抖动 无，作为首选。")
        XCTAssertEqual(detail.body, AnalysisText.render(report))
        XCTAssertTrue(detail.body.contains("首选：mihomo"))
        XCTAssertFalse(page.status.recommendation.contains("本机规则，不联网"))
    }

    func testCurrentBestLineDoesNotRecommendSwitchingAway() {
        var snapshot = sampleSnapshot()
        snapshot.activeLabel = "小火箭"
        snapshot.lines[0].active = true
        let text = HomeBoard.sentence(snapshot: snapshot, report: sampleReport(label: "小火箭"))
        XCTAssertTrue(text.hasPrefix("当前 小火箭 就是分析首选。"))
        XCTAssertTrue(text.contains("中位延迟 30 ms"))
    }

    func testScoreAndLatencyAreUsedOnlyWhenAnalysisHasNoPick() {
        var report = sampleReport(label: nil)
        report.reasons = ["还没有足够的测速记录。"]
        var snapshot = sampleSnapshot()
        snapshot.lines[1].score = 80
        snapshot.lines[2].score = 80
        snapshot.lines[2].order = 0
        snapshot.lines[1].order = 2
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "建议切到 极连云，评分 80 分。")
        snapshot.lines[1].score = nil
        snapshot.lines[2].score = nil
        snapshot.lines[1].reachable = true
        snapshot.lines[1].latencyMs = 20
        snapshot.lines[0].reachable = true
        snapshot.lines[0].latencyMs = 20
        snapshot.lines[0].order = 1
        snapshot.lines[1].order = 0
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "建议切到 mihomo，延迟 20 ms。")
        snapshot.lines[0].latencyMs = nil
        snapshot.lines[0].reachable = nil
        snapshot.lines[1].latencyMs = nil
        snapshot.lines[1].reachable = nil
        XCTAssertEqual(HomeBoard.sentence(snapshot: snapshot, report: report), "还没有足够的测速记录。")
    }

    func testLineRowsShareColumnWidthsAndButtonOrder() {
        var snapshot = sampleSnapshot()
        snapshot.lines[2].paused = true
        snapshot.lines[2].pauseReason = "已暂停（3 次失败）"
        snapshot.busy = true
        let rows = HomeBoard.page(snapshot: snapshot, report: sampleReport(label: nil)).rows
        XCTAssertEqual(rows.map(\.id), ["shadowrocket", "clash", "jilianyun"])
        XCTAssertEqual(rows.map(\.nameWidth), [HomeColumn.name, HomeColumn.name, HomeColumn.name])
        XCTAssertEqual(rows.map(\.metricWidth), [HomeColumn.metric, HomeColumn.metric, HomeColumn.metric])
        XCTAssertEqual(rows.map(\.markWidth), [HomeColumn.mark, HomeColumn.mark, HomeColumn.mark])
        XCTAssertEqual(rows.map(\.mark), ["当前", "", ""])
        XCTAssertEqual(rows.map(\.metric), ["30 ms", "未测", "暂停"])
        let titles = HomeButtonKind.allCases.map(\.rawValue)
        for row in rows {
            XCTAssertEqual(row.buttons.map(\.title), titles)
            XCTAssertEqual(row.buttons.map(\.width), Array(repeating: HomeColumn.button, count: titles.count))
            XCTAssertEqual(row.buttons.map(\.visible), titles.map { $0 != "取消暂停" || row.id == "jilianyun" })
        }
        XCTAssertEqual(rows[0].buttons.first { $0.title == "切换" }?.enabled, false)
        XCTAssertEqual(rows[1].buttons.first { $0.title == "切换" }?.enabled, false)
        XCTAssertEqual(rows[1].buttons.first { $0.title == "启动" }?.identifier, "start:clash")
        XCTAssertEqual(rows[2].buttons.first { $0.title == "取消暂停" }?.visible, true)
        XCTAssertEqual(rows[2].tooltip.contains("已暂停（3 次失败）"), true)
        XCTAssertEqual(
            HomeColumn.windowWidth,
            HomeColumn.inset * 2
                + HomeColumn.listPad * 2
                + HomeColumn.rowPad * 2
                + HomeColumn.name + HomeColumn.metric + HomeColumn.mark
                + HomeColumn.button * titles.count
                + HomeColumn.gap * (titles.count + 2)
        )
        XCTAssertGreaterThanOrEqual(HomeColumn.windowWidth, 922)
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
        XCTAssertGreaterThanOrEqual(placed.width, 922)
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
            lines: [], lastOutput: "", autoExplanation: "", detail: ""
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
        XCTAssertEqual(HomeColumn.accentActions, ["测速", "详细分析"])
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
        detail: ""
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
