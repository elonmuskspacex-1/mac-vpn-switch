import XCTest
@testable import HuanxianCore

final class MenuStatusTests: XCTestCase {
    func testScutilHttp1082BeatsRememberedSwiftGate() {
        let text = """
        <dictionary> {
          HTTPEnable : 1
          HTTPPort : 1082
          HTTPProxy : 127.0.0.1
          HTTPSEnable : 1
          HTTPSPort : 1082
          HTTPSProxy : 127.0.0.1
          SOCKSEnable : 0
          ProxyAutoConfigEnable : 0
        }
        """
        let parsed = ScutilProxyText.read(text)
        XCTAssertEqual(parsed?.httpEnabled, true)
        XCTAssertEqual(parsed?.httpPort, 1082)
        XCTAssertEqual(parsed?.httpsPort, 1082)
        XCTAssertEqual(parsed?.socksEnabled, false)
        let system = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 1082,
            httpsEnabled: true,
            httpsHost: "127.0.0.1",
            httpsPort: 1082,
            listeners: [PortListener(port: 1082, process: "Shadowrocket", pid: 2), PortListener(port: 7898, process: "core", pid: 7)],
            processes: ["Shadowrocket", "core"],
            records: [
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 7, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg -f -"),
            ]
        )
        let shown = ProxyDisplay.status(
            system: system,
            ports: ["shadowrocket": 1082, "swiftgate": 7898],
            labels: ["shadowrocket": "小火箭", "swiftgate": "SwiftGate"],
            protocols: ["shadowrocket": "socks", "swiftgate": "http"],
            rememberedID: "swiftgate",
            rememberedProxy: "127.0.0.1:7898"
        )
        let menu = StatusText.menu(activeLabel: shown.label, proxy: shown.consistent ? shown.proxy : shown.note)
        XCTAssertNotEqual(menu, "当前 SwiftGate  127.0.0.1:7898")
        XCTAssertFalse(menu.hasPrefix("当前 SwiftGate"))
        XCTAssertTrue(menu.contains("1082"))
        XCTAssertTrue(menu.contains("不一致") || menu.contains("小火箭"))
        XCTAssertEqual(shown.label, "小火箭")
    }

    func testEngineMenuSnapshotUsesTheLiveProxy() {
        let dir = makeTempDir()
        ClientCatalog.save(ClientCatalog.defaults(vpnCtlPath: ""), to: AppPaths(root: dir).clients)
        let native = MenuNative()
        native.view = SystemView(
            httpEnabled: true,
            httpHost: "127.0.0.1",
            httpPort: 1082,
            httpsEnabled: true,
            httpsHost: "127.0.0.1",
            httpsPort: 1082,
            listeners: [
                PortListener(port: 1082, process: "Shadowrocket", pid: 2),
                PortListener(port: 7898, process: "core", pid: 7),
            ],
            processes: ["Shadowrocket", "core"],
            records: [
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 7, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg -f -"),
            ]
        )
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            env: ["HUANXIAN_FORBID_SWITCH": "1"],
            native: native
        )
        let snap = engine.tick().0
        let menu = StatusText.menu(activeLabel: snap.activeLabel, proxy: snap.proxy)
        XCTAssertNotEqual(menu, "当前 SwiftGate  127.0.0.1:7898")
        XCTAssertFalse(menu.hasPrefix("当前 SwiftGate"))
        XCTAssertTrue(menu.contains("1082"), menu)
        XCTAssertEqual(snap.lines.first { $0.id == "shadowrocket" }?.active, true)
        XCTAssertEqual(snap.lines.first { $0.id == "swiftgate" }?.active, false)
        XCTAssertFalse(snap.autoTun)
        XCTAssertFalse(snap.autoManage)
    }
}

private final class MenuNative: NativeControlling {
    var view = SystemView()
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 126, stdout: "", stderr: "forbidden\n")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 126, stdout: "", stderr: "forbidden\n") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 126, stdout: "", stderr: "forbidden\n") }
}
