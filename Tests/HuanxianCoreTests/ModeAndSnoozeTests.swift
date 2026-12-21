import XCTest
@testable import HuanxianCore

final class ModeAndSnoozeTests: XCTestCase {
    func testMinorityOutagesDoNotCountAndRecoveryClearsTheStreak() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let telegramOnly = scored(down: ["telegram-api", "telegram-web"])
        let twoAI = scored(down: ["chatgpt", "claude"])
        XCTAssertGreaterThanOrEqual(telegramOnly.score, 60)
        XCTAssertNotEqual(telegramOnly.band, "断")
        XCTAssertGreaterThanOrEqual(twoAI.score, 60)
        let backup = scored(down: [], id: "shadowrocket")
        let holdTelegram = HealthPolicy.decide(input(now: now, current: telegramOnly, backup: backup, history: [telegramOnly, telegramOnly, telegramOnly]))
        guard case .hold = holdTelegram else { return XCTFail("\(holdTelegram)") }
        let holdAI = HealthPolicy.decide(input(now: now, current: twoAI, backup: backup, history: [twoAI, twoAI, twoAI]))
        guard case .hold = holdAI else { return XCTFail("\(holdAI)") }

        let half = scored(down: ["google", "youtube", "github", "github-api", "telegram-api", "telegram-web", "chatgpt"])
        XCTAssertLessThan(half.score, 60)
        let recovered = scored(down: ["google"])
        let reset = HealthPolicy.decide(input(now: now, current: half, backup: backup, history: [half, half, recovered, half, half]))
        guard case .hold = reset else { return XCTFail("\(reset)") }
        let switched = HealthPolicy.decide(input(now: now, current: half, backup: backup, history: [half, half, half]))
        guard case .switchTo = switched else { return XCTFail("\(switched)") }
    }

    func testLocalOutageDoesNotCountOrSwitch() {
        let dir = makeTempDir()
        ClientCatalog.save(nativeClients(), to: AppPaths(root: dir).clients)
        let sites = LocalDownSites()
        let native = ModeNative()
        native.view = SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7890, listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 1082, process: "Shadowrocket")])
        let box = Box(Date(timeIntervalSince1970: 1_900_000_000))
        let engine = Engine(scripts: FakeCtl(fields: [:]), prober: FakeProber(), paths: AppPaths(root: dir), clock: { box.now }, sites: sites, native: native, linger: { _ in })
        _ = engine.setAuto(true)
        for _ in 0..<3 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(40)
        }
        XCTAssertGreaterThanOrEqual(sites.localChecks, 2)
        XCTAssertTrue(native.started.isEmpty)
        XCTAssertFalse(engine.pauseState(clientID: "clash").paused)
        XCTAssertNotEqual(engine.snapshot().active, "shadowrocket")
    }

    func testModesNeedTheirOwnStreakAndSmartAvoidsFlipFlop() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let bad = scored(down: ["google", "youtube", "github", "github-api", "telegram-api", "telegram-web", "chatgpt"])
        let good = scored(down: [], id: "shadowrocket")
        let two = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: [bad, bad], mode: .fast))
        guard case .switchTo = two else { return XCTFail("\(two)") }
        let standardEarly = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: [bad, bad], mode: .standard))
        guard case .hold = standardEarly else { return XCTFail("\(standardEarly)") }
        let steadyEarly = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: [bad, bad, bad, bad], mode: .steady))
        guard case .hold = steadyEarly else { return XCTFail("\(steadyEarly)") }
        let steady = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: Array(repeating: bad, count: 5), mode: .steady))
        guard case .switchTo = steady else { return XCTFail("\(steady)") }

        let allDown = scored(down: CheckCatalog.throughProxy.map(\.id))
        let smartAll = HealthPolicy.decide(input(now: now, current: allDown, backup: good, history: [allDown, allDown, allDown], mode: .smart))
        guard case .switchTo = smartAll else { return XCTFail("\(smartAll)") }
        let smartPartialEarly = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: Array(repeating: bad, count: 4), mode: .smart))
        guard case .hold = smartPartialEarly else { return XCTFail("\(smartPartialEarly)") }
        let cooled = HealthPolicy.decide(input(now: now, current: bad, backup: good, history: Array(repeating: bad, count: 5), mode: .smart, lastAuto: now.addingTimeInterval(-60)))
        guard case .hold(let text) = cooled else { return XCTFail("\(cooled)") }
        XCTAssertTrue(text.contains("3 分钟"))
        let deadBackup = scored(down: CheckCatalog.throughProxy.map(\.id), id: "shadowrocket")
        let nowhere = HealthPolicy.decide(input(now: now, current: bad, backup: deadBackup, history: [bad, bad, bad], mode: .standard))
        guard case .retestSoon = nowhere else { return XCTFail("\(nowhere)") }
    }

    func testSnoozeStopsStartsAndDoesNotStealBack() {
        let dir = makeTempDir()
        ClientCatalog.save(nativeClients(), to: AppPaths(root: dir).clients)
        let native = ModeNative()
        native.view = SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082, listeners: [PortListener(port: 1082, process: "Shadowrocket")])
        native.services = [VPNService(id: "Shadowrocket", connected: true, shadowrocket: true)]
        let box = Box(Date(timeIntervalSince1970: 1_900_000_000))
        let engine = Engine(scripts: FakeCtl(fields: [:]), prober: ReachableProber(), paths: AppPaths(root: dir), clock: { box.now }, env: [:], native: native, linger: { _ in })
        XCTAssertTrue(engine.startSnooze(minutes: 10).contains("10"))
        XCTAssertEqual(native.stopped, ["Shadowrocket"])
        XCTAssertTrue(engine.snoozeStatus().active)
        box.now = box.now.addingTimeInterval(10 * 60)
        _ = engine.tick()
        XCTAssertEqual(native.started, ["Shadowrocket"])
        XCTAssertFalse(engine.snoozeStatus().active)

        XCTAssertTrue(engine.startSnooze(minutes: 30).contains("30"))
        native.view = SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7890, listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 1082, process: "Shadowrocket")])
        _ = engine.switchLine("clash", source: .window, reason: nil)
        XCTAssertTrue(engine.snoozeStatus().switchedAway)
        let starts = native.started.count
        box.now = box.now.addingTimeInterval(30 * 60)
        _ = engine.tick()
        XCTAssertEqual(native.started.count, starts)
        XCTAssertTrue(engine.logsText().contains("没有抢回") || engine.historySummary().contains("没有抢回"))

        let blocked = Engine(scripts: FakeCtl(fields: [:]), prober: FakeProber(), paths: AppPaths(root: makeTempDir()), env: ["HUANXIAN_FORBID_SWITCH": "1"], native: native)
        XCTAssertEqual(blocked.startSnooze(minutes: 60), "禁止切换")
        XCTAssertEqual(engine.startSnooze(minutes: 45).contains("45"), true)
        let cancelled = engine.cancelSnooze()
        XCTAssertFalse(engine.snoozeStatus().active)
        XCTAssertTrue(cancelled.contains("拉起") || cancelled.contains("取消") || cancelled.contains("抢回"))
    }

    func testSmartModeRestartsShadowrocketWithoutStealingAHealthyLine() {
        let dir = makeTempDir()
        ClientCatalog.save(nativeClients(), to: AppPaths(root: dir).clients)
        let native = ModeNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082,
            listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 1082, process: "Shadowrocket")],
            records: [ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp")]
        )
        let sites = SplitSites()
        let box = Box(Date(timeIntervalSince1970: 1_900_000_000))
        let engine = Engine(scripts: FakeCtl(fields: [:]), prober: ReachableProber(), paths: AppPaths(root: dir), clock: { box.now }, env: [:], sites: sites, native: native, linger: { _ in })
        _ = engine.setSwitchMode(.smart)
        _ = engine.setAuto(true)
        for _ in 0..<4 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(50)
        }
        XCTAssertEqual(engine.snapshot().active, "clash", engine.snapshot().detail)
        let startsBefore = native.started.count
        box.now = box.now.addingTimeInterval(30 * 60)
        sites.rocketUp = true
        _ = engine.tick()
        XCTAssertGreaterThan(native.started.count, startsBefore)
        XCTAssertEqual(engine.snapshot().active, "clash")

        sites.rocketUp = false
        sites.clashUp = false
        let rescueBefore = native.started.count
        engine.noteWake()
        _ = engine.tick()
        XCTAssertGreaterThan(native.started.count, rescueBefore)
        let again = native.started.count
        box.now = box.now.addingTimeInterval(60)
        _ = engine.tick()
        XCTAssertEqual(native.started.count, again)
    }

    private func scored(down: [String], id: String = "clash") -> Scorecard {
        let sites = CheckCatalog.throughProxy.map { target in
            SiteOutcome(id: target.id, group: target.group, up: !down.contains(target.id), latencyMs: down.contains(target.id) ? nil : 40)
        }
        return ScoreRules.card(key: LineKey(clientID: id), label: id, clientLabel: id, sites: sites, at: Date(timeIntervalSince1970: 1_900_000_000))
    }

    private func input(now: Date, current: Scorecard, backup: Scorecard, history: [Scorecard], mode: SwitchMode = .standard, lastAuto: Date? = nil) -> HealthInput {
        HealthInput(
            now: now, autoEnabled: true, localNetworkUp: true, current: current, backups: [backup], currentHistory: history,
            lastAutoSwitchAt: lastAuto, autoSwitchTimes: [], manualHoldUntil: nil, pinnedKey: nil, gapSince: nil, slowed: false, mode: mode
        )
    }

    private func nativeClients() -> [ClientSpec] {
        [
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .native, scriptPath: ""),
        ]
    }
}

