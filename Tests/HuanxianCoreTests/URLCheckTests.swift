import XCTest
@testable import HuanxianCore

final class URLCheckTests: XCTestCase {
    func testPresetsAndCustomAddressesStayOutOfAutomaticScores() {
        XCTAssertEqual(URLCheckCatalog.presets.map(\.title), ["Google", "YouTube", "GitHub", "Telegram 官网", "Telegram 网页版"])
        XCTAssertTrue(CheckCatalog.throughProxy.contains { $0.url == "https://api.telegram.org" })
        XCTAssertFalse(CheckCatalog.throughProxy.contains { $0.url.contains("example.com") })
        XCTAssertTrue(URLCheckCatalog.notice.contains("不计入自动换线"))
        XCTAssertTrue(URLCheckCatalog.notice.contains("MTProto"))
        let board = URLCheckBoard.standard
        XCTAssertEqual(board.presetOn["telegram-web"], true)
        XCTAssertEqual(board.presetOn["telegram-site"], false)
        let secret = URLCheckAddress.add("https://user:secret@example.com/a", to: board)
        XCTAssertNil(secret.board)
        XCTAssertTrue(secret.message.contains("账号"))
        let token = URLCheckAddress.add("https://example.com/path?token=abc&x=1", to: board)
        XCTAssertNil(token.board)
        XCTAssertTrue(token.message.contains("敏感"))
        let saved = URLCheckAddress.add("https://example.com/docs?hl=zh#part", to: board)
        guard let savedBoard = saved.board else { return XCTFail(saved.message) }
        XCTAssertEqual(savedBoard.custom.first?.url, "https://example.com/docs?hl=zh")
        XCTAssertFalse(CheckCatalog.throughProxy.contains { $0.url.contains("example.com") })
    }

    func testStatusWordsDoNotTreatRedirectsOrSiteErrorsAsADeadLine() {
        let redirect = URLCheckText.explain(status: 302, failure: nil)
        XCTAssertEqual(redirect.tone, .redirect)
        XCTAssertTrue(redirect.detail.contains("重定向"))
        let denied = URLCheckText.explain(status: 404, failure: nil)
        XCTAssertEqual(denied.tone, .responded)
        XCTAssertTrue(denied.detail.contains("不能据此说线路不通"))
        let broken = URLCheckText.explain(status: 503, failure: nil)
        XCTAssertEqual(broken.tone, .responded)
        XCTAssertTrue(broken.detail.contains("站点自己报错"))
        let timed = URLCheckText.explain(status: nil, failure: .timeout)
        XCTAssertEqual(timed.tone, .timeout)
        let tls = URLCheckText.explain(status: nil, failure: .tls("证书无效"))
        XCTAssertEqual(tls.tone, .tls)
        XCTAssertFalse(URLCheckText.redact("https://user:pw@example.com/a?token=1 failed").contains("token"))
        XCTAssertFalse(URLCheckText.redact("https://user:pw@example.com/a?token=1 failed").contains("pw"))
    }

