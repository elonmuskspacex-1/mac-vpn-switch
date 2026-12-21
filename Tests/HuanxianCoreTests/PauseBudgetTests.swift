import XCTest
@testable import HuanxianCore

final class PauseBudgetTests: XCTestCase {
    func testFailurePauseWaitsThirtyMinutesAndDoesNotStealAHealthyLine() {
        let now = Date(timeIntervalSince1970: 2_400_000_000)
        let harness = BudgetHarness(now: now)
        for _ in 0..<3 {
            harness.box.now = harness.box.now.addingTimeInterval(40)
            harness.engine.noteWake()
            _ = harness.engine.tick()
        }
        let paused = harness.engine.pauseState(clientID: "jilianyun")
        XCTAssertTrue(paused.paused)
        XCTAssertEqual(paused.failures, 3)
        XCTAssertFalse(paused.manual)
        let due = paused.nextProbeAt ?? now
        XCTAssertGreaterThanOrEqual(due.timeIntervalSince(harness.box.now), 29 * 60)
        let checks = harness.sites.ports.filter { $0 == 7892 }.count
        for _ in 0..<12 {
            harness.box.now = harness.box.now.addingTimeInterval(60)
            harness.engine.noteWake()
            _ = harness.engine.tick()
        }
        XCTAssertEqual(harness.engine.pauseState(clientID: "jilianyun").failures, 3)
        XCTAssertEqual(harness.sites.ports.filter { $0 == 7892 }.count, checks)
        XCTAssertFalse(harness.engine.snapshot().lines.first { $0.id == "clash" }?.paused == true)
        harness.box.now = due.addingTimeInterval(1)
        _ = harness.engine.tick()
        let after = harness.engine.pauseState(clientID: "jilianyun")
        XCTAssertTrue(after.paused)
        XCTAssertEqual(after.failures, 3)
        XCTAssertGreaterThanOrEqual((after.nextProbeAt ?? now).timeIntervalSince(harness.box.now), 29 * 60)
        let telegramRetries = CheckCatalog.throughProxy.filter { $0.group == .telegram }.count
        XCTAssertEqual(harness.sites.ports.filter { $0 == 7892 }.count, checks + CheckCatalog.throughProxy.count + telegramRetries)
        XCTAssertFalse(harness.native.proxies.contains { $0.0 == 7892 })
    }

    func testPauseSurvivesRestartAndSwitchToggles() throws {
        let now = Date(timeIntervalSince1970: 2_500_000_000)
        let dir = makeTempDir()
        let first = BudgetHarness(now: now, dir: dir)
        for _ in 0..<3 {
            first.box.now = first.box.now.addingTimeInterval(40)
            first.engine.noteWake()
            _ = first.engine.tick()
        }
        let stored = first.engine.pauseState(clientID: "jilianyun")
        _ = first.engine.setAutoManage(true)
        _ = first.engine.setAutoTun(true)
        _ = first.engine.setAuto(false)
        XCTAssertEqual(first.engine.pauseState(clientID: "jilianyun").nextProbeAt, stored.nextProbeAt)
        let revived = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { first.box.now },
            sites: first.sites,
            native: first.native
        )
        let loaded = revived.pauseState(clientID: "jilianyun")
        XCTAssertTrue(loaded.paused)
        XCTAssertEqual(loaded.failures, 3)
        XCTAssertEqual(loaded.nextProbeAt, stored.nextProbeAt)
        revived.noteWake()
        _ = revived.tick()
        XCTAssertEqual(revived.pauseState(clientID: "jilianyun").failures, 3)
        XCTAssertEqual(revived.pauseState(clientID: "jilianyun").nextProbeAt, stored.nextProbeAt)
    }

    func testConcurrentHealthChecksKeepEveryPort() {
        let sites = BudgetSites()
        let target = CheckCatalog.throughProxy[0]
        let rounds = 30
        let width = 36
        for _ in 0..<rounds {
            _ = ParallelWork.run(items: Array(repeating: 7892, count: width), limit: CheckCatalog.concurrency) { port in
                sites.check(target: target, proxyPort: port, proxyProtocol: .http, timeout: 1)
            }
        }
        XCTAssertEqual(sites.ports.count, rounds * width)
    }

    func testManualPauseIsNotRevived() {
        let now = Date(timeIntervalSince1970: 2_600_000_000)
        let harness = BudgetHarness(now: now)
        harness.engine.pauseManually(clientID: "jilianyun")
        harness.box.now = harness.box.now.addingTimeInterval(40 * 60)
        harness.engine.noteWake()
        _ = harness.engine.tick()
        let state = harness.engine.pauseState(clientID: "jilianyun")
        XCTAssertTrue(state.manual)
        XCTAssertTrue(state.paused)
        XCTAssertNil(state.nextProbeAt)
        XCTAssertFalse(harness.sites.ports.contains(7892))
        harness.engine.unpause(clientID: "jilianyun")
        XCTAssertFalse(harness.engine.pauseState(clientID: "jilianyun").paused)
    }
}

private final class BudgetHarness {
    let engine: Engine
    let sites = BudgetSites()
    let native = BudgetNative()
    let box: Box

    init(now: Date, dir: URL? = nil) {
        box = Box(now)
        let root = dir ?? makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: root).clients)
        native.view = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 7892, process: "jilianyun")],
            processes: ["mihomo", "极连云"]
        )
        let clockBox = box
        engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: root),
            clock: { clockBox.now },
            sites: sites,
            native: native
        )
    }
}

private final class BudgetSites: SiteChecking {
    private let recorded = LockedStore<Int>()
    var ports: [Int] { recorded.values }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        if let proxyPort { recorded.append(proxyPort) }
        let up = target.group == .local || proxyPort == 7890
        return SiteSample(target: target, status: up ? 204 : 599, latencyMs: up ? 20 : nil, error: up ? nil : "不通")
    }
}

private final class BudgetNative: NativeControlling {
    private let lock = NSLock()
    private var stored = SystemView()
    private let proxyStore = LockedStore<(Int, ProxyProtocol)>()
    var view: SystemView {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
    var proxies: [(Int, ProxyProtocol)] { proxyStore.values }
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        proxyStore.append((port, kind))
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
}
