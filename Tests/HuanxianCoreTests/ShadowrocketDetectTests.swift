import XCTest
@testable import HuanxianCore

final class ShadowrocketDetectTests: XCTestCase {
    func testHTTPProxyAndConnectedVPNCountEvenWhenLsofMissesTheRootListener() {
        let native = RocketNative()
        native.view = connectedView()
        let engine = makeEngine(native: native, sites: ProtocolSites())
        _ = engine.tick()
        let snap = engine.snapshot()
        let rocket = snap.lines.first { $0.id == "shadowrocket" }
        XCTAssertEqual(snap.active, "shadowrocket")
        XCTAssertEqual(snap.activeLabel, "小火箭")
        XCTAssertEqual(rocket?.running, true)
        XCTAssertEqual(rocket?.active, true)
        XCTAssertFalse(rocket?.scriptError.contains("客户端未连接") == true)
        XCTAssertFalse(snap.detail.contains("没有线路声明自己是当前代理"))
        XCTAssertNotEqual(snap.activeLabel, "未知")
    }

    func testRestartClearsAPersistedFailurePauseWhenTheLineIsAlreadyLive() {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .native, scriptPath: ""),
        ], to: paths.clients)
        let now = Date(timeIntervalSince1970: 2_700_000_000)
        let stale = LinePause(
            failures: 3,
            paused: true,
            reason: "客户端未连接",
            nextProbeAt: now.addingTimeInterval(30 * 60)
        )
        RuntimeState(lastSwitchAt: nil, notified: [:], pauses: ["shadowrocket": stale]).save(to: paths.state)

        let native = RocketNative()
        native.view = connectedView()
        let sites = ProtocolSites()
        let box = Box(now)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: paths,
            clock: { box.now },
            sites: sites,
            native: native,
            linger: { _ in }
        )
        XCTAssertTrue(engine.pauseState(clientID: "shadowrocket").paused)
        _ = engine.tick()
        let line = engine.snapshot().lines.first { $0.id == "shadowrocket" }
        XCTAssertEqual(engine.snapshot().active, "shadowrocket")
        XCTAssertEqual(line?.running, true)
        XCTAssertFalse(engine.pauseState(clientID: "shadowrocket").paused)
        XCTAssertEqual(engine.pauseState(clientID: "shadowrocket").banner, "")
        XCTAssertNil(engine.pauseState(clientID: "shadowrocket").nextProbeAt)
        XCTAssertFalse(sites.urls.isEmpty)
        XCTAssertGreaterThanOrEqual(line?.score ?? 0, 60)
        XCTAssertFalse(line?.paused ?? true)
    }

    func testRestartKeepsManualPauseAndSnooze() {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: paths.clients)
        let now = Date(timeIntervalSince1970: 2_700_000_000)
        RuntimeState(
            lastSwitchAt: nil,
            notified: [:],
            pauses: ["shadowrocket": PausePolicy.manual("用户暂停")]
        ).save(to: paths.state)
        let native = RocketNative()
        native.view = connectedView()
        let manual = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: paths,
            clock: { now },
            sites: ProtocolSites(),
            native: native,
            linger: { _ in }
        )
        _ = manual.tick()
        XCTAssertTrue(manual.pauseState(clientID: "shadowrocket").paused)
        XCTAssertTrue(manual.pauseState(clientID: "shadowrocket").manual)

        let snoozeDir = makeTempDir()
        let snoozePaths = AppPaths(root: snoozeDir)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: snoozePaths.clients)
        RuntimeState(
            lastSwitchAt: nil,
            notified: [:],
            pauses: ["shadowrocket": LinePause(failures: 3, paused: true, reason: "客户端未连接", nextProbeAt: now.addingTimeInterval(30 * 60))]
        ).save(to: snoozePaths.state)
        let snoozeNative = SnoozeNative()
        snoozeNative.view = connectedView()
        let snoozed = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: snoozePaths,
            clock: { now },
            env: [:],
            sites: ProtocolSites(),
            native: snoozeNative,
            linger: { _ in }
        )
        XCTAssertTrue(snoozed.startSnooze(minutes: 30).contains("30"))
        _ = snoozed.tick()
        XCTAssertTrue(snoozed.snoozeStatus().active)
        XCTAssertTrue(snoozed.pauseState(clientID: "shadowrocket").paused)
    }

    func testReconnectClearsAFailurePauseButNotAManualPause() {
        let native = RocketNative()
        native.view = SystemView(defaultInterface: "en0")
        let sites = ProtocolSites()
        sites.up = false
        let box = Box(Date(timeIntervalSince1970: 2_700_000_000))
        let engine = makeEngine(native: native, sites: sites, box: box)
        for _ in 0..<3 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(40)
        }
        XCTAssertTrue(engine.pauseState(clientID: "shadowrocket").paused)

        native.view = connectedView()
        sites.up = true
        engine.noteWake()
        _ = engine.tick()
        XCTAssertFalse(engine.pauseState(clientID: "shadowrocket").paused)
        XCTAssertGreaterThanOrEqual(engine.snapshot().lines.first { $0.id == "shadowrocket" }?.score ?? 0, 60)

        engine.pauseManually(clientID: "shadowrocket")
        native.view = connectedView()
        engine.noteWake()
        _ = engine.tick()
        XCTAssertTrue(engine.pauseState(clientID: "shadowrocket").paused)
        XCTAssertTrue(engine.pauseState(clientID: "shadowrocket").manual)
    }

    func testSiteChecksUseHTTPWhenShadowrocketPublishesHTTP1082() {
        let native = RocketNative()
        native.view = connectedView()
        let sites = ProtocolSites()
        let engine = makeEngine(native: native, sites: sites)
        engine.noteWake()
        _ = engine.tick()
        XCTAssertTrue(sites.protocols.contains(.http))
        XCTAssertFalse(sites.protocols.contains(.socks))
        XCTAssertEqual(sites.protocols.count, sites.urls.count)
        XCTAssertFalse(sites.urls.isEmpty)
        XCTAssertTrue(sites.urls.contains { $0.contains("google.com") })
        XCTAssertTrue(sites.urls.contains { $0.contains("telegram") })
    }

    private func connectedView() -> SystemView {
        SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082,
            httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 1082,
            socksEnabled: false,
            listeners: [],
            processes: [],
            defaultInterface: "utun6",
            shadowrocketConnected: true
        )
    }

    private func makeEngine(native: RocketNative, sites: ProtocolSites, box: Box? = nil) -> Engine {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let clock = box ?? Box(Date(timeIntervalSince1970: 2_700_000_000))
        return Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { clock.now },
            sites: sites,
            native: native,
            linger: { _ in }
        )
    }
}

