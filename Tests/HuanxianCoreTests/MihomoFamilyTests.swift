import XCTest
@testable import HuanxianCore

final class MihomoFamilyTests: XCTestCase {
    func testDiscoversSwiftGateJilianyunAndVergeWithoutLoggingSecret() {
        let marker = "fixture-marker"
        let records = [
            ProcessRecord(pid: 11, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/swiftgate -ext-ctl-unix /tmp/swiftgate.sock -secret \(marker)"),
            ProcessRecord(pid: 22, name: "jilianyunCore", command: "/Applications/极连云.app/Contents/MacOS/jilianyunCore -d /tmp/jilianyun -ext-ctl 127.0.0.1:29090 -secret \(marker)"),
            ProcessRecord(pid: 33, name: "verge-mihomo", command: "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo -d /tmp/verge"),
            ProcessRecord(pid: 44, name: "mihomo", command: "mihomo -d /tmp/mihomo -f /tmp/mihomo/config.yaml"),
        ]
        let tcp = [
            PortListener(port: 17890, process: "jilianyunCore", pid: 22),
            PortListener(port: 29090, process: "jilianyunCore", pid: 22),
            PortListener(port: 7897, process: "verge-mihomo", pid: 33),
            PortListener(port: 7890, process: "mihomo", pid: 44),
        ]
        let unix = [SocketListener(path: "/tmp/swiftgate.sock", process: "core", pid: 11)]
        let configs = [
            "/tmp/verge/config.yaml": "mixed-port: 7897\nexternal-controller-unix: /tmp/verge/verge-mihomo.sock\nsecret: \(marker)\n",
            "/tmp/mihomo/config.yaml": "mixed-port: 7890\nexternal-controller: 127.0.0.1:9090\nsecret: \(marker)\ntun:\n  enable: true\n",
            "/tmp/jilianyun/config.yaml": String(repeating: "x", count: 120),
        ]
        let found = MihomoFamily.discover(records: records, tcp: tcp, unix: unix, configs: configs)
        let swiftgate = found.first { $0.clientID == "swiftgate" }
        XCTAssertEqual(swiftgate?.controllerSocket, "/tmp/swiftgate.sock")
        XCTAssertEqual(swiftgate?.secret, marker)
        XCTAssertEqual(swiftgate?.mixedPort, 0)
        let jilian = found.first { $0.clientID == "jilianyun" }
        XCTAssertEqual(jilian?.mixedPort, 17890)
        XCTAssertEqual(jilian?.controllerPort, 29090)
        XCTAssertEqual(jilian?.secret, marker)
        XCTAssertNil(MihomoConfigText.runtimeFields(in: configs["/tmp/jilianyun/config.yaml"] ?? ""))
        let verge = found.first { $0.clientID == "clashverge" }
        XCTAssertEqual(verge?.mixedPort, 7897)
        XCTAssertEqual(verge?.controllerSocket, "/tmp/verge/verge-mihomo.sock")
        let clash = found.first { $0.clientID == "clash" }
        XCTAssertEqual(clash?.mixedPort, 7890)
        XCTAssertEqual(clash?.controllerPort, 9090)
        XCTAssertTrue(clash?.tun == true)
        let encoded = found.map { "\($0.clientID) \($0.mixedPort) \($0.note)" }.joined(separator: "\n")
        XCTAssertFalse(encoded.contains(marker))
    }

    func testSwiftGateStdinCoreSplitsControllerAndNodeListeners() {
        let command = "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /Users/x/Library/Application Support/ShuttleClient/profiles/abc/mihomo -f -"
        let records = [ProcessRecord(pid: 7, name: "core", command: command)]
        let tcp = [7898, 55440, 55441, 55442, 55450, 55466].map { PortListener(port: $0, process: "core", pid: 7) }
        let probes: [Int: PortRole] = [
            7898: PortRole(unauthorized: false, proxyAlive: true),
            55440: PortRole(unauthorized: true, proxyAlive: false),
            55441: PortRole(unauthorized: false, proxyAlive: false),
            55442: PortRole(unauthorized: false, proxyAlive: true),
            55450: PortRole(unauthorized: false, proxyAlive: true),
            55466: PortRole(unauthorized: false, proxyAlive: true),
        ]
        let found = MihomoFamily.discover(records: records, tcp: tcp, unix: [], configs: ["-": "secret: hidden"], probes: probes)
        let gate = found[0]
        XCTAssertEqual(gate.clientID, "swiftgate")
        XCTAssertTrue(gate.bundleID.hasPrefix("com.shuttle.client."))
        XCTAssertEqual(gate.mixedPort, 7898)
        XCTAssertEqual(gate.controllerPort, 55440)
        XCTAssertEqual(gate.secret, "")
        XCTAssertEqual(gate.nodePorts, [55442, 55450, 55466])
        XCTAssertEqual(gate.note, "控制接口需要密钥，SwiftGate 不公开")
        XCTAssertTrue(ListenerLayout.isController(status: 401, body: #"{"message":"Unauthorized"}"#))
        let generic = ListenerLayout.split(
            listening: [7890, 9090, 21001, 21002, 21003],
            probes: [
                7890: PortRole(unauthorized: false, proxyAlive: true),
                9090: PortRole(unauthorized: true, proxyAlive: false),
                21001: PortRole(unauthorized: false, proxyAlive: true),
                21002: PortRole(unauthorized: false, proxyAlive: true),
                21003: PortRole(unauthorized: false, proxyAlive: true),
            ],
            preferredMixed: 0,
            knownController: 0
        )
        XCTAssertEqual(generic.controller, 9090)
        XCTAssertEqual(generic.mixed, 7890)
        XCTAssertEqual(generic.nodes, [21001, 21002, 21003])
    }

    func testSwiftGateNodeClickUsesThatPortAndFallsBackToMixed() {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 0, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let command = "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /Users/x/Library/Application Support/ShuttleClient/profiles/abc/mihomo -f -"
        let native = FamilyNative()
        native.view = SystemView(
            listeners: [7898, 55440, 55441, 55442, 55450].map { PortListener(port: $0, process: "core", pid: 7) },
            processes: ["core"],
            records: [ProcessRecord(pid: 7, name: "core", command: command)]
        )
        let pictures = SecretRecordingClash()
        let prober = FakeProber()
        prober.samples["swiftgate"] = sample("swiftgate", ms: 30)
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: prober,
            paths: AppPaths(root: dir),
            native: native,
            clashPictures: pictures,
            portClassifier: FixedPorts([
                7898: PortRole(unauthorized: false, proxyAlive: true),
                55440: PortRole(unauthorized: true, proxyAlive: false),
                55441: PortRole(unauthorized: false, proxyAlive: false),
                55442: PortRole(unauthorized: false, proxyAlive: true),
                55450: PortRole(unauthorized: false, proxyAlive: true),
            ])
        )
        _ = engine.tick()
        let line = engine.snapshot().lines.first { $0.id == "swiftgate" }
        XCTAssertTrue(line?.scriptError.contains("SwiftGate 不公开") == true)
        XCTAssertFalse(line?.scriptError.contains("9090") == true)
        XCTAssertTrue(pictures.secrets.isEmpty)
        let nodes = engine.controllerViews().first { $0.clientID == "swiftgate" }?.nodes ?? []
        XCTAssertEqual(nodes.map(\.name), ["节点 55442", "节点 55450"])
        XCTAssertEqual(nodes.first?.port, 55442)
        let moved = engine.switchListener(clientID: "swiftgate", port: 55442, source: .window)
        XCTAssertTrue(moved.ok)
        XCTAssertEqual(native.applied.last?.0, 55442)
        XCTAssertTrue(pictures.selects.isEmpty)
        native.view.listeners = [7898, 55440].map { PortListener(port: $0, process: "core", pid: 7) }
        let fallback = engine.switchListener(clientID: "swiftgate", port: 55442, source: .window)
        XCTAssertTrue(fallback.ok)
        XCTAssertEqual(native.applied.last?.0, 7898)
        XCTAssertTrue(engine.logsText().contains("已变"))
        XCTAssertFalse(engine.logsText().contains("secure-storage"))
    }

    func testExistingClientsStayAndSuggestionsAreNotEnabled() throws {
        let dir = makeTempDir()
        let url = dir.appendingPathComponent("clients.json")
        let raw = """
        [{"id":"shadowrocket","label":"小火箭","proxyPort":1082,"protocol":"socks","enabled":true,"order":0,"mode":"native","scriptPath":""}]
        """
        try raw.write(to: url, atomically: true, encoding: .utf8)
        let loaded = ClientCatalog.loadOrCreate(at: url, vpnCtlPath: "/tmp/vpn_ctl.sh")
        XCTAssertEqual(loaded.map(\.id), ["shadowrocket"])
        XCTAssertFalse(loaded.contains { $0.id == "swiftgate" })
        let suggestions = MihomoFamily.suggestions(
            appPaths: ["/Applications/SwiftGate.app", "/Applications/Clash Verge.app"],
            existingIDs: loaded.map(\.id)
        )
        XCTAssertEqual(suggestions.map(\.id), ["swiftgate", "clashverge"])
        XCTAssertFalse(suggestions.contains { $0.id == "jilianyun" })
    }

    func testDisconnectedSwiftGatePausesAndNodeSwitchHidesSecret() {
        let now = Date(timeIntervalSince1970: 2_200_000_000)
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 0, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let native = FamilyNative()
        let box = Box(now)
        let pictures = SecretRecordingClash()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            sites: FamilySites(),
            native: native,
            clashPictures: pictures
        )
        for _ in 0..<3 {
            engine.noteWake()
            _ = engine.tick()
            box.now = box.now.addingTimeInterval(40)
        }
        let pause = engine.pauseState(clientID: "swiftgate")
        XCTAssertTrue(pause.paused, pause.banner)
        XCTAssertTrue(engine.snapshot().lines.first { $0.id == "swiftgate" }?.scriptError.contains("客户端未连接") == true)
        XCTAssertTrue(native.applied.isEmpty)
        let blocked = engine.switchLine("swiftgate", source: SwitchOrigin.menu, reason: nil)
        XCTAssertFalse(blocked.ok)
        XCTAssertTrue(blocked.message.contains("没有发现对应进程"))
        XCTAssertTrue(native.applied.isEmpty)
        XCTAssertFalse(engine.logsText().contains("fixture-marker"))
        XCTAssertEqual(engine.selectMihomoNode(clientID: "swiftgate", group: "GLOBAL", node: "香港 01"), "没有控制器，按整个客户端检测")
    }

    func testControllerSelectIsForbiddenAndSecretStaysOutOfTheResult() {
        let dir = makeTempDir()
        let config = dir.appendingPathComponent("config.yaml")
        try? "mixed-port: 17890\nexternal-controller: 127.0.0.1:29090\nsecret: fixture-marker\n".write(to: config, atomically: true, encoding: .utf8)
        ClientCatalog.save([
            ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let native = FamilyNative()
        native.view = SystemView(
            listeners: [PortListener(port: 17890, process: "jilianyunCore", pid: 22), PortListener(port: 29090, process: "jilianyunCore", pid: 22)],
            processes: ["jilianyunCore"],
            records: [ProcessRecord(pid: 22, name: "jilianyunCore", command: "/Applications/极连云.app/Contents/MacOS/jilianyunCore -d \(dir.path) -ext-ctl 127.0.0.1:29090")]
        )
        let pictures = SecretRecordingClash()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            native: native,
            clashPictures: pictures
        )
        _ = engine.tick()
        let line = engine.snapshot().lines.first { $0.id == "jilianyun" }
        XCTAssertFalse(line?.scriptError.contains("客户端未连接") == true)
        XCTAssertFalse(line?.scriptError.contains("fixture-marker") == true)
        XCTAssertTrue(pictures.secrets.contains("fixture-marker"))
        let message = engine.selectMihomoNode(clientID: "jilianyun", group: "GLOBAL", node: "香港 01")
        XCTAssertEqual(message, "禁止切换节点")
        XCTAssertFalse(message.contains("fixture-marker"))
        XCTAssertFalse(engine.logsText().contains("fixture-marker"))
        XCTAssertFalse(JSONCoders.stringify(engine.snapshot()).contains("fixture-marker"))
        XCTAssertTrue(pictures.selects.contains { $0.node == "香港 01" && $0.port == 29090 })
    }
}

private final class FamilyNative: NativeControlling {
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
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        appliedStore.append((port, kind))
        return CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}

private final class FixedPorts: PortClassifying {
    private let lock = NSLock()
    private var roles: [Int: PortRole]
    init(_ roles: [Int: PortRole]) { self.roles = roles }
    func classify(ports: [Int]) -> [Int: PortRole] {
        lock.lock()
        let copy = roles
        lock.unlock()
        var found: [Int: PortRole] = [:]
        for port in ports { if let role = copy[port] { found[port] = role } }
        return found
    }
}

private final class FamilySites: SiteChecking {
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        let status = target.group == .local ? 200 : 599
        return SiteSample(target: target, status: status, latencyMs: nil, error: status == 200 ? nil : "不通")
    }
}

private final class SecretRecordingClash: ClashPicturing {
    private let secretStore = LockedStore<String>()
    private let selectStore = LockedStore<(port: Int, node: String)>()
    var secrets: [String] { secretStore.values }
    var selects: [(port: Int, node: String)] { selectStore.values }

    func picture(port: Int, secret: String?) -> ClashPicture {
        if let secret { secretStore.append(secret) }
        return ClashJSON.picture(
            proxiesJSON: #"{"proxies":{"GLOBAL":{"type":"Selector","all":["香港 01"],"now":"香港 01"},"香港 01":{"type":"Vless"}}}"#,
            providersJSON: "",
            delayStatus: 0
        )
    }

    func pictureUnix(path: String, secret: String?) -> ClashPicture {
        if let secret { secretStore.append(secret) }
        _ = path
        return .unavailable
    }

    func nodeDelay(port: Int, unixPath: String, secret: String?, node: String) -> (milliseconds: Int?, timedOut: Bool) {
        _ = (port, unixPath, secret, node)
        return (nil, true)
    }

    func setTun(port: Int, unixPath: String, secret: String?, enabled: Bool) -> CtlResult {
        _ = (port, unixPath, secret, enabled)
        return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
    }

    func selectNode(port: Int, unixPath: String, secret: String?, group: String, node: String) -> CtlResult {
        _ = (unixPath, secret, group)
        selectStore.append((port, node))
        return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
    }
}
