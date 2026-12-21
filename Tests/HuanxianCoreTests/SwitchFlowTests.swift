import XCTest
@testable import HuanxianCore

final class SwitchFlowTests: XCTestCase {
    func testParentRecordDoesNotHideTheCoreListener() {
        let parent = ProcessRecord(pid: 10, name: "SwiftGate", command: "/Applications/SwiftGate.app/Contents/MacOS/SwiftGate", ppid: 1)
        let core = ProcessRecord(
            pid: 29946,
            name: "core",
            command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg/mihomo -f -",
            ppid: 10
        )
        let stray = ProcessRecord(pid: 80, name: "core", command: "/usr/local/bin/core -d /tmp/other", ppid: 1)
        let tcp = [
            PortListener(port: 7898, process: "core", pid: 29946),
            PortListener(port: 55440, process: "core", pid: 29946),
        ]
        let found = MihomoFamily.discover(records: [parent, core, stray], tcp: tcp, unix: [], configs: [:])
        XCTAssertEqual(found.filter { $0.clientID == "swiftgate" }.count, 1)
        XCTAssertEqual(found.first { $0.clientID == "swiftgate" }?.mixedPort, 7898)
        XCTAssertEqual(found.first { $0.clientID == "swiftgate" }?.pid, 29946)
    }

    func testManualSwitchUsesTheFreshCorePortAndDoesNotRewriteConfig() throws {
        let dir = makeTempDir()
        let clients = [
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 0, proxyProtocol: .http, apiPort: nil, enabled: true, order: 1, mode: .native, scriptPath: ""),
        ]
        ClientCatalog.save(clients, to: AppPaths(root: dir).clients)
        let native = FlowNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082,
            listeners: [PortListener(port: 7898, process: "core", pid: 29946)],
            records: [
                ProcessRecord(pid: 10, name: "SwiftGate", command: "/Applications/SwiftGate.app/Contents/MacOS/SwiftGate", ppid: 1),
                ProcessRecord(pid: 29946, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg -f -", ppid: 10),
            ]
        )
        let prober = FakeProber()
        prober.samples["swiftgate"] = sample("swiftgate", ms: 40)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: prober,
            paths: AppPaths(root: dir),
            env: ["HUANXIAN_FORBID_SWITCH": "1"],
            native: native,
            linger: { _ in }
        )
        _ = engine.setAuto(false)
        let attempt = engine.switchLine("swiftgate", source: .window, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("禁止切换") || attempt.message.contains("forbidden") || native.applied.isEmpty)
        native.allow = true
        let again = engine.switchLine("swiftgate", source: .window, reason: nil)
        XCTAssertTrue(again.ok, again.message)
        XCTAssertTrue(again.message.contains("7898"))
        XCTAssertEqual(native.applied.map(\.0), [7898])
        XCTAssertEqual(native.view.httpPort, 7898)
        let saved = try String(contentsOf: AppPaths(root: dir).clients, encoding: .utf8)
        XCTAssertTrue(saved.contains("\"proxyPort\" : 0") || saved.contains("\"proxyPort\":0") || saved.contains("\"proxyPort\" : 0"))
        XCTAssertFalse(saved.contains("7898"))
        XCTAssertFalse(engine.snapshot().autoSwitch)
        XCTAssertTrue(engine.snapshot().lines.first { $0.id == "swiftgate" }?.runState.contains("7898") == true)
    }

    func testMissingPortDoesNotPretendToSwitch() {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let native = FlowNative()
        native.allow = true
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082,
            records: [ProcessRecord(pid: 4, name: "极连云", command: "/Applications/极连云.app/Contents/MacOS/极连云", ppid: 1)]
        )
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            native: native,
            linger: { _ in }
        )
        let attempt = engine.switchLine("jilianyun", source: .menu, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("7892") || attempt.message.contains("没有发现正在监听"))
        XCTAssertTrue(attempt.message.contains("系统代理未改"))
        XCTAssertTrue(native.applied.isEmpty)
        XCTAssertEqual(native.view.httpPort, 1082)
    }

    func testSetProxyExitZeroIsNotSuccessWhenTheProxyStaysOnTheOldPort() {
        let verdict = SwitchCheck.judge(
            port: 7898,
            kind: .http,
            code: 0,
            stderr: "",
            system: SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082, httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 1082),
            exclusiveNote: ""
        )
        guard case .failed(let message) = verdict else {
            return XCTFail("应判失败")
        }
        XCTAssertTrue(message.contains("1082"))
        XCTAssertTrue(message.contains("7898"))
    }

    func testQuitTimeoutIsPartialAndDoesNotCountAsFullSuccess() {
        let verdict = SwitchCheck.judge(
            port: 7898,
            kind: .http,
            code: 0,
            stderr: "",
            system: SystemView(httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7898, httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 7898),
            exclusiveNote: "未独占：小火箭：退出超时，进程仍在，没有强行结束。已停止后续操作。"
        )
        guard case .partial(let note) = verdict else {
            return XCTFail("应判部分完成")
        }
        XCTAssertTrue(note.contains("退出超时"))
        XCTAssertFalse(note.contains("kill"))
    }

    func testHighScoreDoesNotUseTheOldTwoFailureWording() {
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = FlowNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7890,
            listeners: [PortListener(port: 7890, process: "mihomo", pid: 4)],
            records: [ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp")]
        )
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            sites: AlwaysUp(),
            native: native,
            linger: { _ in }
        )
        _ = engine.setAuto(false)
        _ = engine.tick()
        let text = engine.explainAuto()
        XCTAssertTrue(text.contains("自动换线已关闭"), text)
        XCTAssertFalse(text.contains("当前线路正常"))
        XCTAssertFalse(text.contains("还要到 2 次"))
    }
}

private final class FlowNative: NativeControlling {
    var view = SystemView()
    var applied: [(Int, ProxyProtocol)] = []
    var allow = false
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        guard allow else {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        applied.append((port, kind))
        switch kind {
        case .http:
            view.httpEnabled = true
            view.httpHost = "127.0.0.1"
            view.httpPort = port
            view.httpsEnabled = true
            view.httpsHost = "127.0.0.1"
            view.httpsPort = port
            view.socksEnabled = false
        case .socks:
            view.socksEnabled = true
            view.socksHost = "127.0.0.1"
            view.socksPort = port
            view.httpEnabled = false
            view.httpsEnabled = false
        }
        return CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port)\n", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}

private final class AlwaysUp: SiteChecking {
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        SiteSample(target: target, status: 204, latencyMs: 20, error: nil)
    }
}