    func testProxyRouteRefusesADirectFallback() {
        let http = ProxyRoute.make(port: 7898, kind: .http)
        XCTAssertEqual(http?.allowsDirect, false)
        XCTAssertEqual(http?.dictionary["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(http?.dictionary["HTTPSPort"] as? Int, 7898)
        let socks = ProxyRoute.make(port: 1082, kind: .socks)
        XCTAssertEqual(socks?.allowsDirect, false)
        XCTAssertEqual(socks?.dictionary["SOCKSProxy"] as? String, "127.0.0.1")
        XCTAssertNil(socks?.dictionary["HTTPEnable"])
        XCTAssertNil(ProxyRoute.make(port: 0, kind: .http))
        XCTAssertTrue(ProxyRoute(kind: .http, host: "8.8.8.8", port: 80, httpOn: true, httpsOn: true, socksOn: false).allowsDirect)
    }

    func testFreshCorePortIsUsedWithoutWritingClientsOrChangingSwitches() throws {
        let dir = makeTempDir()
        let paths = AppPaths(root: dir)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            ClientSpec(id: "swiftgate", label: "SwiftGate", proxyPort: 0, proxyProtocol: .http, apiPort: nil, enabled: true, order: 1, mode: .native, scriptPath: ""),
            ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 2, mode: .native, scriptPath: ""),
        ], to: paths.clients)
        let native = URLNative()
        native.view = SystemView(
            listeners: [PortListener(port: 7898, process: "core", pid: 29946), PortListener(port: 1082, process: "Shadowrocket", pid: 2)],
            records: [
                ProcessRecord(pid: 10, name: "SwiftGate", command: "/Applications/SwiftGate.app/Contents/MacOS/SwiftGate", ppid: 1),
                ProcessRecord(pid: 29946, name: "core", command: "/Applications/SwiftGate.app/Contents/Resources/binary/darwin/arm64/core -d /tmp/sg -f -", ppid: 10),
                ProcessRecord(pid: 2, name: "Shadowrocket", command: "/Applications/Shadowrocket.app/Contents/MacOS/Shadowrocket"),
                ProcessRecord(pid: 4, name: "极连云", command: "/Applications/极连云.app/Contents/MacOS/极连云", ppid: 1),
            ]
        )
        let engine = Engine(scripts: FakeCtl(fields: [:]), prober: FakeProber(), paths: paths, native: native, linger: { _ in })
        _ = engine.setAuto(false)
        _ = engine.setAutoManage(false)
        let clientsBefore = try String(contentsOf: paths.clients, encoding: .utf8)
        let configBefore = try String(contentsOf: paths.config, encoding: .utf8)
        let lines = engine.urlCheckLines()
        XCTAssertEqual(lines.first { $0.id == "swiftgate" }?.port, 7898)
        XCTAssertEqual(lines.first { $0.id == "swiftgate" }?.listening, true)
        XCTAssertEqual(lines.first { $0.id == "jilianyun" }?.listening, false)
        let fetch = RecordingFetch()
        fetch.result = URLFetchResult(status: 302, milliseconds: 80, failure: nil)
        var board = URLCheckBoard.standard
        board.presetOn = ["telegram-web": true]
        let report = engine.runURLCheck(lineIDs: ["swiftgate", "jilianyun", "shadowrocket"], board: board, fetch: fetch)
        XCTAssertTrue(report.text.contains("可达（重定向）"))
        XCTAssertTrue(report.text.contains("HTTP 302"))
        XCTAssertTrue(report.text.contains("没有发起连接"))
        XCTAssertEqual(fetch.calls.map(\.1).sorted(), [1082, 7898])
        XCTAssertTrue(fetch.calls.contains { $0.1 == 7898 && $0.2 == .http })
        XCTAssertTrue(fetch.calls.contains { $0.1 == 1082 && $0.2 == .socks })
        XCTAssertFalse(try String(contentsOf: paths.clients, encoding: .utf8).contains("7898"))
        XCTAssertEqual(try String(contentsOf: paths.clients, encoding: .utf8), clientsBefore)
        XCTAssertEqual(try String(contentsOf: paths.config, encoding: .utf8), configBefore)
        XCTAssertFalse(engine.snapshot().autoSwitch)
        XCTAssertFalse(engine.snapshot().autoManage)
        XCTAssertFalse(engine.snapshot().autoTun)
        XCTAssertTrue(native.applied.isEmpty)
        XCTAssertFalse(report.text.contains("token"))
        let stored = try String(contentsOf: paths.urlCheckLast, encoding: .utf8)
        XCTAssertTrue(stored.contains("web.telegram.org"))
        XCTAssertFalse(stored.contains("secret"))
    }

    func testMissingPortAndTooManyTargetsDoNotOpenAConnection() {
        let down = URLCheckLine(id: "jilianyun", label: "极连云", port: 7892, kind: .http, listening: false)
        let fetch = RecordingFetch()
        let report = URLCheckRunner.run(
            lines: [down],
            items: [URLCheckItem(title: "Google", url: "https://www.google.com/generate_204")],
            fetch: fetch,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertTrue(fetch.calls.isEmpty)
        XCTAssertEqual(report.hits.first?.tone, .noProxy)
        XCTAssertTrue(report.hits.first?.detail.contains("7892") == true)
        let tooMany = URLCheckRunner.run(
            lines: [URLCheckLine(id: "a", label: "甲", port: 1, kind: .http, listening: true)],
            items: (0..<13).map { URLCheckItem(title: "\($0)", url: "https://example.com/\($0)") },
            fetch: fetch
        )
        XCTAssertTrue(fetch.calls.isEmpty)
        XCTAssertTrue(tooMany.note.contains("12"))
    }
}

private final class RecordingFetch: URLFetching {
    private let lock = NSLock()
    private var storage: [(String, Int, ProxyProtocol)] = []
    private var storedResult = URLFetchResult(status: 204, milliseconds: 10, failure: nil)
    var result: URLFetchResult {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedResult
        }
        set {
            lock.lock()
            storedResult = newValue
            lock.unlock()
        }
    }
    var calls: [(String, Int, ProxyProtocol)] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func fetch(url: String, port: Int, kind: ProxyProtocol, timeout: TimeInterval, cancel: URLCheckCancel) -> URLFetchResult {
        lock.lock()
        storage.append((url, port, kind))
        let answer = storedResult
        lock.unlock()
        return answer
    }
}

private final class URLNative: NativeControlling {
    var view = SystemView()
    var applied: [(Int, ProxyProtocol)] = []
    func readSystem() -> SystemView { view }
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        applied.append((port, kind))
        return CtlResult(code: 0, stdout: "proxy\n", stderr: "")
    }
    func openApplication(_ name: String) -> CtlResult { CtlResult(code: 0, stdout: name, stderr: "") }
    func openBundle(_ bundleID: String) -> CtlResult { CtlResult(code: 0, stdout: bundleID, stderr: "") }
}
