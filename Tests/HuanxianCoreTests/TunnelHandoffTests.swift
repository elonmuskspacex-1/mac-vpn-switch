import XCTest
@testable import HuanxianCore

/// These tests use doubles. They must not call scutil or networksetup.
final class TunnelHandoffTests: XCTestCase {
    func testParserAndCommandArgumentsDoNotTouchTheSystem() {
        let text = """
        Available network connection services in the current set (*=enabled):
        * (Connected)   A1B2C3D4-E5F6-7890-ABCD-EF1234567890 VPN (com.liguangming.Shadowrocket.MacPacketTunnel) "Shadowrocket" [VPN:com.liguangming.Shadowrocket.MacPacketTunnel]
        * (Disconnected) 11111111-2222-3333-4444-555555555555 VPN (Other) "Other VPN" [VPN:Other]
        """
        let rows = VPNServiceList.parse(text)
        XCTAssertEqual(rows.map(\.id), ["Shadowrocket", "Other VPN"])
        XCTAssertEqual(rows.map(\.connected), [true, false])
        XCTAssertEqual(rows.map(\.shadowrocket), [true, false])
        XCTAssertEqual(VPNControl.listArguments(), ["--nc", "list"])
        XCTAssertEqual(VPNControl.stopArguments("Shadowrocket"), ["--nc", "stop", "Shadowrocket"])
        XCTAssertEqual(VPNControl.startArguments("Shadowrocket"), ["--nc", "start", "Shadowrocket"])
        XCTAssertFalse(VPNControl.isSafe("-Shadowrocket"))
        XCTAssertEqual(ShadowrocketVPN.disconnectURL, "shadowrocket://disconnect")
        let up = SystemView(processes: ["MacPacketTunnel"], defaultInterface: "utun6")
        XCTAssertEqual(
            TunnelHandoff.plan(clientID: "shadowrocket", system: up, services: [rows[0]], canPatch: false, canAccessibility: false),
            .systemVPN("Shadowrocket")
        )
        XCTAssertEqual(
            TunnelHandoff.plan(clientID: "clash", system: tunned("mihomo"), services: [], canPatch: true, canAccessibility: false),
            .controller
        )
        XCTAssertEqual(
            TunnelHandoff.plan(
                clientID: "jilianyun",
                system: SystemView(
                    processes: ["jilianyunCore"],
                    tunAddresses: ["198.18.0.1"],
                    defaultInterface: "utun6",
                    records: [ProcessRecord(pid: 3, name: "jilianyunCore", command: "/Applications/极连云.app/Contents/MacOS/jilianyunCore")]
                ),
                services: [],
                canPatch: false,
                canAccessibility: false
            ),
            .needController
        )
        XCTAssertEqual(
            TunnelHandoff.plan(clientID: "swiftgate", system: tunned("SwiftGate.app"), services: [], canPatch: false, canAccessibility: false),
            .needAccessibility
        )
    }

    func testSwitchClosesShadowrocketBeforeOpeningTheTarget() {
        let native = rocketNative()
        let attempt = engine(native: native, answers: [true, true]).switchLine("clash", source: .menu, reason: nil)
        XCTAssertTrue(attempt.ok, attempt.message)
        XCTAssertEqual(native.events, ["stop Shadowrocket", "proxy 7890"])
        XCTAssertLessThan(native.events.firstIndex(of: "stop Shadowrocket") ?? 9, native.events.firstIndex(of: "proxy 7890") ?? 0)
        XCTAssertEqual(native.view.httpPort, 7890)
        XCTAssertEqual(native.view.defaultInterface, "en0")
        XCTAssertFalse(native.services.contains { $0.connected })
        XCTAssertTrue(native.view.processes.contains("Shadowrocket"))
        XCTAssertFalse(native.view.processes.contains("MacPacketTunnel"))
    }

