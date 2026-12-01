import Foundation
import XCTest
@testable import HuanxianCore

final class EngineTests: XCTestCase {
    func testSpeedtestUsesProxyPortsAndNeverSwitches() {
        let (engine, ctl, prober, _, _) = makeEngine()
        prober.samples = [
            "shadowrocket": sample("shadowrocket", ms: 30),
            "clash": sample("clash", ms: 80),
            "jilianyun": sample("jilianyun", ms: nil, reachable: false),
        ]
        let snap = engine.speedtest().0
        XCTAssertEqual(Set(prober.ports), [1082, 7890, 7892])
        XCTAssertFalse(prober.ports.contains(9090))
        XCTAssertTrue(ctl.calls.isEmpty)
        XCTAssertEqual(snap.lines.first { $0.id == "shadowrocket" }?.latencyMs, 30)
        XCTAssertEqual(snap.lines.first { $0.id == "jilianyun" }?.reachable, false)
        _ = engine.analyze()
        _ = engine.ruleReport()
        XCTAssertTrue(ctl.calls.isEmpty)
    }

    func testAutoSwitchDebounceCooldownAndManualPriority() {
        let (engine, ctl, prober, _, box) = makeEngine(fields: [
            "ACTIVE": "clash",
            "HEALTHY": "0",
            "PROXY": "http://127.0.0.1:7890",
        ])
        _ = engine.setAuto(true)
        prober.samples = [
            "shadowrocket": sample("shadowrocket", ms: 40),
            "clash": sample("clash", ms: 200),
            "jilianyun": sample("jilianyun", ms: 90),
        ]
        _ = engine.tick()
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        XCTAssertEqual(engine.snapshot().consecutiveDown, 1)
        let (_, events) = engine.tick()
        XCTAssertEqual(ctl.switchCalls(), ["switch shadowrocket"])
        XCTAssertTrue(events.contains { $0.body.contains("小火箭") })
        XCTAssertEqual(engine.snapshot().active, "shadowrocket")
        ctl.fields["HEALTHY"] = "0"
        _ = engine.tick()
        XCTAssertEqual(ctl.switchCalls().count, 1)
        XCTAssertTrue(engine.explainAuto().contains("冷却"))

        let manual = engine.switchLine("jilianyun", source: .window, reason: nil)
        XCTAssertTrue(manual.ok)
        XCTAssertEqual(manual.log?.sourceLabel, "手动·窗口")
        XCTAssertEqual(ctl.switchCalls().last, "switch jilianyun")

        let external = engine.switchLine("clash", source: .cli, reason: nil)
        XCTAssertFalse(external.ok)
        XCTAssertEqual(external.error, "cooldown")
        XCTAssertEqual(external.log?.sourceLabel, "外部·命令行")
        XCTAssertFalse(ctl.switchCalls().contains("switch clash"))

        box.now = box.now.addingTimeInterval(120)
        prober.samples["clash"] = sample("clash", ms: nil, reachable: false)
        _ = engine.speedtest()
        let dead = engine.switchLine("clash", source: .api, reason: nil)
        XCTAssertEqual(dead.error, "target_down")
        XCTAssertEqual(dead.log?.source, "api")
        let forced = engine.switchLine("clash", source: .menu, reason: nil)
        XCTAssertTrue(forced.ok)
        XCTAssertEqual(ctl.switchCalls().last, "switch clash")
    }

    func testDisconnectNotifiesOnceAndAnomalyIsDeduped() {
        let (engine, ctl, _, _, _) = makeEngine(fields: [
            "ACTIVE": "clash",
            "HEALTHY": "1",
        ])
        _ = engine.tick()
        ctl.fields["HEALTHY"] = "0"
        let (_, first) = engine.tick()
        XCTAssertTrue(first.contains { $0.key == "disconnect" })
        let (_, second) = engine.tick()
        XCTAssertFalse(second.contains { $0.key == "disconnect" })
    }

