import XCTest
@testable import HuanxianCore

final class NativeModeTests: XCTestCase {
    func testLegacyVpnCtlMigratesAndUnknownModeSurvives() throws {
        let dir = makeTempDir()
        let url = dir.appendingPathComponent("clients.json")
        let raw = """
        [
          {"id":"clash","label":"mihomo","proxyPort":7890,"protocol":"http","apiPort":9090,"enabled":true,"order":0,"mode":"vpn_ctl","scriptPath":"/Users/apple/.hermes/skills/devops/vpn-stability-agent/scripts/vpn_ctl.sh"},
          {"id":"extra","label":"以后","proxyPort":1,"protocol":"http","enabled":true,"order":1,"mode":"future-box","scriptPath":""}
        ]
        """
        try raw.write(to: url, atomically: true, encoding: .utf8)
        let loaded = ClientCatalog.loadOrCreate(at: url, vpnCtlPath: "/tmp/vpn_ctl.sh")
        XCTAssertEqual(loaded[0].mode, .native)
        XCTAssertEqual(loaded[0].scriptPath, "")
        XCTAssertEqual(loaded[1].mode, .unknown("future-box"))
        let again = ClientCatalog.load(from: url)
        XCTAssertEqual(again.clients[1].mode, .unknown("future-box"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("future-box"))
        XCTAssertFalse(text.contains("vpn_ctl.sh"))
        let backup = try String(contentsOf: url.appendingPathExtension("huanxian-backup"), encoding: .utf8)
        XCTAssertTrue(backup.contains("vpn_ctl.sh"))
    }

    func testTunRouteIsCurrentAndOwnTunnelIsNotForeign() {
        let ifconfig = """
        utun6: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500
        \tinet 198.18.0.1 --> 198.18.0.1 netmask 0xffffff00
        en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
        \tinet 192.168.1.8 netmask 0xffffff00 broadcast 192.168.1.255
        """
        let tuns = IfconfigText.tuns(from: ifconfig)
        XCTAssertEqual(tuns.map(\.address), ["198.18.0.1"])
        XCTAssertEqual(tuns.map(\.prefix), [24])
        XCTAssertEqual(RouteText.defaultInterface(from: "interface: utun6\n"), "utun6")
        let system = SystemView(
            listeners: [
                PortListener(port: 1082, process: "MacPacket"),
                PortListener(port: 7890, process: "mihomo"),
                PortListener(port: 9090, process: "mihomo"),
            ],
            processes: ["MacPacketTunnel", "mihomo", "jilianyunCore"],
            tunAddresses: tuns.map(\.address),
            defaultInterface: "utun6",
            tunCIDRs: tuns.map { "\($0.address)/\($0.prefix)" }
        )
        let picture = ClashJSON.picture(
            proxiesJSON: #"{"proxies":{"GLOBAL":{"type":"Selector","all":[],"now":"DIRECT"}}}"#,
            providersJSON: #"{"providers":{"sub":{"note":"EOF"}}}"#,
            delayStatus: 404
        )
        let rows = NativeLogic.observe(clients: ClientCatalog.defaults(vpnCtlPath: ""), system: system, clash: picture)
        let rocket = rows.first { $0.id == "shadowrocket" }
        XCTAssertEqual(rocket?.isCurrent, true)
        XCTAssertFalse(rocket?.error?.contains("占用") == true)
        XCTAssertTrue(rocket?.error?.contains("重叠") == true)
        XCTAssertTrue(rows.first { $0.id == "clash" }?.error?.contains("没有可用节点") == true)
        XCTAssertTrue(rows.first { $0.id == "clash" }?.error?.contains("筛选没有匹配到节点") == true)
        XCTAssertTrue(rows.first { $0.id == "jilianyun" }?.error?.contains("客户端未连接") == true)
        XCTAssertNotEqual(CurrentLine.resolve(observations: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) }), clients: ClientCatalog.defaults(vpnCtlPath: "")).id, "")
    }

    func testMihomoSecretFromConfigDistinguishesUnauthorized() throws {
        let yaml = """
        secret: "fixture-marker"
        external-controller: 127.0.0.1:9090
        proxies:
          - name: 香港
            secret: nested-secret
        """
        let controller = MihomoConfigText.controller(in: yaml)
        XCTAssertEqual(controller.secret, "fixture-marker")
        XCTAssertEqual(controller.port, 9090)
        let dir = makeTempDir().appendingPathComponent("mihomo")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lines = ["mihomo -d \(dir.path)"]
        XCTAssertEqual(MihomoLaunch.directories(in: lines), [dir.path])
        XCTAssertEqual(MihomoLaunch.configFiles(commandLines: lines, home: "/Users/unused").first, dir.appendingPathComponent("config.yaml").path)
        XCTAssertEqual(ClashAPISecret.resolve(environment: nil, keychain: nil, file: nil, configText: yaml), "fixture-marker")
        XCTAssertEqual(ClashAPISecret.resolve(environment: "from-env", keychain: nil, file: nil, configText: yaml), "from-env")
        try yaml.write(to: dir.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        let support = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: support).clients)
        let native = FakeNative()
        native.view = SystemView(
            listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 9090, process: "mihomo")],
            processes: ["mihomo"],
            commandLines: lines
        )
        let pictures = RecordingClash()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: support),
            native: native,
            clashPictures: pictures
        )
        _ = engine.tick()
        XCTAssertEqual(pictures.secrets, ["fixture-marker"])
        let shown = engine.snapshot().lines.first { $0.id == "clash" }?.scriptError ?? ""
        XCTAssertTrue(shown.contains("没有可用节点"))
        XCTAssertTrue(shown.contains("筛选没有匹配到节点"))
        XCTAssertFalse(shown.contains("fixture-marker"))
        XCTAssertFalse(engine.logsText().contains("fixture-marker"))
        XCTAssertFalse(JSONCoders.stringify(engine.snapshot()).contains("fixture-marker"))
        let denied = NativeLogic.clashDetail(portOpen: true, picture: .needsSecret)
        XCTAssertTrue(denied.contains("9090 需要密钥"))
        XCTAssertFalse(denied.contains("没有响应"))
        XCTAssertTrue(NativeLogic.clashDetail(portOpen: true, picture: .unavailable).contains("没有响应"))
        let api = try ClashAuthServer(secret: "fixture-marker")
        defer { api.stop() }
        let missing = ClashAPIController().picture(port: api.port, secret: nil)
        XCTAssertTrue(missing.unauthorized)
        let authed = ClashAPIController().picture(port: api.port, secret: "fixture-marker")
        XCTAssertFalse(authed.unauthorized)
        XCTAssertTrue(NativeLogic.clashDetail(portOpen: true, picture: authed).contains("没有可用节点"))
    }

    func testReadOnlyDetectDoesNotRewriteClients() throws {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        let raw = """
        [{"id":"clash","label":"mihomo","proxyPort":7890,"protocol":"http","apiPort":9090,"enabled":true,"order":0,"mode":"vpn_ctl","scriptPath":"/tmp/vpn_ctl.sh"}]
        """
        try raw.write(to: paths.clients, atomically: true, encoding: .utf8)
        let result = CLIMain.run(["detect"], paths: paths, env: [:], system: SystemView())
        XCTAssertFalse(result.body.contains("switch"))
        XCTAssertEqual(try String(contentsOf: paths.clients, encoding: .utf8), raw)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.clients.appendingPathExtension("huanxian-backup").path))
        let migrated = ClientCatalog.loadOrCreate(at: paths.clients, vpnCtlPath: "/tmp/vpn_ctl.sh")
        XCTAssertEqual(migrated.first?.mode, .native)
        let backup = try String(contentsOf: paths.clients.appendingPathExtension("huanxian-backup"), encoding: .utf8)
        XCTAssertTrue(backup.contains("vpn_ctl.sh"))
    }

    func testClashEmptyProviderAndPortOwner() {
        let proxies = #"{"proxies":{"GLOBAL":{"type":"Selector","all":[],"now":"DIRECT"}}}"#
        let providers = #"{"providers":{"sub":{"vehicleType":"HTTP","note":"EOF"}}}"#
        let picture = ClashJSON.picture(proxiesJSON: proxies, providersJSON: providers, delayStatus: 404)
        XCTAssertEqual(picture.nodes, 0)
        XCTAssertEqual(picture.providerNote, "EOF")
        XCTAssertTrue(picture.delayMissing)
        let detail = NativeLogic.clashDetail(portOpen: true, picture: picture)
        XCTAssertTrue(detail.contains("没有可用节点"))
        XCTAssertTrue(detail.contains("EOF"))
        XCTAssertTrue(detail.contains("404"))
        let system = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            listeners: [PortListener(port: 7890, process: "hermes"), PortListener(port: 1082, process: "Shadowrocket")],
            processes: ["mihomo", "Shadowrocket", "极连云"],
            tunAddresses: ["198.18.0.1"]
        )
        let clients = ClientCatalog.defaults(vpnCtlPath: "")
        let rows = NativeLogic.observe(clients: clients, system: system, clash: picture)
        XCTAssertTrue(rows.first { $0.id == "clash" }?.error?.contains("被 hermes 占用") == true)
        XCTAssertTrue(rows.first { $0.id == "clash" }?.error?.contains("没有可用节点") == true)
        XCTAssertTrue(rows.first { $0.id == "jilianyun" }?.error?.contains("客户端未连接") == true)
        XCTAssertTrue(rows.first { $0.id == "shadowrocket" }?.error?.contains("重叠") == true)
        XCTAssertEqual(rows.first { $0.id == "clash" }?.isCurrent, true)
    }

    func testPauseBackoffAndAutoSkipsPausedLine() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var state = LinePause()
        state = PausePolicy.record(failed: true, reason: "评分 0", state: state, now: now)
        state = PausePolicy.record(failed: true, reason: "评分 0", state: state, now: now)
        XCTAssertFalse(state.paused)
        state = PausePolicy.record(failed: true, reason: "评分 0", state: state, now: now)
        XCTAssertTrue(state.paused)
        XCTAssertEqual(state.failures, 3)
        XCTAssertTrue(state.banner.contains("已暂停（3 次失败）"))
        XCTAssertFalse(PausePolicy.shouldProbe(state: state, now: now.addingTimeInterval(60), force: false))
        XCTAssertFalse(PausePolicy.shouldProbe(state: state, now: now.addingTimeInterval(60), force: true))
        XCTAssertFalse(PausePolicy.shouldProbe(state: state, now: now.addingTimeInterval(6 * 60), force: false))
        XCTAssertTrue(PausePolicy.shouldProbe(state: state, now: now.addingTimeInterval(30 * 60), force: false))
        let held = PausePolicy.record(failed: true, reason: "评分 0", state: state, now: now.addingTimeInterval(30 * 60))
        XCTAssertTrue(held.paused)
        XCTAssertEqual(held.failures, 3)
        XCTAssertFalse(PausePolicy.shouldProbe(state: held, now: now.addingTimeInterval(31 * 60), force: true))
        let manual = PausePolicy.manual("用户暂停")
        XCTAssertFalse(PausePolicy.shouldProbe(state: manual, now: now.addingTimeInterval(24 * 3600), force: true))
        let recovered = PausePolicy.record(failed: false, reason: "", state: state, now: now)
        XCTAssertFalse(recovered.paused)

        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = FakeNative()
        native.view = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            listeners: [PortListener(port: 7890, process: "mihomo")],
            processes: ["mihomo", "极连云"]
        )
        let ctl = FakeCtl(fields: [:])
        let box = Box(now)
        let engine = Engine(
            scripts: ctl,
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            sites: PortSites(upPort: 7890),
            native: native
        )
        for _ in 0..<3 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(40)
        }
        let pause = engine.pauseState(clientID: "jilianyun")
        XCTAssertTrue(pause.paused, pause.banner)
        XCTAssertTrue(pause.banner.contains("已暂停（3 次失败）"))
        XCTAssertTrue(engine.snapshot().lines.first { $0.id == "jilianyun" }?.pauseReason.contains("已暂停（3 次失败）") == true)
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        XCTAssertFalse(native.applied.contains { $0.0 == 7892 })
        engine.unpause(clientID: "jilianyun")
        XCTAssertFalse(engine.pauseState(clientID: "jilianyun").paused)
    }

    func testManualNativeSwitchClearsPauseAndForbidDoesNotSetProxy() {
        let now = Date(timeIntervalSince1970: 2_100_000_000)
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = FakeNative()
        native.view = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 1082, process: "Shadowrocket", pid: 2)],
            processes: ["mihomo", "极连云"]
        )
        let ctl = FakeCtl(fields: [:])
        let prober = FakeProber()
        let box = Box(now)
        let engine = Engine(
            scripts: ctl,
            prober: prober,
            paths: AppPaths(root: dir),
            clock: { box.now },
            sites: PortSites(upPort: 7890),
            native: native
        )
        for _ in 0..<3 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(40)
        }
        let paused = engine.switchLine("jilianyun", source: .auto, reason: nil)
        XCTAssertEqual(paused.error, "paused")
        XCTAssertFalse(native.applied.contains { $0.0 == 7892 })
        prober.samples["shadowrocket"] = sample("shadowrocket", ms: 30)
        let manual = engine.switchLine("shadowrocket", source: .window, reason: nil)
        XCTAssertTrue(manual.ok, manual.message)
        XCTAssertEqual(native.applied.map(\.0), [1082])
        XCTAssertTrue(ctl.switchCalls().isEmpty)
        XCTAssertFalse(engine.pauseState(clientID: "shadowrocket").paused)
        native.forbid = true
        let blocked = engine.switchLine("shadowrocket", source: .menu, reason: nil)
        XCTAssertFalse(blocked.ok)
        XCTAssertEqual(native.applied.map(\.0), [1082])
    }

    func testDisconnectedJilianyunIsNotSelected() {
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = FakeNative()
        native.view = SystemView(processes: ["极连云"])
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            native: native
        )
        let attempt = engine.switchLine("jilianyun", source: .menu, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("没有发现对应进程"))
        XCTAssertTrue(native.applied.isEmpty)
    }

    func testReadOnlyCLIDoesNotRequireExternalControl() {
        let dir = makeTempDir()
        let status = CLIMain.run(["status"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertEqual(status.code, 0, status.body)
        XCTAssertTrue(status.body.contains("\"switched\":false"))
        let check = CLIMain.run(["check"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertEqual(check.code, 0, check.body)
        XCTAssertFalse(check.body.contains("api_disabled"))
        let secrets = CLIMain.run(["secrets"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertFalse(secrets.body.contains("http"))
        let blocked = CLIMain.run(["auto", "off"], paths: AppPaths(root: dir), env: [:], system: SystemView())
        XCTAssertTrue(blocked.body.contains("api_disabled"))
    }
}

private final class FakeNative: NativeControlling {
    private let lock = NSLock()
    private var stored = SystemView()
    private let appliedStore = LockedStore<(Int, ProxyProtocol)>()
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
    var applied: [(Int, ProxyProtocol)] { appliedStore.values }
    var forbid = false

    func readSystem() -> SystemView { view }

    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        if forbid {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        appliedStore.append((port, kind))
        var next = view
        switch kind {
        case .http:
            next.httpEnabled = true
            next.httpHost = "127.0.0.1"
            next.httpPort = port
            next.httpsEnabled = true
            next.httpsHost = "127.0.0.1"
            next.httpsPort = port
            next.socksEnabled = false
        case .socks:
            next.socksEnabled = true
            next.socksHost = "127.0.0.1"
            next.socksPort = port
            next.httpEnabled = false
            next.httpsEnabled = false
        }
        view = next
        return CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port)\n", stderr: "")
    }

    func openApplication(_ name: String) -> CtlResult {
        CtlResult(code: 0, stdout: name, stderr: "")
    }

    func openBundle(_ bundleID: String) -> CtlResult {
        CtlResult(code: 0, stdout: bundleID, stderr: "")
    }
}

private final class RecordingClash: ClashPicturing {
    private let secretStore = LockedStore<String?>()
    var secrets: [String?] { secretStore.values }
    func pictureUnix(path: String, secret: String?) -> ClashPicture { .unavailable }
    func nodeDelay(port: Int, unixPath: String, secret: String?, node: String) -> (milliseconds: Int?, timedOut: Bool) {
        _ = (port, unixPath, secret, node)
        return (nil, true)
    }

    func setTun(port: Int, unixPath: String, secret: String?, enabled: Bool) -> CtlResult {
        _ = (port, unixPath, secret, enabled)
        return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
    }

    func selectNode(port: Int, unixPath: String, secret: String?, group: String, node: String) -> CtlResult {
        _ = (port, unixPath, secret, group, node)
        return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
    }
    func picture(port: Int, secret: String?) -> ClashPicture {
        secretStore.append(secret)
        guard secret == "fixture-marker" else { return .needsSecret }
        return ClashJSON.picture(
            proxiesJSON: #"{"proxies":{"GLOBAL":{"type":"Selector","all":[],"now":"DIRECT"}}}"#,
            providersJSON: "",
            delayStatus: 404
        )
    }
}

private final class ClashAuthServer {
    let port: Int
    let secret: String
    private let fd: Int32
    private let state = NSLock()
    private var running = true

    init(secret: String) throws {
        self.secret = secret
        fd = try Sock.tcp()
        try Sock.bindLoopback(fd, port: 0)
        if listen(fd, 8) != 0 { throw SockError.failed("listen") }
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
            let data = (try? Sock.recvSome(client, max: 4096, deadline: Date().addingTimeInterval(1))) ?? Data()
            let text = String(data: data, encoding: .utf8) ?? ""
            let allowed = text.lowercased().contains("authorization: bearer \(secret)")
            let payload = allowed ? #"{"proxies":{"GLOBAL":{"type":"Selector","all":[],"now":"DIRECT"}}}"# : ""
            let status = allowed ? "200 OK" : "401 Unauthorized"
            let response = "HTTP/1.1 \(status)\r\nContent-Length: \(payload.utf8.count)\r\nConnection: close\r\n\r\n\(payload)"
            _ = try? Sock.sendAll(client, data: Data(response.utf8), deadline: Date().addingTimeInterval(1))
            Sock.close(client)
        }
    }
}

private final class PortSites: SiteChecking {
    let upPort: Int
    init(upPort: Int) { self.upPort = upPort }
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        if target.group == .local {
            return SiteSample(target: target, status: 200, latencyMs: 20, error: nil)
        }
        let up = proxyPort == upPort
        return SiteSample(target: target, status: up ? 204 : 599, latencyMs: up ? 30 : nil, error: up ? nil : "不通")
    }
}