    func testProbeFailureDoesNotTouchTheCurrentLine() {
        let native = rocketNative()
        let before = native.view
        let attempt = engine(native: native, answers: [false]).switchLine("clash", source: .auto, reason: "评分不够")
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("探测不通"))
        XCTAssertTrue(attempt.message.contains("未改"))
        XCTAssertTrue(native.events.isEmpty)
        XCTAssertEqual(native.view, before)
        XCTAssertTrue(native.services.allSatisfy(\.connected))
    }

    func testOpenFailureRestoresTheTunnelAndProxy() {
        let native = rocketNative()
        native.failNextOpen = true
        let attempt = engine(native: native, answers: [true]).switchLine("clash", source: .window, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("恢复"))
        XCTAssertEqual(native.events, ["stop Shadowrocket", "proxy 7890", "start Shadowrocket", "proxy 1082"])
        XCTAssertLessThan(native.events.firstIndex(of: "stop Shadowrocket") ?? 9, native.events.firstIndex(of: "proxy 7890") ?? 0)
        XCTAssertGreaterThan(native.events.firstIndex(of: "start Shadowrocket") ?? 0, native.events.firstIndex(of: "proxy 7890") ?? 9)
        XCTAssertEqual(native.view.socksPort, 1082)
        XCTAssertTrue(native.services.contains { $0.connected })
        XCTAssertEqual(native.view.defaultInterface, "utun6")
    }

    func testReadbackStillOn1082RollsBack() {
        let native = rocketNative()
        native.holdReadback = true
        let attempt = engine(native: native, answers: [true]).switchLine("clash", source: .auto, reason: "Telegram 断")
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("1082"))
        XCTAssertTrue(attempt.message.contains("恢复"))
        XCTAssertEqual(native.events.first, "stop Shadowrocket")
        XCTAssertEqual(native.events.dropFirst().first, "proxy 7890")
        XCTAssertTrue(native.events.contains("start Shadowrocket"))
        XCTAssertEqual(native.events.last, "proxy 1082")
        XCTAssertEqual(native.view.socksPort, 1082)
        XCTAssertTrue(native.services.contains { $0.connected })
        XCTAssertEqual(native.view.defaultInterface, "utun6")
    }

    func testClashTunIsPatchedOffBeforeProxyAndRestoredOnFailure() {
        let native = HandoffNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7890,
            httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 7890,
            listeners: [
                PortListener(port: 7890, process: "mihomo", pid: 4),
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
            ],
            processes: ["mihomo"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [
                ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp/mihomo -ext-ctl 127.0.0.1:9090 -secret fixture"),
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
            ]
        )
        native.failNextOpen = true
        let actor = PatchActor()
        actor.native = native
        let attempt = engine(native: native, answers: [true], actor: actor).switchLine("shadowrocket", source: .menu, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertEqual(actor.events, ["tun off", "tun on"])
        XCTAssertEqual(native.events, ["proxy 1082", "proxy 7890"])
        XCTAssertLessThan(actor.events.firstIndex(of: "tun off") ?? 1, 1)
        XCTAssertTrue(attempt.message.contains("恢复") || actor.events.last == "tun on")
        XCTAssertEqual(native.view.defaultInterface, "utun6")
        XCTAssertFalse(attempt.message.contains("fixture"))
    }

    func testSwiftGateTunnelThatCannotBeClosedBlocksTheSwitch() {
        let native = HandoffNative()
        native.view = SystemView(
            httpEnabled: true, httpHost: "127.0.0.1", httpPort: 7898,
            httpsEnabled: true, httpsHost: "127.0.0.1", httpsPort: 7898,
            listeners: [
                PortListener(port: 7898, process: "core", pid: 8),
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
            ],
            processes: ["SwiftGate", "Shadowrocket"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [
                ProcessRecord(pid: 8, name: "SwiftGate", command: "/Applications/SwiftGate.app/Contents/MacOS/SwiftGate"),
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
            ]
        )
        let attempt = engine(native: native, answers: [true]).switchLine("shadowrocket", source: .window, reason: nil)
        XCTAssertFalse(attempt.ok)
        XCTAssertTrue(attempt.message.contains("SwiftGate"))
        XCTAssertTrue(attempt.message.contains("没有切换"))
        XCTAssertTrue(native.events.isEmpty)
        XCTAssertEqual(native.view.httpPort, 7898)
        XCTAssertEqual(native.view.defaultInterface, "utun6")
    }

    private func engine(native: HandoffNative, answers: [Bool], actor: TunActing? = nil) -> Engine {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .native, scriptPath: ""),
            ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 2, mode: .native, scriptPath: ""),
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 7898, proxyProtocol: .http, apiPort: nil, enabled: true, order: 3, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        return Engine(
            scripts: FakeCtl(fields: [:]),
            prober: SeqProber(answers: answers),
            paths: AppPaths(root: dir),
            native: native,
            tunActor: actor,
            linger: { _ in }
        )
    }

    private func rocketNative() -> HandoffNative {
        let native = HandoffNative()
        native.services = [VPNService(id: "Shadowrocket", connected: true, shadowrocket: true)]
        native.view = SystemView(
            socksEnabled: true, socksHost: "127.0.0.1", socksPort: 1082,
            listeners: [
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
                PortListener(port: 7890, process: "mihomo", pid: 4),
            ],
            processes: ["Shadowrocket", "MacPacketTunnel", "mihomo"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 9, name: "MacPacketTunnel", command: "/Library/SystemExtensions/MacPacketTunnel"),
                ProcessRecord(pid: 4, name: "mihomo", command: "/usr/local/bin/mihomo -d /tmp/mihomo"),
            ]
        )
        return native
    }

    private func tunned(_ marker: String) -> SystemView {
        SystemView(
            processes: [marker],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [ProcessRecord(pid: 1, name: marker, command: marker)]
        )
    }
}