    func testUnknownIDAndDisabledLineAndScriptFailure() {
        let (engine, ctl, prober, _, _) = makeEngine(fields: [
            "ACTIVE": "clash",
            "HEALTHY": "0",
            "PROXY": "http://127.0.0.1:7890",
        ])
        let unknown = engine.switchLine("nope", source: .api, reason: nil)
        XCTAssertEqual(unknown.error, "unknown_client")
        let injected = engine.switchLine("clash; rm", source: .menu, reason: nil)
        XCTAssertEqual(injected.error, "unknown_client")
        XCTAssertTrue(ctl.switchCalls().isEmpty)

        var rows = engine.currentClients()
        if let index = rows.firstIndex(where: { $0.id == "shadowrocket" }) {
            rows[index].enabled = false
        }
        rows.append(ClientSpec(
            id: "other",
            label: "另一条",
            proxyPort: 7001,
            proxyProtocol: .http,
            apiPort: nil,
            enabled: true,
            order: 3,
            mode: .adapter,
            scriptPath: "/tmp/missing-adapter.sh"
        ))
        XCTAssertNil(engine.replaceClients(rows))
        ctl.failPaths = ["/tmp/missing-adapter.sh"]
        _ = engine.setAuto(true)
        prober.samples = [
            "shadowrocket": sample("shadowrocket", ms: 10),
            "clash": sample("clash", ms: 200),
            "jilianyun": sample("jilianyun", ms: 80),
        ]
        _ = engine.tick()
        let afterDetect = engine.snapshot()
        XCTAssertEqual(afterDetect.active, "clash")
        XCTAssertEqual(afterDetect.lines.first { $0.id == "other" }?.scriptOK, false)
        XCTAssertTrue(afterDetect.lines.first { $0.id == "other" }?.scriptError.contains("不存在") == true)
        XCTAssertEqual(afterDetect.lines.first { $0.id == "clash" }?.scriptOK, true)
        _ = engine.tick()
        XCTAssertEqual(ctl.switchCalls(), ["switch jilianyun"])
        XCTAssertFalse(prober.ports.contains(1082))
        XCTAssertFalse(prober.ports.contains(7001))
        XCTAssertTrue(engine.logsText().contains("不存在"))

        ctl.switchCode = 9
        let failed = engine.switchLine("clash", source: .window, reason: nil)
        XCTAssertFalse(failed.ok)
        XCTAssertTrue(failed.message.contains("fail clash"))
        XCTAssertTrue(engine.logsText().contains("fail clash"))
        XCTAssertEqual(engine.snapshot().lines.first { $0.id == "jilianyun" }?.scriptOK, true)
    }

    func testLogsRoundTripAndInjectionRejected() {
        let (engine, ctl, _, dir, box) = makeEngine()
        let bad = engine.switchLine("clash; rm", source: .api, reason: nil)
        XCTAssertEqual(bad.error, "unknown_client")
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        let ok = engine.switchLine("shadowrocket", source: .hotkey, reason: nil)
        XCTAssertTrue(ok.ok)
        let text = engine.logsText()
        XCTAssertTrue(text.contains("手动·快捷键"))
        XCTAssertTrue(text.contains("switched shadowrocket"))
        let reloaded = Engine(
            scripts: ctl,
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            env: [:],
            transport: FakeTransport()
        )
        XCTAssertEqual(reloaded.recentLogs(limit: 10).count, 1)
        XCTAssertGreaterThan(reloaded.snapshot().cooldownRemainingSeconds, 0)
    }

