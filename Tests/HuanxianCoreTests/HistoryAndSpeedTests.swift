import XCTest
@testable import HuanxianCore

final class HistoryAndSpeedTests: XCTestCase {
    func testTimelineMergesNewestFirstAndFiltersByKindAndLine() {
        let older = Date(timeIntervalSince1970: 1_800_000_000)
        let newer = older.addingTimeInterval(60)
        let switches = [
            SwitchLogEntry(
                id: "1",
                at: newer,
                source: "window",
                sourceLabel: "手动·窗口",
                fromClient: "shadowrocket",
                toClient: "clash",
                reason: "从主窗口切换",
                ok: true,
                exitCode: 0,
                output: ""
            ),
        ]
        let detects = [
            DetectRecord(at: older, active: "shadowrocket", healthy: true),
            DetectRecord(at: newer.addingTimeInterval(30), active: "shadowrocket", healthy: false),
        ]
        let scores = [
            Scorecard(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", score: 100, band: "通", averageLatencyMs: 40, googleUp: true, youtubeUp: true, githubUp: 2, githubTotal: 2, aiUp: 6, aiTotal: 6, sites: [], at: older),
            Scorecard(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", score: 50, band: "断", averageLatencyMs: 40, googleUp: true, youtubeUp: true, githubUp: 2, githubTotal: 2, aiUp: 6, aiTotal: 6, sites: [], at: newer.addingTimeInterval(90)),
        ]
        let notes = [
            HistoryNote(at: newer.addingTimeInterval(120), clientID: "clash", title: "mihomo 已暂停", detail: "已暂停（3 次失败）"),
        ]
        let labels = ["shadowrocket": "小火箭", "clash": "mihomo"]
        let merged = HistoryTimeline.merge(switches: switches, detects: detects, scores: scores, notes: notes, labels: labels)
        XCTAssertEqual(merged.first?.title, "mihomo 已暂停")
        XCTAssertTrue(merged.contains { $0.kind == .switched && $0.title.contains("小火箭") && $0.title.contains("mihomo") })
        XCTAssertTrue(merged.contains { $0.kind == .disconnect && $0.title.contains("断线") })
        XCTAssertTrue(merged.contains { $0.kind == .score && $0.detail.contains("100 → 50") })
        let onlySwitch = HistoryTimeline.filter(merged, kind: .switches, clientID: nil)
        XCTAssertEqual(onlySwitch.map(\.kind), [.switched])
        let clashOnly = HistoryTimeline.filter(merged, kind: .all, clientID: "clash")
        XCTAssertFalse(clashOnly.contains { $0.kind == .disconnect && $0.clientID == "shadowrocket" })
        XCTAssertTrue(clashOnly.contains { $0.kind == .switched })
        let summary = HistoryTimeline.summary(onlySwitch)
        XCTAssertTrue(summary.contains("切换"))
        XCTAssertFalse(summary.contains("断线"))
    }

    func testDownloadRateFormatsAndRejectsANonLoopbackProxy() {
        XCTAssertEqual(DownloadRate.format(12_400_000), "12.4 MB/s")
        XCTAssertEqual(DownloadRate.format(850_000), "850 KB/s")
        XCTAssertEqual(DownloadRate.format(nil), "—")
        XCTAssertEqual(DownloadRate.bytesPerSecond(bytes: 1_500_000, seconds: 3), 500_000)
        XCTAssertNil(DownloadRate.bytesPerSecond(bytes: 0, seconds: 3))
        XCTAssertTrue(DownloadRate.accepts(host: "127.0.0.1"))
        XCTAssertFalse(DownloadRate.accepts(host: "8.8.8.8"))
        let rejected = ProxyDownloadMeasurer().measure(client: "clash", host: "10.0.0.2", port: 7890, proxyProtocol: .http)
        XCTAssertNil(rejected.bytesPerSecond)
        XCTAssertEqual(rejected.error, "下载测速只走 127.0.0.1")
        XCTAssertEqual(rejected.bytes, 0)
    }

    func testManualSpeedtestShowsTheMeasuredDownloadAndTickDoesNot() {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let meter = FakeDownload()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            download: meter
        )
        XCTAssertEqual(HomeBoard.speedText(engine.snapshot().lines[0]), "—")
        _ = engine.tick()
        XCTAssertTrue(meter.hosts.isEmpty)
        _ = engine.speedtest()
        XCTAssertEqual(meter.hosts, ["127.0.0.1"])
        XCTAssertEqual(meter.ports, [7890])
        XCTAssertEqual(HomeBoard.speedText(engine.snapshot().lines[0]), "12.4 MB/s")
    }

    func testTelegramRetrySucceedsOnTheSecondAttemptAndFailsOnlyWhenBothMiss() {
        let target = CheckTarget(id: "telegram-api", group: .telegram, url: "https://api.telegram.org")
        let recovered = ScriptedChecker(results: [
            SiteSample(target: target, status: nil, latencyMs: nil, error: "timed out"),
            SiteSample(target: target, status: 302, latencyMs: 2100, error: nil),
        ])
        let up = SiteProbe.check(recovered, target: target, proxyPort: 1082, proxyProtocol: .socks, timeout: 5)
        XCTAssertTrue(up.outcome.up)
        XCTAssertEqual(up.status, 302)
        XCTAssertEqual(recovered.calls, 2)
        XCTAssertEqual(recovered.timeouts, [8, 8])

        let missed = ScriptedChecker(results: [
            SiteSample(target: target, status: nil, latencyMs: nil, error: "timed out"),
            SiteSample(target: target, status: nil, latencyMs: nil, error: "timed out"),
        ])
        let down = SiteProbe.check(missed, target: target, proxyPort: 1082, proxyProtocol: .socks, timeout: 5)
        XCTAssertFalse(down.outcome.up)
        XCTAssertEqual(missed.calls, 2)

        let google = CheckTarget(id: "google", group: .google, url: "https://www.google.com/generate_204")
        let once = ScriptedChecker(results: [
            SiteSample(target: google, status: nil, latencyMs: nil, error: "timed out"),
            SiteSample(target: google, status: 204, latencyMs: 20, error: nil),
        ])
        let googleSample = SiteProbe.check(once, target: google, proxyPort: 1082, proxyProtocol: .socks, timeout: 5)
        XCTAssertFalse(googleSample.outcome.up)
        XCTAssertEqual(once.calls, 1)
        XCTAssertEqual(once.timeouts, [5])
    }
}

private final class FakeDownload: DownloadMeasuring {
    var hosts: [String] = []
    var ports: [Int] = []
    func measure(client: String, host: String, port: Int, proxyProtocol: ProxyProtocol) -> DownloadSample {
        hosts.append(host)
        ports.append(port)
        _ = (client, proxyProtocol)
        return DownloadSample(client: client, bytes: 1_500_000, seconds: 0.121, bytesPerSecond: 12_400_000, error: nil)
    }
}

private final class ScriptedChecker: SiteChecking {
    private let lock = NSLock()
    private var results: [SiteSample]
    private var storedCalls = 0
    private var storedTimeouts: [TimeInterval] = []
    init(results: [SiteSample]) { self.results = results }
    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCalls
    }
    var timeouts: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return storedTimeouts
    }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        lock.lock()
        storedCalls += 1
        storedTimeouts.append(timeout)
        let next = results.isEmpty ? nil : results.removeFirst()
        lock.unlock()
        _ = (target, proxyPort, proxyProtocol)
        return next ?? SiteSample(target: target, status: nil, latencyMs: nil, error: "empty")
    }
}
