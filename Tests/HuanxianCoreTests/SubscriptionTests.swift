import XCTest
@testable import HuanxianCore

final class SubscriptionTests: XCTestCase {
    func testParsersAndDirectProvider() {
        let header = "upload=100; download=300; total=1000; expire=1893456000"
        let summary = SubscriptionText.summarize(body: clashBody, userInfo: header)
        XCTAssertEqual(summary.format, "clash")
        XCTAssertEqual(summary.nodes, 2)
        XCTAssertEqual(SubscriptionText.remaining(upload: 100, download: 300, total: 1000), "剩余 600 B")
        XCTAssertEqual(SubscriptionText.expire(1893456000), "到期 2030-01-01")
        let raw = "ss://fixture-marker@example.test:443#a\nvmess://fixture-marker\n"
        let encoded = Data(raw.utf8).base64EncodedString()
        let decoded = SubscriptionText.summarize(body: encoded, userInfo: "")
        XCTAssertEqual(decoded.format, "base64")
        XCTAssertEqual(decoded.nodes, 2)
        let yaml = """
        proxy-providers:
          old:
            type: http
            url: "https://example.test/old"
            proxy: PROXY
        rules:
          - MATCH,PROXY
        """
        let updated = MihomoConfigEdit.installingDirectProvider(yaml: yaml, provider: "s1234567", url: "https://example.test/fixture-marker")
        XCTAssertTrue(updated?.contains("proxy: DIRECT") == true)
        XCTAssertTrue(updated?.contains("DOMAIN,example.test,DIRECT") == true)
        let rules = updated?.split(separator: "\n").map(String.init) ?? []
        let firstRule = rules.first { $0.contains("DOMAIN,") || $0.contains("MATCH") }
        XCTAssertTrue(firstRule?.contains("DOMAIN,example.test,DIRECT") == true)
        let provider = rules.drop { !$0.contains("s1234567:") }
        XCTAssertTrue(provider.contains { $0.contains("proxy: DIRECT") })
        let link = ShadowrocketLink.addSubscription(url: "https://example.test/fixture-marker", remark: "主订阅")
        XCTAssertTrue(link?.hasPrefix("shadowrocket://add/sub://") == true)
        let payload = link?.dropFirst("shadowrocket://add/sub://".count).split(separator: "?").first.map(String.init) ?? ""
        let opened = String(data: Data(base64Encoded: payload) ?? Data(), encoding: .utf8)
        XCTAssertEqual(opened, "https://example.test/fixture-marker")
        let body = """
        proxies:
          - name: 香港 01
            type: vless
          - name: 套餐到期
            type: vless
          - name: 剩余流量
            type: vless
          - name: 关站公告
            type: vless
        proxy-groups:
          - name: 自动选择
            type: url-test
            filter: "美国|日本"
        """
        let counted = SubscriptionText.summarize(body: body, userInfo: "")
        XCTAssertEqual(counted.nodes, 1)
        XCTAssertTrue(counted.notice.contains("自动选择"))
        XCTAssertTrue(counted.notice.contains("没有匹配到节点"))
        let links = "vless://node@example.test:443#香港\nvless://node@example.test:443#套餐到期\n"
        XCTAssertEqual(SubscriptionText.summarize(body: Data(links.utf8).base64EncodedString(), userInfo: "").nodes, 1)
    }

    func testSharedSubscriptionStaysOutOfAPIAndSkipsUnsupportedClients() throws {
        let dir = makeTempDir()
        let secrets = MemorySecretStore()
        let fetcher = FixtureFetch()
        let opener = RecordingOpener()
        let engine = Engine(
            scripts: FakeCtl(fields: [:]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            secrets: secrets,
            fetcher: fetcher,
            links: opener
        )
        let marker = "fixture-marker"
        XCTAssertEqual(
            engine.saveSharedSubscription(id: nil, label: "主订阅", url: "https://example.test/\(marker)", clients: ["jilianyun"]),
            "只能分配给 mihomo 或小火箭"
        )
        XCTAssertNil(engine.saveSharedSubscription(id: nil, label: "主订阅", url: "https://example.test/\(marker)", clients: ["clash", "shadowrocket"]))
        let listed = JSONCoders.stringify(engine.sharedSubscriptions())
        XCTAssertFalse(listed.contains(marker))
        XCTAssertTrue(listed.contains("example.test"))
        XCTAssertEqual(engine.sharedSubscriptions().first?.clients, ["clash", "shadowrocket"])
        let id = try XCTUnwrap(engine.sharedSubscriptions().first?.id)
        let inspected = engine.inspectSharedSubscription(id: id)
        XCTAssertTrue(inspected.contains("2 个节点"))
        XCTAssertTrue(inspected.contains("剩余 600 B"))
        XCTAssertFalse(inspected.contains(marker))
        XCTAssertFalse(JSONCoders.stringify(engine.sharedSubscriptions()).contains(marker))
        let home = dir.appendingPathComponent("home")
        let configDir = home.appendingPathComponent(".config/mihomo")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let config = configDir.appendingPathComponent("config.yaml")
        try "rules:\n  - MATCH,PROXY\n".write(to: config, atomically: true, encoding: .utf8)
        let preview = try XCTUnwrap(engine.previewSharedImport(id: id))
        XCTAssertFalse(preview.lines.joined().contains(marker))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8).contains("DIRECT"), false)
        let done = engine.confirmSharedImport(id: id, home: home.path)
        XCTAssertTrue(done.contains("已备份并写入 mihomo"))
        XCTAssertTrue(done.contains("已打开小火箭"))
        XCTAssertFalse(done.contains(marker))
        XCTAssertFalse(engine.logsText().contains(marker))
        let written = try String(contentsOf: config, encoding: .utf8)
        XCTAssertTrue(written.contains("proxy: DIRECT"))
        XCTAssertTrue(written.contains("DOMAIN,example.test,DIRECT"))
        let backup = config.appendingPathExtension("huanxian-backup")
        XCTAssertTrue(try String(contentsOf: backup, encoding: .utf8).contains("MATCH,PROXY"))
        XCTAssertEqual(opener.opened.count, 1)
        XCTAssertTrue(opener.opened[0].hasPrefix("shadowrocket://add/sub://"))
        XCTAssertFalse(UniversalClients.ids.contains("jilianyun"))
    }

    private var clashBody: String {
        """
        proxies:
          - name: a
            type: ss
          - name: b
            type: vmess
        proxy-groups:
          - name: PROXY
            type: select
            proxies:
              - a
        """
    }
}

private final class FixtureFetch: SubscriptionFetching {
    func fetch(url: String) -> SubscriptionFetch {
        let body = """
        proxies:
          - name: a
            type: ss
          - name: b
            type: vmess
        """
        return SubscriptionFetch(status: 200, body: body, userInfo: "upload=100; download=300; total=1000; expire=1893456000", error: nil)
    }
}

private final class RecordingOpener: LinkOpening {
    private let store = LockedStore<String>()
    var opened: [String] { store.values }
    func open(url: String) -> String? {
        store.append(url)
        return nil
    }
}
