import Foundation
import XCTest
@testable import HuanxianCore

final class SecretTests: XCTestCase {
    func testMaskHidesPathQueryAndPassword() {
        let link = "https://example.test/provider?token=hidden-value"
        let masked = SecretMask.subscription(link)
        XCTAssertFalse(masked.contains("hidden-value"))
        XCTAssertFalse(masked.contains("provider"))
        XCTAssertTrue(masked.contains("example.test"))
        XCTAssertEqual(SecretMask.password("anything"), "••••••••")
        XCTAssertFalse(SecretMask.username("someone").contains("omeone"))
    }

    func testStoreReplaceDeleteAndAPIOmitsValue() throws {
        let store = MemorySecretStore()
        let marker = "fixture-marker"
        XCTAssertNil(SecretBook.save(store: store, client: "clash", kind: .subscription, value: "https://example.test/\(marker)"))
        XCTAssertNil(SecretBook.save(store: store, client: "jilianyun", kind: .password, value: marker))
        let presence = SecretBook.presence(store: store)
        XCTAssertEqual(presence.first { $0.client == "clash" }?.subscriptionSaved, true)
        XCTAssertEqual(presence.first { $0.client == "jilianyun" }?.passwordSaved, true)
        let encoded = JSONCoders.stringify(SecretStatusEnvelope(ok: true, items: presence))
        XCTAssertFalse(encoded.contains(marker))
        XCTAssertFalse(encoded.contains("example.test"))
        XCTAssertNil(SecretBook.delete(store: store, client: "jilianyun", kind: .password))
        XCTAssertFalse(store.contains(account: "jilianyun.password"))
        XCTAssertNotNil(SecretBook.save(store: store, client: "unknown", kind: .password, value: marker))
    }

    func testProviderScanIgnoresUnrelatedLinks() {
        let yaml = """
        proxy-providers:
          main:
            type: http
            url: "https://example.test/provider"
        rules:
          - DOMAIN,example.test,DIRECT
        """
        XCTAssertEqual(ProviderURLScan.subscriptionURLs(in: yaml), ["https://example.test/provider"])
        let edited = MihomoConfigEdit.replacingProviderURL(yaml: yaml, provider: "main", url: "https://example.test/next")
        XCTAssertTrue(edited?.contains("https://example.test/next") == true)
        XCTAssertFalse(edited?.contains("https://example.test/provider") == true)
    }

    func testProposalIsNotSavedUntilConfirmed() {
        let dir = makeTempDir()
        let config = dir.appendingPathComponent("config.yaml")
        let text = "proxy-providers:\n  main:\n    url: https://example.test/provider\n"
        try? text.write(to: config, atomically: true, encoding: .utf8)
        let home = dir.appendingPathComponent("home")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent(".config/mihomo"), withIntermediateDirectories: true)
        try? text.write(to: home.appendingPathComponent(".config/mihomo/config.yaml"), atomically: true, encoding: .utf8)
        let engine = Engine(scripts: FakeCtl(fields: [:]), prober: FakeProber(), paths: AppPaths(root: dir), secrets: MemorySecretStore())
        let proposals = engine.proposeMihomoSubscriptions(home: home.path)
        XCTAssertEqual(proposals.count, 1)
        XCTAssertFalse(proposals[0].mask.contains("provider"))
        XCTAssertFalse(engine.secretPresence().contains { $0.subscriptionSaved })
        XCTAssertNil(engine.confirmProposal(proposals[0].id))
        XCTAssertTrue(engine.secretPresence().contains { $0.client == "clash" && $0.subscriptionSaved })
    }

    func testRecoveryRefreshesOnceAndDoesNotLogSecret() {
        let dir = makeTempDir()
        let secrets = MemorySecretStore()
        let marker = "fixture-marker"
        _ = SecretBook.save(store: secrets, client: "clash", kind: .subscription, value: "https://example.test/\(marker)")
        let refresher = CountingRefresh()
        let sites = DownSites()
        let box = Box(Date(timeIntervalSince1970: 1_900_000_000))
        let engine = Engine(
            scripts: FakeCtl(fields: ["ACTIVE": "clash", "HEALTHY": "0"]),
            prober: FakeProber(),
            paths: AppPaths(root: dir),
            clock: { box.now },
            sites: sites,
            secrets: secrets,
            subscription: refresher
        )
        let (_, events) = engine.tick()
        XCTAssertEqual(refresher.calls, 1)
        XCTAssertTrue(events.contains { $0.body.contains("已更新 mihomo 订阅") })
        let blob = events.map(\.body).joined() + engine.logsText() + JSONCoders.stringify(engine.secretPresence())
        XCTAssertFalse(blob.contains(marker))
        box.now = box.now.addingTimeInterval(30)
        _ = engine.tick()
        XCTAssertEqual(refresher.calls, 1)
        box.now = box.now.addingTimeInterval(RecoveryPolicy.cooldown + 1)
        _ = engine.tick()
        XCTAssertEqual(refresher.calls, 2)
        XCTAssertFalse(RecoveryPolicy.shouldAttempt(allDown: true, localUp: false, authExpired: true, lastAttempt: nil, now: box.now))
    }
}

private final class CountingRefresh: SubscriptionApplying {
    private let counter = LockedCounter()
    var calls: Int { counter.value }
    func refreshClashProvider(port: Int, provider: String) -> String? {
        counter.increment()
        return nil
    }
    func backupAndWriteProviderURL(configPath: String, provider: String, url: String) -> String? {
        nil
    }
}

private final class DownSites: SiteChecking {
    func check(target: CheckTarget, proxyPort: Int?, proxyProtocol: ProxyProtocol?, timeout: TimeInterval) -> SiteSample {
        let status = target.group == .local ? 200 : 599
        return SiteSample(target: target, status: status, latencyMs: status == 200 ? 15 : nil, error: status == 200 ? nil : "不通")
    }
}