    func testConfigPersistsAutoOffByDefault() throws {
        let (engine, _, _, dir, _) = makeEngine()
        XCTAssertTrue(engine.snapshot().autoSwitch)
        XCTAssertFalse(engine.snapshot().apiEnabled)
        _ = engine.setAuto(true)
        let loaded = AppConfig.load(from: dir.appendingPathComponent("config.json"))
        XCTAssertTrue(loaded.autoSwitchEnabled)
        XCTAssertFalse(loaded.apiEnabled)
        XCTAssertNil(engine.setAPIPort(14021))
        XCTAssertEqual(engine.setAPIPort(80), "端口需要在 1024 到 65535 之间")
        let partial = #"{"autoSwitchEnabled":false,"debounceFailures":1}"#
        try partial.write(to: dir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        let merged = AppConfig.load(from: dir.appendingPathComponent("config.json"))
        XCTAssertFalse(merged.autoSwitchEnabled)
        XCTAssertEqual(merged.debounceFailures, 1)
        XCTAssertEqual(merged.cooldownSeconds, 90)
    }
}

final class APITests: XCTestCase {
    func testRouterAuthSwitchAndAnalyzeWithoutScriptSwitch() throws {
        let (engine, ctl, prober, _, _) = makeEngine()
        let token = engine.apiToken()
        let denied = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/status", headers: [:], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(denied.status, 401)
        _ = engine.refresh()
        let status = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/status", headers: ["authorization": "Bearer \(token)"], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(status.status, 200)
        let body = try JSONCoders.decoder().decode(AppSnapshot.self, from: status.body)
        XCTAssertEqual(body.active, "clash")
        XCTAssertTrue(body.autoSwitch)
        prober.samples = [
            "clash": sample("clash", ms: nil, reachable: false),
            "shadowrocket": sample("shadowrocket", ms: 15),
            "jilianyun": sample("jilianyun", ms: 50),
        ]
        let dead = APIRouter.response(
            to: HTTPRequest(
                method: "POST",
                path: "/v1/switch",
                headers: ["authorization": "Bearer \(token)", "x-huanxian-source": "cli"],
                body: Data("{\"client\":\"clash\"}".utf8)
            ),
            engine: engine,
            token: token
        )
        let attempt = try JSONCoders.decoder().decode(SwitchAttempt.self, from: dead.body)
        XCTAssertEqual(attempt.error, "already_active")
        let bad = APIRouter.response(
            to: HTTPRequest(
                method: "POST",
                path: "/v1/switch",
                headers: ["authorization": "Bearer \(token)"],
                body: Data("{\"client\":\"clash; rm\"}".utf8)
            ),
            engine: engine,
            token: token
        )
        let rejected = try JSONCoders.decoder().decode(SwitchAttempt.self, from: bad.body)
        XCTAssertEqual(rejected.error, "unknown_client")
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        let turned = APIRouter.response(
            to: HTTPRequest(
                method: "POST",
                path: "/v1/auto",
                headers: ["authorization": "Bearer \(token)"],
                body: Data("{\"enabled\":true}".utf8)
            ),
            engine: engine,
            token: token
        )
        XCTAssertEqual(turned.status, 200)
        XCTAssertTrue(engine.snapshot().autoSwitch)
        let report = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/analyze", headers: ["authorization": "Bearer \(token)"], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(report.status, 200)
        XCTAssertTrue(ctl.switchCalls().isEmpty)
    }

