import XCTest
@testable import HuanxianCore

final class StallTests: XCTestCase {
    func testAStuckSystemReadDoesNotBlockStatusOrTheNextTick() {
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = BlockingNative()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            native: native,
            linger: { _ in }
        )
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            _ = engine.tick()
            finished.signal()
        }
        XCTAssertEqual(native.started.wait(timeout: .now() + 2), .success)
        let began = Date()
        let skipped = engine.tick()
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        XCTAssertTrue(skipped.1.isEmpty)
        XCTAssertFalse(engine.snapshot().title.isEmpty)
        native.release.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 3), .success)
    }

    func testReadbackFailureDoesNotSpamOrPauseTheLiveLine() throws {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 0, proxyProtocol: .http, apiPort: nil, enabled: true, order: 1, mode: .native, scriptPath: ""),
        ], to: paths.clients)
        let native = HoldingNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 1082,
            httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 1082,
            listeners: [
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
                PortListener(port: 7898, process: "core", pid: 30),
            ],
            records: [
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 9, name: "SwiftGate", command: "/Applications/SwiftGate.app/Contents/MacOS/SwiftGate", ppid: 1),
                ProcessRecord(pid: 30, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg -f -", ppid: 9),
            ]
        )
        let sites = ProtocolSites()
        let box = Box(Date(timeIntervalSince1970: 1_800_000_000))
        let prober = FakeProber()
        prober.samples["swiftgate"] = sample("swiftgate", ms: 40)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: prober,
            paths: paths,
            clock: { box.now },
            sites: sites,
            native: native,
            linger: { _ in }
        )
        _ = engine.tick()
        let live = engine.snapshot().lines.first { $0.id == "shadowrocket" }
        XCTAssertEqual(live?.paused, false)
        XCTAssertGreaterThanOrEqual(live?.score ?? 0, 60)
        XCTAssertTrue(live?.siteBrief.contains("HTTP 204") == true)
        XCTAssertTrue(sites.kinds.contains(.http))
        XCTAssertFalse(sites.kinds.contains(.socks))
        let gate = engine.snapshot().lines.first { $0.id == "swiftgate" }
        XCTAssertEqual(gate?.port, 7898)
        XCTAssertNotEqual(engine.monitorStatus().lines.first { $0.id == "swiftgate" }?.health, "offline")
        let saved = ClientCatalog.load(from: paths.clients).clients.first { $0.id == "swiftgate" }
        XCTAssertEqual(saved?.proxyPort, 0)
        let failed = engine.switchLine("swiftgate", source: .auto, reason: "测试")
        XCTAssertFalse(failed.ok)
        XCTAssertTrue(failed.message.contains("1082") || failed.message.contains("读回"))
        XCTAssertEqual(engine.recentLogs(limit: 20).filter { $0.toClient == "swiftgate" && $0.source == "auto" }.count, 1)
        box.now = box.now.addingTimeInterval(10)
        let again = engine.switchLine("swiftgate", source: .auto, reason: "测试")
        XCTAssertEqual(again.error, "cooldown")
        XCTAssertEqual(engine.recentLogs(limit: 20).filter { $0.toClient == "swiftgate" && $0.source == "auto" }.count, 1)
        let reloaded = Engine(scripts: FakeCtl(fields: [:]), prober: FakeProber(), paths: paths, sites: sites, native: HoldingNative())
        XCTAssertTrue(reloaded.snapshot().lines.first { $0.id == "shadowrocket" }?.siteBrief.contains("HTTP 204") == true)
        XCTAssertFalse(engine.snapshot().autoTun)
    }
}

private final class ProtocolSites: SiteChecking {
    private let lock = NSLock()
    private var stored: [ProxyProtocol] = []
    var kinds: [ProxyProtocol] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        let kind = proxyProtocol ?? .http
        if let proxyPort, proxyPort > 0 {
            lock.lock()
            stored.append(kind)
            lock.unlock()
        }
        if target.id == "baidu" {
            return SiteSample(target: target, status: 204, latencyMs: 10, error: nil)
        }
        if kind == .http, (proxyPort ?? 0) > 0 {
            return SiteSample(target: target, status: 204, latencyMs: 30, error: nil)
        }
        return SiteSample(target: target, status: nil, latencyMs: nil, error: "不通")
    }
}

private final class HoldingNative: NativeControlling {
    var view = SystemView()
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port)\n", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}

private final class BlockingNative: NativeControlling {
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    func readSystem() -> SystemView {
        started.signal()
        release.wait()
        return SystemView()
    }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 126, stdout: "", stderr: "forbidden\n")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}