private final class LocalDownSites: SiteChecking {
    private let counter = LockedCounter()
    var localChecks: Int { counter.value }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        if target.group == .local {
            counter.increment()
            return SiteSample(target: target, status: nil, latencyMs: nil, error: "不通")
        }
        return SiteSample(target: target, status: nil, latencyMs: nil, error: "不通")
    }
}

private final class SplitSites: SiteChecking {
    private let lock = NSLock()
    private var storedRocketUp = false
    private var storedClashUp = true
    var rocketUp: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedRocketUp }
        set { lock.lock(); storedRocketUp = newValue; lock.unlock() }
    }
    var clashUp: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedClashUp }
        set { lock.lock(); storedClashUp = newValue; lock.unlock() }
    }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        if target.group == .local { return SiteSample(target: target, status: 200, latencyMs: 10, error: nil) }
        lock.lock()
        let up = proxyPort == 1082 ? storedRocketUp : storedClashUp
        lock.unlock()
        return SiteSample(target: target, status: up ? 204 : 599, latencyMs: up ? 20 : nil, error: up ? nil : "不通")
    }
}

private final class ModeNative: NativeControlling {
    var view = SystemView()
    var services: [VPNService] = [VPNService(id: "Shadowrocket", connected: false, shadowrocket: true)]
    var stopped: [String] = []
    var started: [String] = []
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        view.httpEnabled = true
        view.httpHost = "127.0.0.1"
        view.httpPort = port
        view.httpsEnabled = true
        view.httpsHost = "127.0.0.1"
        view.httpsPort = port
        return CtlResult(code: 0, stdout: "proxy\n", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
    func vpnServices() -> [VPNService] { services }
    func stopVPN(_ service: String) -> CtlResult {
        stopped.append(service)
        services = [VPNService(id: service, connected: false, shadowrocket: true)]
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
    func startVPN(_ service: String) -> CtlResult {
        started.append(service)
        services = [VPNService(id: service, connected: true, shadowrocket: true)]
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
}

private final class ReachableProber: LatencyProbing {
    func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample {
        ProbeSample(client: client, reachable: true, latencyMs: 20, error: nil, at: Date())
    }
}