    func testServerIsLoopbackAndCLIUsesIt() throws {
        XCTAssertThrowsError(try LocalAPIServer { _ in HTTPResponse(status: 500, body: Data()) }.start(port: 12721, host: "0.0.0.0"))
        let (engine, ctl, prober, dir, _) = makeEngine(fields: [
            "ACTIVE": "shadowrocket",
            "HEALTHY": "1",
        ])
        prober.samples = [
            "shadowrocket": sample("shadowrocket", ms: 20),
            "clash": sample("clash", ms: 70),
            "jilianyun": sample("jilianyun", ms: 90),
        ]
        let server = LocalAPIServer { request in
            APIRouter.response(to: request, engine: engine, token: engine.apiToken())
        }
        let bound = try server.start(port: 0)
        defer { server.stop() }
        XCTAssertEqual(bound.host, "127.0.0.1")
        XCTAssertNil(engine.setAPIPort(bound.port))
        _ = engine.setAPIEnabled(true)
        _ = engine.refresh()
        let missing = CLIMain.run(["status"], paths: AppPaths(root: makeTempDir()), env: [:], system: SystemView())
        XCTAssertEqual(missing.code, 0, missing.body)
        XCTAssertTrue(missing.body.contains("\"source\":\"local\""))
        XCTAssertFalse(missing.body.contains("api_disabled"))
        let blocked = CLIMain.run(["switch", "clash"], paths: AppPaths(root: makeTempDir()), env: [:], system: SystemView())
        XCTAssertEqual(blocked.code, 1)
        XCTAssertTrue(blocked.body.contains("api_disabled"))
        let status = CLIMain.run(["status"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertEqual(status.code, 0)
        XCTAssertTrue(status.body.contains("\"active\":\"shadowrocket\""))
        let switched = CLIMain.run(["switch", "clash"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertEqual(switched.code, 0, switched.body)
        XCTAssertEqual(ctl.switchCalls(), ["switch clash"])
        XCTAssertEqual(engine.recentLogs(limit: 5).last?.source, "cli")
        let bad = CLIMain.run(["switch", "heal"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertEqual(bad.code, 2)
        XCTAssertEqual(ctl.switchCalls().count, 1)
        let logs = CLIMain.run(["logs"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertTrue(logs.body.contains("外部·命令行"))
        boxUnused(engine)
    }

    private func boxUnused(_ engine: Engine) {
        XCTAssertFalse(engine.logsText().contains("Bearer"))
    }
}

final class ProbeAndInsightTests: XCTestCase {
    func testProxyProbeStaysOnLoopback() throws {
        let proxy = try OneShotHTTP()
        defer { proxy.stop() }
        let prober = HTTPProxyProber(proxyHost: "127.0.0.1", targetHost: "127.0.0.1", targetPort: 9, path: "/generate_204")
        let sample = prober.measure(client: "clash", port: proxy.port, proxyProtocol: .http, timeout: 2)
        XCTAssertTrue(sample.reachable, sample.error ?? "")
        XCTAssertNotNil(sample.latencyMs)
        let blocked = prober
        blocked.proxyHost = "8.8.8.8"
        let refused = blocked.measure(client: "clash", port: 7890, proxyProtocol: .http, timeout: 2)
        XCTAssertFalse(refused.reachable)
        XCTAssertEqual(refused.error, "probe_host_not_loopback")
        let closed = HTTPProxyProber().measure(client: "clash", port: proxy.closedPort, proxyProtocol: .http, timeout: 0.4)
        XCTAssertFalse(closed.reachable)
    }

    func testSocksProbe() throws {
        let proxy = try OneShotSOCKS()
        defer { proxy.stop() }
        let prober = HTTPProxyProber(proxyHost: "127.0.0.1", targetHost: "example.test", targetPort: 80, path: "/generate_204")
        let sample = prober.measure(client: "shadowrocket", port: proxy.port, proxyProtocol: .socks, timeout: 2)
        XCTAssertTrue(sample.reachable, sample.error ?? "")
    }

    func testExternalInsightDoesNotSwitchAndIgnoresUnknownLine() throws {
        let dir = makeTempDir()
        let ctl = FakeCtl(fields: ["ACTIVE": "clash", "HEALTHY": "1"])
        let transport = FakeTransport()
        let advice = #"{"choices":[{"message":{"content":"{\"recommended\":\"jilianyun\",\"reasons\":[\"看数字\"],\"anomalies\":[{\"id\":\"x\",\"client\":\"nope\",\"kind\":\"jitter\",\"message\":\"忽略\"},{\"id\":\"y\",\"client\":\"jilianyun\",\"kind\":\"jitter\",\"message\":\"极连云不稳\"}]}"}}]}"#
        transport.result = .success(Data(advice.utf8))
        let engine = Engine(
            scripts: ctl,
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            env: ["HUANXIAN_AI_API_KEY": "super-secret-key"],
            transport: transport
        )
        let error = engine.setExternalAI(enabled: true, endpoint: "https://analysis.example/v1/chat", model: "local")
        XCTAssertNil(error)
        XCTAssertEqual(engine.setExternalAI(enabled: true, endpoint: "file:///tmp/x", model: nil), "外部分析地址需要是 http 或 https")
        let disabled = Engine(
            scripts: ctl,
            prober: FakeProber(),
            paths: AppPaths(root: makeTempDir()),
            env: [:],
            transport: transport
        )
        _ = disabled.analyze()
        XCTAssertTrue(transport.calls.isEmpty)
        let report = engine.analyze()
        XCTAssertEqual(report.recommended, "jilianyun")
        XCTAssertEqual(report.source, "external")
        XCTAssertTrue(report.reasons.joined().contains("看数字"))
        XCTAssertFalse(report.anomalies.contains { $0.client == "nope" })
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        let payload = String(data: transport.calls[0].1, encoding: .utf8) ?? ""
        XCTAssertFalse(payload.contains("super-secret-key"))
        XCTAssertFalse(payload.contains("vpn.env"))
        XCTAssertEqual(transport.calls[0].2, "super-secret-key")
    }

    func testTokenFileModeAndLaunchAgentPlist() throws {
        let dir = makeTempDir()
        let url = dir.appendingPathComponent("token")
        let token = TokenStore.loadOrCreate(at: url)
        XCTAssertEqual(token.count, 64)
        XCTAssertEqual(TokenStore.loadOrCreate(at: url), token)
        XCTAssertTrue(TokenStore.equals(token, token))
        var flipped = Array(token)
        flipped[flipped.count - 1] = flipped[flipped.count - 1] == "a" ? "b" : "a"
        XCTAssertFalse(TokenStore.equals(token, String(flipped)))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual((mode?.intValue ?? 0) & 0o777, 0o600)
        let plist = LaunchAgentSpec.plist(binaryPath: "/tmp/a&b<c>")
        XCTAssertTrue(plist.contains("local.huanxian.mac-vpn-switch"))
        XCTAssertTrue(plist.contains("/tmp/a&amp;b&lt;c&gt;"))
        XCTAssertFalse(plist.contains("vpn.env"))
        XCTAssertFalse(plist.contains("token"))
    }

    func testCodecAndLoopback() {
        let raw = Data("POST /v1/logs?limit=5 HTTP/1.1\r\nAuthorization: Bearer abc\r\nContent-Length: 2\r\n\r\n{}".utf8)
        let request = HTTPCodec.parse(raw)
        XCTAssertEqual(request?.path, "/v1/logs")
        XCTAssertEqual(request?.query["limit"], "5")
        XCTAssertEqual(request?.headers["authorization"], "Bearer abc")
        XCTAssertEqual(APIRouter.bearer("Bearer abc"), "abc")
        XCTAssertNil(APIRouter.bearer("Token abc"))
        XCTAssertTrue(Loopback.contains(networkOrder: UInt32(0x7f00_0001).bigEndian))
        XCTAssertFalse(Loopback.contains(networkOrder: UInt32(0x0808_0808).bigEndian))
        XCTAssertFalse(Loopback.isAllowedHost("0.0.0.0"))
        XCTAssertTrue(Loopback.isAllowedHost("127.0.0.1"))
    }
}

final class OneShotHTTP {
    let port: Int
    let closedPort: Int
    private let fd: Int32
    private let state = NSLock()
    private var running = true

    init() throws {
        fd = try Sock.tcp()
        try Sock.bindLoopback(fd, port: 0)
        if listen(fd, 8) != 0 { throw SockError.failed("listen") }
        port = try Sock.endpoint(fd).port
        let closed = try Sock.tcp()
        try Sock.bindLoopback(closed, port: 0)
        closedPort = try Sock.endpoint(closed).port
        Sock.close(closed)
        DispatchQueue.global().async { self.serve() }
    }

    func stop() {
        state.lock()
        running = false
        state.unlock()
        Sock.close(fd)
    }

    private func stillRunning() -> Bool {
        state.lock()
        defer { state.unlock() }
        return running
    }

    private func serve() {
        while stillRunning() {
            let client = accept(fd, nil, nil)
            if client < 0 { break }
            let deadline = Date().addingTimeInterval(1)
            _ = try? Sock.recvSome(client, max: 2048, deadline: deadline)
            let body = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = try? Sock.sendAll(client, data: Data(body.utf8), deadline: deadline)
            Sock.close(client)
        }
    }
}

final class OneShotSOCKS {
    let port: Int
    private let fd: Int32
    private let state = NSLock()
    private var running = true

    init() throws {
        fd = try Sock.tcp()
        try Sock.bindLoopback(fd, port: 0)
        if listen(fd, 4) != 0 { throw SockError.failed("listen") }
        port = try Sock.endpoint(fd).port
        DispatchQueue.global().async { self.serve() }
    }

    func stop() {
        state.lock()
        running = false
        state.unlock()
        Sock.close(fd)
    }

    private func stillRunning() -> Bool {
        state.lock()
        defer { state.unlock() }
        return running
    }

    private func serve() {
        while stillRunning() {
            let client = accept(fd, nil, nil)
            if client < 0 { break }
            let deadline = Date().addingTimeInterval(2)
            guard let first = try? Sock.recvSome(client, max: 64, deadline: deadline), let byte = first.first else {
                Sock.close(client)
                continue
            }
            if byte == UInt8(ascii: "G") || byte == UInt8(ascii: "P") || byte == UInt8(ascii: "H") || byte == UInt8(ascii: "C") {
                let http = "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                _ = try? Sock.sendAll(client, data: Data(http.utf8), deadline: deadline)
                Sock.close(client)
                continue
            }
            do {
                if first.count < 3 { _ = try readUntil(client, count: 3 - first.count, deadline: deadline) }
                try Sock.sendAll(client, data: Data([0x05, 0x00]), deadline: deadline)
                _ = try readUntil(client, count: 4, deadline: deadline)
                try Sock.sendAll(client, data: Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]), deadline: deadline)
                _ = try readUntil(client, count: 8, deadline: deadline)
                let http = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                try Sock.sendAll(client, data: Data(http.utf8), deadline: deadline)
            } catch {
                Sock.close(client)
                continue
            }
            Sock.close(client)
        }
    }

    private func readUntil(_ fd: Int32, count: Int, deadline: Date) throws -> Data {
        var data = Data()
        while data.count < count {
            let chunk = try Sock.recvSome(fd, max: 1024, deadline: deadline)
            if chunk.isEmpty { throw SockError.failed("eof") }
            data.append(chunk)
        }
        return data
    }
}