private final class SeqProber: LatencyProbing {
    private let lock = NSLock()
    private var answers: [Bool]
    init(answers: [Bool]) { self.answers = answers }
    func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample {
        lock.lock()
        let up = answers.isEmpty ? false : answers.removeFirst()
        lock.unlock()
        return ProbeSample(client: client, reachable: up, latencyMs: up ? 20 : nil, error: up ? nil : "不通", at: Date())
    }
}

private final class HandoffNative: NativeControlling {
    var view = SystemView()
    var services: [VPNService] = []
    var events: [String] = []
    var failNextOpen = false
    var holdReadback = false

    func readSystem() -> SystemView { view }
    func vpnServices() -> [VPNService] { services }

    func stopVPN(_ service: String) -> CtlResult {
        events.append("stop \(service)")
        services = services.map { VPNService(id: $0.id, connected: false, shadowrocket: $0.shadowrocket) }
        view.defaultInterface = "en0"
        view.tunAddresses = []
        view.processes = view.processes.filter { !$0.lowercased().contains("macpacket") }
        view.records = view.records.filter { !$0.command.contains("MacPacketTunnel") && !$0.name.contains("MacPacket") }
        return CtlResult(code: 0, stdout: "", stderr: "")
    }

    func startVPN(_ service: String) -> CtlResult {
        events.append("start \(service)")
        services = [VPNService(id: service, connected: true, shadowrocket: true)]
        view.defaultInterface = "utun6"
        view.tunAddresses = ["198.18.0.1"]
        if !view.processes.contains("MacPacketTunnel") { view.processes.append("MacPacketTunnel") }
        return CtlResult(code: 0, stdout: "", stderr: "")
    }

    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        events.append("proxy \(port)")
        if failNextOpen {
            failNextOpen = false
            return CtlResult(code: 1, stdout: "", stderr: "设置失败\n")
        }
        if holdReadback { return CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port)\n", stderr: "") }
        switch kind {
        case .http:
            view.httpEnabled = true
            view.httpHost = "127.0.0.1"
            view.httpPort = port
            view.httpsEnabled = true
            view.httpsHost = "127.0.0.1"
            view.httpsPort = port
            view.socksEnabled = false
            view.socksPort = 0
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
    func openURL(_ url: String) -> CtlResult {
        events.append("url \(url)")
        return CtlResult(code: 0, stdout: url, stderr: "")
    }
}

private final class PatchActor: TunActing {
    weak var native: HandoffNative?
    var events: [String] = []
    func patch(endpoint: MihomoEndpoint, enabled: Bool) -> String {
        events.append(enabled ? "tun on" : "tun off")
        if enabled {
            native?.view.defaultInterface = "utun6"
            native?.view.tunAddresses = ["198.18.0.1"]
        } else {
            native?.view.defaultInterface = "en0"
            native?.view.tunAddresses = []
        }
        _ = endpoint
        return enabled ? "已打开 TUN" : "已关闭 TUN"
    }
    func toggleAccessibility(clientID: String, enabled: Bool) -> String {
        _ = (clientID, enabled)
        return "没能点到 SwiftGate 的 TUN"
    }
}
