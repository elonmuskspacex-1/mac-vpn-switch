import XCTest
@testable import HuanxianCore

final class MonitorTests: XCTestCase {
    func testHealthStatesDoNotPretendUntestedOrStaleIsUp() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stale = now.addingTimeInterval(-120)
        let fresh = now.addingTimeInterval(-10)
        let lines = [
            status("a", "未测", reachable: nil, at: nil, running: nil, run: ""),
            status("b", "过期", reachable: true, at: stale, running: true, run: "运行中"),
            status("c", "离线", reachable: nil, at: nil, running: false, run: "未运行"),
            status("d", "通过", reachable: true, at: fresh, running: true, run: "运行中"),
            status("e", "失败", reachable: false, at: fresh, running: true, run: "运行中"),
        ]
        let report = MonitorBoard.make(lines: lines, checkedAt: [:], now: now, staleAfter: 60, notification: "unknown")
        XCTAssertEqual(report.lines.map(\.health), ["untested", "stale", "offline", "fresh", "offline"])
        XCTAssertEqual(report.lines.map(\.up), [nil, nil, false, true, false])
        XCTAssertFalse(report.aiCalled)
        XCTAssertTrue(report.summary.contains("系统通知权限尚未确认"))
        XCTAssertFalse(report.summary.contains("http"))
    }

    func testFreshLowScoreIsMeasuredButNotUp() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var line = status("a", "低分", reachable: nil, at: nil, running: true, run: "运行中")
        line.score = 40
        let report = MonitorBoard.make(
            lines: [line],
            checkedAt: ["a": now],
            now: now,
            staleAfter: 60,
            notification: "denied"
        )
        XCTAssertEqual(report.lines[0].health, "fresh")
        XCTAssertEqual(report.lines[0].up, false)
        XCTAssertTrue(report.summary.contains("系统通知未授权"))
    }

    func testScrubDropsLinksAndTokens() {
        let cleaned = MonitorText.scrub("看 https://example.com/sub?token=abc Bearer secret")
        XCTAssertFalse(cleaned.contains("http"))
        XCTAssertFalse(cleaned.contains("Bearer"))
        XCTAssertTrue(cleaned.contains("[链接已省略]"))
    }

    func testJournalIsBoundedAndWakeDoesNotReplay() {
        var records: [MonitorRecord] = []
        let start = Date(timeIntervalSince1970: 1_900_000_000)
        for index in 0..<(MonitorBoard.maxRecords + 20) {
            records.append(MonitorRecord(at: start.addingTimeInterval(Double(index)), summary: "在看", anomalyIDs: []))
        }
        records.append(MonitorRecord(at: start.addingTimeInterval(-MonitorBoard.retain - 10), summary: "旧", anomalyIDs: []))
        let kept = MonitorBoard.trim(records, now: start.addingTimeInterval(Double(MonitorBoard.maxRecords + 20)))
        XCTAssertEqual(kept.count, MonitorBoard.maxRecords)
        XCTAssertFalse(kept.contains { $0.summary == "旧" })
        let page = MonitorBoard.page(kept, limit: 100, before: kept.last?.at)
        XCTAssertLessThanOrEqual(page.count, MonitorBoard.pageLimit)
        XCTAssertTrue(page.allSatisfy { $0.at < kept.last!.at })
    }

    func testReadDoesNotProbeSwitchOrCallAI() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let box = Box(now)
        let sites = CountSites()
        let native = QuietNative()
        let transport = FakeTransport()
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            env: ["HUANXIAN_FORBID_SWITCH": "1"],
            transport: transport,
            sites: sites,
            native: native
        )
        engine.noteWake()
        _ = engine.tick()
        let checks = sites.checks
        let proxies = native.proxies
        let posts = transport.calls.count
        let pauses = engine.pauseState(clientID: "jilianyun")
        let token = engine.apiToken()
        let denied = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/monitor", headers: [:], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(denied.status, 401)
        let ok = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/monitor", headers: ["authorization": "Bearer \(token)"], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(ok.status, 200)
        let text = String(data: ok.body, encoding: .utf8) ?? ""
        XCTAssertFalse(text.contains(token))
        XCTAssertFalse(text.contains("http://"))
        XCTAssertFalse(text.contains("https://"))
        let status = try JSONCoders.decoder().decode(MonitorStatus.self, from: ok.body)
        XCTAssertFalse(status.aiCalled)
        XCTAssertEqual(sites.checks, checks)
        XCTAssertEqual(native.proxies, proxies)
        XCTAssertEqual(transport.calls.count, posts)
        XCTAssertEqual(engine.pauseState(clientID: "jilianyun").nextProbeAt, pauses.nextProbeAt)
        let before = engine.monitorPage(limit: 20, before: nil).records.count
        engine.noteWake()
        box.now = box.now.addingTimeInterval(3 * 60 * 60)
        _ = engine.tick()
        XCTAssertEqual(engine.monitorPage(limit: 50, before: nil).records.count, before + 1)
    }

    func testMonitorReadIsAuthenticatedLimitedAndValidated() {
        let engine = makeMonitorEngine()
        let token = engine.apiToken()
        var allowed = 0
        for _ in 0..<MonitorBoard.readLimit {
            let response = APIRouter.response(
                to: HTTPRequest(method: "GET", path: "/v1/monitor", headers: ["authorization": "Bearer \(token)"], body: Data()),
                engine: engine,
                token: token
            )
            if response.status == 200 { allowed += 1 }
        }
        XCTAssertEqual(allowed, MonitorBoard.readLimit)
        let limited = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/monitor", headers: ["authorization": "Bearer \(token)"], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(limited.status, 429)
        let other = makeMonitorEngine()
        let otherToken = other.apiToken()
        let badLimit = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/monitor/log", query: ["limit": "0"], headers: ["authorization": "Bearer \(otherToken)"], body: Data()),
            engine: other,
            token: otherToken
        )
        XCTAssertEqual(badLimit.status, 400)
        let badBefore = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/monitor/log", query: ["before": "tomorrow"], headers: ["authorization": "Bearer \(otherToken)"], body: Data()),
            engine: other,
            token: otherToken
        )
        XCTAssertEqual(badBefore.status, 400)
    }
}

private func makeMonitorEngine() -> Engine {
    let dir = makeTempDir()
    ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
    return Engine(
        scripts: FakeCtl(fields: [:]),
        prober: FakeProber(),
        paths: AppPaths(root: dir),
        env: ["HUANXIAN_FORBID_SWITCH": "1"]
    )
}

private func status(_ id: String, _ label: String, reachable: Bool?, at: Date?, running: Bool?, run: String) -> LineStatus {
    var line = LineStatus(id: id, label: label, port: 1, apiPort: nil, active: false, latencyMs: nil, reachable: reachable, probedAt: at)
    line.running = running
    line.runState = run
    return line
}

private final class QuietNative: NativeControlling {
    var proxies = 0
    func readSystem() -> SystemView { SystemView() }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        proxies += 1
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
}

private final class CountSites: SiteChecking {
    private let counter = LockedCounter()
    var checks: Int { counter.value }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        counter.increment()
        return SiteSample(target: target, status: 204, latencyMs: 20, error: nil)
    }
}