private final class SnoozeNative: NativeControlling {
    var view = SystemView()
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
    func vpnServices() -> [VPNService] { [VPNService(id: "Shadowrocket", connected: true, shadowrocket: true)] }
    func stopVPN(_ service: String) -> CtlResult { CtlResult(code: 0, stdout: service, stderr: "") }
    func startVPN(_ service: String) -> CtlResult { CtlResult(code: 0, stdout: service, stderr: "") }
}

private final class RocketNative: NativeControlling {
    var view = SystemView()
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}

private final class ProtocolSites: SiteChecking {
    private let lock = NSLock()
    private var storedUp = true
    private var storedProtocols: [ProxyProtocol] = []
    private var storedURLs: [String] = []

    var up: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedUp
        }
        set {
            lock.lock()
            storedUp = newValue
            lock.unlock()
        }
    }

    var protocols: [ProxyProtocol] {
        lock.lock()
        defer { lock.unlock() }
        return storedProtocols
    }

    var urls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedURLs
    }

    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        lock.lock()
        if target.group != .local, let proxyProtocol {
            storedProtocols.append(proxyProtocol)
            storedURLs.append(target.url)
        }
        let reachable = storedUp
        lock.unlock()
        _ = (proxyPort, timeout)
        if target.group == .local || reachable {
            let status = target.url.contains("telegram") ? 302 : 204
            return SiteSample(target: target, status: status, latencyMs: 30, error: nil)
        }
        return SiteSample(target: target, status: nil, latencyMs: nil, error: "不通")
    }
}
