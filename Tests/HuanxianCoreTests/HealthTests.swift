import Foundation
import XCTest
@testable import HuanxianCore

final class HealthTests: XCTestCase {
    func testScoreBandsAndStatusCodes() {
        XCTAssertTrue(CheckCatalog.isUp(status: 200))
        XCTAssertTrue(CheckCatalog.isUp(status: 204))
        XCTAssertTrue(CheckCatalog.isUp(status: 302))
        XCTAssertFalse(CheckCatalog.isUp(status: 201))
        XCTAssertFalse(CheckCatalog.isUp(status: 404))
        XCTAssertFalse(CheckCatalog.isUp(status: 500))
        let full = ScoreRules.card(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", sites: all(up: true), at: Date())
        XCTAssertEqual(full.score, 100)
        XCTAssertEqual(full.band, "通")
        var sites = all(up: true)
        sites[0] = SiteOutcome(id: "google", group: .google, up: false, latencyMs: nil)
        let partial = ScoreRules.card(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", sites: sites, at: Date())
        XCTAssertEqual(partial.score, 88)
        XCTAssertEqual(partial.band, "部分通")
        let down = ScoreRules.card(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", sites: all(up: false), at: Date())
        XCTAssertEqual(down.score, 0)
        XCTAssertEqual(down.band, "断")
        XCTAssertEqual(CheckCatalog.throughProxy.count, 12)
        XCTAssertEqual(CheckCatalog.throughProxy.filter { $0.group == .telegram }.map(\.id), ["telegram-api", "telegram-web"])
    }

    func testTelegramDownScoresFiftyAndSwitchesAfterThreeFailures() {
        var sites = all(up: true)
        for index in sites.indices where sites[index].group == .telegram {
            sites[index] = SiteOutcome(id: sites[index].id, group: .telegram, up: false, latencyMs: nil, status: nil)
        }
        let broken = ScoreRules.card(key: LineKey(clientID: "clash"), label: "mihomo", clientLabel: "mihomo", sites: sites, at: Date())
        XCTAssertEqual(broken.score, 50)
        XCTAssertEqual(broken.band, "断")
        XCTAssertLessThan(broken.score, HealthConfig.standard.downScore)
        let redirected = SiteSample(
            target: CheckTarget(id: "telegram-web", group: .telegram, url: "https://web.telegram.org"),
            status: 302,
            latencyMs: 40,
            error: nil
        )
        XCTAssertTrue(redirected.outcome.up)
        XCTAssertEqual(redirected.outcome.status, 302)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let backup = card("shadowrocket", score: 100, latency: 40)
        let action = HealthPolicy.decide(input(now: now, current: broken, backups: [backup], history: [broken, broken, broken]))
        guard case .switchTo(let key, let reason) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(key.clientID, "shadowrocket")
        XCTAssertTrue(reason.contains("Telegram"))
        let once = HealthPolicy.decide(input(now: now, current: broken, backups: [backup], history: [broken]))
        guard case .hold = once else { return XCTFail("\(once)") }
    }

    func testTieBreakPrefersLowerLatencyThenMihomo() {
        let slow = card("shadowrocket", score: 100, latency: 200)
        let fast = card("jilianyun", score: 100, latency: 40)
        XCTAssertEqual(ScoreRules.rank([slow, fast]).first?.key.clientID, "jilianyun")
        let clash = card("clash", score: 100, latency: 80)
        let rocket = card("shadowrocket", score: 100, latency: 80)
        XCTAssertEqual(ScoreRules.rank([rocket, clash]).first?.key.clientID, "clash")
    }

    func testStrikesSwitchAndLocalOutageDoesNot() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let bad = card("clash", score: 10, latency: nil)
        let good = card("shadowrocket", score: 100, latency: 50)
        var history = Array(repeating: bad, count: 3)
        history[2] = bad
        let action = HealthPolicy.decide(input(now: now, current: bad, backups: [good], history: history))
        guard case .switchTo(let key, let reason) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(key.clientID, "shadowrocket")
        XCTAssertTrue(reason.contains("60"))
        let offline = HealthPolicy.decide(input(now: now, current: bad, backups: [good], history: history, local: false))
        guard case .notify(let text) = offline else { return XCTFail("\(offline)") }
        XCTAssertTrue(text.contains("本地网络"))
    }

    func testManualHoldBlocksGapButNotOutage() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let current = card("clash", score: 70, latency: 100)
        let better = card("shadowrocket", score: 100, latency: 40)
        let held = HealthPolicy.decide(input(
            now: now,
            current: current,
            backups: [better],
            history: [current],
            holdUntil: now.addingTimeInterval(1000),
            gapSince: now.addingTimeInterval(-180)
        ))
        guard case .hold = held else { return XCTFail("\(held)") }
        let broken = card("clash", score: 0, latency: nil)
        let leave = HealthPolicy.decide(input(
            now: now,
            current: broken,
            backups: [better],
            history: [broken, broken, broken],
            holdUntil: now.addingTimeInterval(1000)
        ))
        guard case .switchTo(let key, _) = leave else { return XCTFail("\(leave)") }
        XCTAssertEqual(key.clientID, "shadowrocket")
    }

    func testThreeMinuteGapAndBurstStillSwitches() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let bad = card("clash", score: 0, latency: nil)
        let good = card("jilianyun", score: 100, latency: 30)
        let cooling = HealthPolicy.decide(input(
            now: now,
            current: bad,
            backups: [good],
            history: [bad, bad, bad],
            lastAuto: now.addingTimeInterval(-60)
        ))
        guard case .hold(let text) = cooling else { return XCTFail("\(cooling)") }
        XCTAssertTrue(text.contains("3 分钟"))
        let burst = HealthPolicy.decide(input(
            now: now,
            current: bad,
            backups: [good],
            history: [bad, bad, bad],
            switches: [now.addingTimeInterval(-500), now.addingTimeInterval(-400), now.addingTimeInterval(-300)]
        ))
        guard case .switchTo(let key, let reason) = burst else { return XCTFail("\(burst)") }
        XCTAssertEqual(key.clientID, "jilianyun")
        XCTAssertTrue(reason.contains("10 分钟"))
    }

