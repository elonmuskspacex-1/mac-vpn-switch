import XCTest
@testable import HuanxianCore

final class ClientManageTests: XCTestCase {
    func testProxySwitchTurnsOffTheOtherProtocolAndCanRestorePAC() {
        let http = ProxyPlan.applyCommands(service: "Wi-Fi", port: 7898, kind: .http).flatMap { $0 }
        XCTAssertTrue(http.contains("-setsocksfirewallproxystate"))
        XCTAssertTrue(http.contains("off"))
        XCTAssertTrue(http.contains("-setautoproxystate"))
        let socks = ProxyPlan.applyCommands(service: "Wi-Fi", port: 1082, kind: .socks).flatMap { $0 }
        XCTAssertTrue(socks.contains("-setwebproxystate"))
        XCTAssertFalse(ProxyPlan.matches(system: SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7890, socksEnabled: true, socksHost: "127.0.0.1", socksPort: 1082), port: 7890, kind: .http))
        let saved = ProxyBackup(httpOn: false, socksOn: true, socksHost: "127.0.0.1", socksPort: 1082, pacOn: true, pacURL: "http://127.0.0.1/proxy.pac")
        let restore = ProxyPlan.restoreCommands(service: "Wi-Fi", saved: saved).flatMap { $0 }
        XCTAssertTrue(restore.contains("http://127.0.0.1/proxy.pac"))
        XCTAssertTrue(restore.contains("-setwebproxystate"))
    }

    func testMenuShowsTheLiveProxyInsteadOfTheRememberedLine() {
        let system = SystemView(socksEnabled: true, socksHost: "127.0.0.1", socksPort: 1082)
        let shown = ProxyDisplay.status(
            system: system,
            ports: ["shadowrocket": 1082, "swiftgate": 7898],
            labels: ["shadowrocket": "小火箭", "swiftgate": "SwiftGate"],
            protocols: ["shadowrocket": "socks", "swiftgate": "http"],
            rememberedID: "swiftgate",
            rememberedProxy: "127.0.0.1:7898"
        )
        XCTAssertFalse(shown.consistent)
        XCTAssertTrue(shown.note.contains("1082"))
        XCTAssertTrue(shown.note.contains("不一致"))
        XCTAssertTrue(shown.note.contains("SwiftGate"))
        XCTAssertEqual(shown.label, "小火箭")
        let unknown = ProxyDisplay.status(system: SystemView(), ports: [:], labels: [:], protocols: [:], rememberedID: "", rememberedProxy: "")
        XCTAssertEqual(unknown.label, "未知")
    }

    func testIdentityDoesNotMatchSharedKernels() {
        XCTAssertFalse(ClientManage.owns(record: ProcessRecord(pid: 1, name: "verge-mihomo", command: "/Applications/Clash Verge.app/verge-mihomo"), clientID: "clash"))
        XCTAssertFalse(ClientManage.owns(record: ProcessRecord(pid: 2, name: "core", command: "/usr/local/bin/core"), clientID: "swiftgate"))
        XCTAssertTrue(ClientManage.owns(record: ProcessRecord(pid: 3, name: "core", command: "/Applications/SwiftGate.app/Contents/MacOS/core"), clientID: "swiftgate"))
        XCTAssertTrue(ClientManage.owns(record: ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp"), clientID: "clash"))
        let packet = SystemView(
            processes: ["MacPacketTunnel"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun3",
            records: [ProcessRecord(pid: 9, name: "MacPacketTunnel", command: "/Library/SystemExtensions/MacPacketTunnel")]
        )
        let presence = ClientManage.presence(clientID: "shadowrocket", system: packet)
        XCTAssertFalse(presence.appRunning)
        XCTAssertTrue(presence.tunnelLeft)
        XCTAssertTrue(presence.text.contains("隧道"))
        XCTAssertEqual(ClientManage.launchRefusal("clash") != nil, true)
    }

    func testAutoManageOffDoesNotTouchClients() {
        let harness = Harness()
        harness.engine.setAutoManage(false)
        let attempt = harness.engine.switchLine("clash", source: .menu, reason: nil)
        XCTAssertTrue(attempt.ok)
        XCTAssertTrue(harness.apps.launches.isEmpty)
        XCTAssertTrue(harness.apps.quits.isEmpty)
        XCTAssertFalse(harness.engine.snapshot().autoTun)
        XCTAssertFalse(harness.engine.snapshot().autoManage)
    }

    func testManualAndAutoSwitchShareTheLifecycleAndStopWhenTunnelStays() {
        let harness = Harness()
        _ = harness.engine.setAutoManage(true)
        XCTAssertFalse(harness.engine.snapshot().autoTun)
        let manual = harness.engine.switchLine("clash", source: .menu, reason: nil)
        XCTAssertFalse(manual.ok)
        XCTAssertEqual(manual.error, "partial")
        XCTAssertEqual(harness.apps.quits, ["shadowrocket"])
        XCTAssertTrue(manual.message.contains("未独占") || manual.message.contains("仍在"))
        let quitsAfterManual = harness.apps.quits.count
        let blocked = harness.engine.switchLine("shadowrocket", source: .auto, reason: nil)
        XCTAssertFalse(blocked.ok)
        XCTAssertTrue(blocked.message.contains("冷却") || blocked.message.contains("cooldown") || blocked.error == "cooldown")
        XCTAssertEqual(harness.apps.quits.count, quitsAfterManual)
    }

    func testStuckTunnelStopsBeforeChangingProxy() {
        let harness = Harness()
        harness.native.view = SystemView(
            listeners: [PortListener(port: 7890, process: "mihomo", pid: 4)],
            processes: ["MacPacketTunnel", "mihomo"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [
                ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp"),
                ProcessRecord(pid: 9, name: "MacPacketTunnel", command: "/Library/SystemExtensions/MacPacketTunnel"),
            ]
        )
        _ = harness.engine.setAutoManage(true)
        let attempt = harness.engine.switchLine("clash", source: .menu, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("旧隧道无法释放"))
        XCTAssertTrue(harness.native.proxies.isEmpty)
        XCTAssertTrue(harness.apps.launches.isEmpty)
    }

    func testRestartDoesNotStartAgainWhenQuitTimesOut() {
        let harness = Harness()
        let text = harness.engine.restartClient("shadowrocket")
        XCTAssertTrue(text.contains("超时") || text.contains("仍在"))
        XCTAssertTrue(text.contains("没有再次启动") || text.contains("没有强行"))
        XCTAssertTrue(harness.apps.launches.isEmpty)
    }

    func testForbiddenLifecycleDoesNotCallTheController() {
        let harness = Harness(env: ["HUANXIAN_FORBID_SWITCH": "1"])
        XCTAssertEqual(harness.engine.startClient("swiftgate"), "禁止切换")
        XCTAssertEqual(harness.engine.quitClient("shadowrocket"), "禁止切换")
        XCTAssertEqual(harness.engine.restartClient("jilianyun"), "禁止切换")
        XCTAssertTrue(harness.apps.launches.isEmpty)
        XCTAssertTrue(harness.apps.quits.isEmpty)
    }

    func testAutoSwitchPolicyIsUnchangedByTheClientSwitch() {
        let down = PolicyInput(autoEnabled: true, active: "clash", healthy: false, consecutiveDown: 1, debounceFailures: 3, cooldownRemaining: 0, probes: [], probesAreFresh: true, recommended: nil, preferSlackMs: 80, manualPending: false)
        if case .waitDebounce = AutoPolicy.decide(down) {} else { XCTFail("连续失败还没到次数") }
        let cooled = PolicyInput(autoEnabled: true, active: "clash", healthy: false, consecutiveDown: 3, debounceFailures: 2, cooldownRemaining: 40, probes: [sample("shadowrocket", ms: 30)], probesAreFresh: true, recommended: nil, preferSlackMs: 80, manualPending: false)
        if case .cooldown = AutoPolicy.decide(cooled) {} else { XCTFail("冷却中不应选候选") }
        let none = PolicyInput(autoEnabled: true, active: "clash", healthy: false, consecutiveDown: 3, debounceFailures: 2, cooldownRemaining: 0, probes: [], probesAreFresh: true, recommended: nil, preferSlackMs: 80, manualPending: false)
        if case .noCandidate = AutoPolicy.decide(none) {} else { XCTFail("没有候选") }
        if case .hold = AutoPolicy.decide(PolicyInput(autoEnabled: false, active: "clash", healthy: false, consecutiveDown: 9, debounceFailures: 2, cooldownRemaining: 0, probes: [sample("shadowrocket", ms: 20)], probesAreFresh: true, recommended: nil, preferSlackMs: 80, manualPending: false)) {} else { XCTFail("自动换线关闭应保持") }
    }

    func testManualStartWorksWhileAutoManageIsOff() {
        let harness = Harness()
        XCTAssertFalse(harness.engine.snapshot().autoManage)
        let started = harness.engine.startClient("swiftgate")
        XCTAssertTrue(started.contains("已启动") || started.contains("尚未") || started.contains("停止重试"))
        XCTAssertEqual(harness.apps.launches, ["swiftgate"])
        XCTAssertTrue(harness.engine.quitClient("jilianyun").contains("没有在运行"))
    }
}

private final class Harness {
    let engine: Engine
    let apps = RecordingApps()
    let native = CountNative()
    let box = Box(Date(timeIntervalSince1970: 1_700_000_000))

    init(env: [String: String] = [:]) {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .native, scriptPath: ""),
            ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 2, mode: .native, scriptPath: ""),
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 7898, proxyProtocol: .http, apiPort: nil, enabled: true, order: 3, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let clockBox = box
        let prober = FakeProber()
        for id in ["shadowrocket", "clash", "jilianyun", "swiftgate"] {
            prober.samples[id] = sample(id, ms: 40)
        }
        native.view = SystemView(
            listeners: [
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
                PortListener(port: 7890, process: "mihomo", pid: 4),
            ],
            processes: ["Shadowrocket", "mihomo"],
            records: [
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp"),
            ]
        )
        engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: prober,
            paths: AppPaths(root: dir),
            clock: { clockBox.now },
            env: env,
            native: native,
            appControl: apps,
            linger: { _ in clockBox.now = clockBox.now.addingTimeInterval(3) }
        )
    }
}

private final class CountNative: NativeControlling {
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
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}

private final class RecordingApps: AppControlling {
    private let launchStore = LockedStore<String>()
    private let quitStore = LockedStore<String>()
    var launches: [String] { launchStore.values }
    var quits: [String] { quitStore.values }
    func launch(clientID: String) -> CtlResult {
        launchStore.append(clientID)
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
    func requestQuit(clientID: String, pids: [Int]) -> CtlResult {
        quitStore.append(clientID)
        _ = pids
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
}
