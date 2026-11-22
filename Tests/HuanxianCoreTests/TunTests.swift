import XCTest
@testable import HuanxianCore

final class TunTests: XCTestCase {
    func testAutoTunStaysOffUntilTheGlobalSwitchIsOn() {
        let idle = TunPolicy.decision(autoEnabled: false, isCurrent: true, proxyReachable: false, kernelUp: true, watchedDown: true)
        XCTAssertNil(idle)
        let switched = TunPolicy.decision(autoEnabled: false, isCurrent: false, proxyReachable: false, kernelUp: true, watchedDown: false)
        XCTAssertNil(switched)
        let leave = TunPolicy.decision(autoEnabled: true, isCurrent: false, proxyReachable: true, kernelUp: true, watchedDown: false)
        XCTAssertEqual(leave?.enable, false)
        XCTAssertTrue(leave?.reason.contains("切走") == true)
        let proxyDown = TunPolicy.decision(autoEnabled: true, isCurrent: true, proxyReachable: false, kernelUp: true, watchedDown: false)
        XCTAssertEqual(proxyDown?.enable, true)
        let watched = TunPolicy.decision(autoEnabled: true, isCurrent: true, proxyReachable: true, kernelUp: true, watchedDown: true)
        XCTAssertEqual(watched?.enable, true)
        let healthy = TunPolicy.decision(autoEnabled: true, isCurrent: true, proxyReachable: true, kernelUp: true, watchedDown: false)
        XCTAssertEqual(healthy?.enable, false)
        let unknown = TunPolicy.decision(autoEnabled: true, isCurrent: true, proxyReachable: nil, kernelUp: true, watchedDown: false)
        XCTAssertEqual(unknown?.enable, false)
    }

    func testOnlyOneTunAndAForeignOwnerBlocks() {
        let owner = TunOwner(clientID: "shadowrocket", label: "小火箭", detail: "小火箭的网络扩展占用了 utun 默认路由")
        let blocked = TunPlan.conflict(enabling: "clash", owner: owner, canDisable: { _ in false })
        XCTAssertTrue(blocked?.contains("小火箭") == true)
        XCTAssertTrue(blocked?.contains("已经开了 TUN") == true)
        let replaceable = TunPlan.conflict(enabling: "swiftgate", owner: TunOwner(clientID: "clash", label: "mihomo", detail: "mihomo 占用了 utun 默认路由"), canDisable: { $0 == "clash" })
        XCTAssertNil(replaceable)
        XCTAssertEqual(
            TunPlan.steps(enabling: "swiftgate", controllableOn: ["clash"]),
            [TunStep(clientID: "clash", enable: false), TunStep(clientID: "swiftgate", enable: true)]
        )
        let system = SystemView(
            processes: ["MacPacketTunnel"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun4"
        )
        XCTAssertEqual(TunSighting.owner(system: system)?.clientID, "shadowrocket")
    }

    func testPatchBodyAndReadback() {
        let body = String(data: TunConfigJSON.patchBody(enabled: true), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("tun"))
        XCTAssertEqual(TunConfigJSON.enabled(in: #"{"tun":{"enable":false}}"#), false)
        XCTAssertEqual(TunRoute.capability(clientID: "swiftgate", hasController: false, hasSecret: false), .accessibility)
        XCTAssertEqual(TunRoute.capability(clientID: "clash", hasController: true, hasSecret: true), .patch)
        if case .manual = TunRoute.capability(clientID: "shadowrocket", hasController: false, hasSecret: false) {
        } else {
            XCTFail("小火箭应提示手动")
        }
        if case .manual = TunRoute.capability(clientID: "jilianyun", hasController: true, hasSecret: false) {
        } else {
            XCTFail("没有密钥的极连云应提示手动")
        }
    }

    func testForbiddenTunReturnsBeforeTheActor() {
        let actor = RecordingTun()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: makeTempDir()),
            env: ["HUANXIAN_FORBID_SWITCH": "1"],
            tunActor: actor
        )
        XCTAssertEqual(engine.setTun(clientID: "clash", enabled: true), "禁止切换")
        XCTAssertEqual(engine.applyAutoTun(), "自动 TUN 关着，不改")
        XCTAssertTrue(engine.setAutoTun(true).contains("禁止切换"))
        XCTAssertTrue(actor.patches.isEmpty)
        let api = ClashAPIController(env: ["HUANXIAN_FORBID_SWITCH": "1"])
        XCTAssertEqual(api.setTun(port: 9, unixPath: "", secret: "fixture-marker", enabled: true).code, 126)
    }

    func testManualOnReportsShadowrocketAndDoesNotToggle() {
        let dir = makeTempDir()
        ClientCatalog.save([
            ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 0, mode: .native, scriptPath: ""),
        ], to: AppPaths(root: dir).clients)
        let native = TunNative()
        native.view = SystemView(
            listeners: [PortListener(port: 7890, process: "mihomo", pid: 4)],
            processes: ["MacPacketTunnel", "mihomo"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6",
            records: [ProcessRecord(pid: 4, name: "mihomo", command: "mihomo -d /tmp/mihomo")]
        )
        let actor = RecordingTun()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            env: [:],
            native: native,
            tunActor: actor
        )
        let message = engine.setTun(clientID: "clash", enabled: true)
        XCTAssertTrue(message.contains("小火箭"))
        XCTAssertTrue(message.contains("已经开了 TUN"))
        XCTAssertTrue(actor.patches.isEmpty)
        XCTAssertTrue(engine.tunStatus().contains("自动 TUN 关"))
        XCTAssertTrue(engine.tunStatus().contains("shadowrocket") == false)
        _ = engine.switchLine("clash", source: .menu, reason: nil)
        XCTAssertTrue(actor.patches.isEmpty)
    }

    func testTunCommandsStayBehindTheExternalSwitch() {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        ClientCatalog.save(scriptPreset(path: "/tmp/test-ctl.sh"), to: paths.clients)
        let off = CLIMain.run(["tun", "on", "clash"], paths: paths, env: ["HUANXIAN_SUPPORT_DIR": dir.path])
        XCTAssertTrue(off.body.contains("外部控制没有打开"))
        let status = CLIMain.run(
            ["tun", "status"],
            paths: paths,
            env: ["HUANXIAN_SUPPORT_DIR": dir.path],
            system: SystemView(processes: ["MacPacketTunnel"], tunAddresses: ["198.18.0.1"], defaultInterface: "utun3")
        )
        XCTAssertTrue(status.body.contains("自动 TUN 关"))
        XCTAssertTrue(status.body.contains("shadowrocket TUN 开"))
        guard case .success(.tunSet("clash", false)) = CLIParser.parse(["tun", "off", "clash"]) else {
            return XCTFail("解析失败")
        }
        guard case .success(.tunAuto(true)) = CLIParser.parse(["tun", "auto", "on"]) else {
            return XCTFail("解析失败")
        }
    }
}

private final class TunNative: NativeControlling {
    var view = SystemView()
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 0, stdout: "", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: "", stderr: "") }
}

private final class RecordingTun: TunActing {
    private let store = LockedStore<(String, Bool)>()
    var patches: [(String, Bool)] { store.values }
    func patch(endpoint: MihomoEndpoint, enabled: Bool) -> String {
        store.append((endpoint.clientID, enabled))
        return enabled ? "已打开 TUN" : "已关闭 TUN"
    }
    func toggleAccessibility(clientID: String, enabled: Bool) -> String {
        store.append((clientID, enabled))
        return enabled ? "已打开 TUN" : "已关闭 TUN"
    }
}