    func testScheduleAndParallelLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(HealthPolicy.due(isCurrent: true, lastCheck: nil, now: now, force: false, slowed: false, allDown: false))
        XCTAssertFalse(HealthPolicy.due(isCurrent: false, lastCheck: now.addingTimeInterval(-60), now: now, force: false, slowed: false, allDown: false))
        XCTAssertTrue(HealthPolicy.due(isCurrent: false, lastCheck: now.addingTimeInterval(-301), now: now, force: false, slowed: false, allDown: false))
        XCTAssertTrue(HealthPolicy.due(isCurrent: true, lastCheck: now.addingTimeInterval(-10), now: now, force: true, slowed: false, allDown: false))
        let values = ParallelWork.run(items: Array(0..<20), limit: 6) { $0 * 2 }
        XCTAssertEqual(values.sorted(), Array(0..<20).map { $0 * 2 })
        let controller = ClashAPIController(env: ["HUANXIAN_FORBID_SWITCH": "1"])
        let blocked = controller.select(port: 9090, secret: nil, group: "GLOBAL", node: "n1")
        XCTAssertEqual(blocked.code, 126)
        XCTAssertTrue(blocked.stderr.contains("forbidden"))
        XCTAssertFalse(ScoreRules.improved(card("a", score: 40, latency: 10), comparedTo: card("b", score: 80, latency: 10)))
    }

    private func all(up: Bool) -> [SiteOutcome] {
        CheckCatalog.throughProxy.map { target in
            SiteOutcome(id: target.id, group: target.group, up: up, latencyMs: up ? 80 : nil)
        }
    }

    private func card(_ id: String, score: Int, latency: Int?) -> Scorecard {
        Scorecard(
            key: LineKey(clientID: id),
            label: id,
            clientLabel: id,
            score: score,
            band: ScoreRules.band(for: score),
            averageLatencyMs: latency,
            googleUp: score >= 60,
            youtubeUp: score >= 60,
            githubUp: score >= 60 ? 2 : 0,
            githubTotal: 2,
            aiUp: score >= 60 ? 6 : 0,
            aiTotal: 6,
            sites: [],
            at: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func input(
        now: Date,
        current: Scorecard,
        backups: [Scorecard],
        history: [Scorecard],
        local: Bool = true,
        lastAuto: Date? = nil,
        switches: [Date] = [],
        holdUntil: Date? = nil,
        gapSince: Date? = nil
    ) -> HealthInput {
        HealthInput(
            now: now,
            autoEnabled: true,
            localNetworkUp: local,
            current: current,
            backups: backups,
            currentHistory: history,
            lastAutoSwitchAt: lastAuto ?? switches.last,
            autoSwitchTimes: switches,
            manualHoldUntil: holdUntil,
            pinnedKey: nil,
            gapSince: gapSince,
            slowed: false
        )
    }
}

final class EngineHealthTests: XCTestCase {
    func testLowScoreSwitchesThroughSharedEngine() {
        let dir = makeTempDir()
        ClientCatalog.save(scriptPreset(path: "/tmp/test-ctl.sh"), to: AppPaths(root: dir).clients)
        let ctl = FakeCtl(fields: ["ACTIVE": "clash", "HEALTHY": "1", "PROXY": "http://127.0.0.1:7890"])
        let sites = ScriptedSites()
        let box = Box(Date(timeIntervalSince1970: 1_800_000_000))
        let engine = Engine(
            scripts: ctl,
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            env: [:],
            sites: sites
        )
        _ = engine.tick()
        box.now = box.now.addingTimeInterval(40)
        _ = engine.tick()
        box.now = box.now.addingTimeInterval(40)
        let (_, events) = engine.tick()
        XCTAssertEqual(ctl.switchCalls(), ["switch shadowrocket"])
        XCTAssertTrue(events.contains { $0.key == "switched" })
        XCTAssertEqual(engine.snapshot().lines.first { $0.id == "shadowrocket" }?.score, 100)
        XCTAssertTrue(ctl.calls.filter { $0 == "activate" }.isEmpty)
    }
}

private final class ScriptedSites: SiteChecking {
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        if target.group == .local {
            return SiteSample(target: target, status: 200, latencyMs: 20, error: nil)
        }
        let up = proxyPort == 1082
        return SiteSample(target: target, status: up ? 204 : 599, latencyMs: up ? 30 : nil, error: up ? nil : "不通")
    }
}
