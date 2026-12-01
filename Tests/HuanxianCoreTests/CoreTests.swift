import Foundation
import XCTest
@testable import HuanxianCore

final class ParseTests: XCTestCase {
    func testParseKVAndTitle() {
        let sample = """
        ACTIVE=shadowrocket
        PROXY=http://127.0.0.1:1082
        API=http://127.0.0.1:9090
        HEALTHY=1
        ALT_CLIENT=none
        ALT_PROXY=
        SYS_PROXY=http://127.0.0.1:1082
        CLASH_LISTEN=http://127.0.0.1:7890
        SR_LISTEN=http://127.0.0.1:1082
        JL_LISTEN=
        DETAIL=system_proxy
        """
        let fields = DetectText.parseKV(sample)
        XCTAssertEqual(fields["ACTIVE"], "shadowrocket")
        XCTAssertEqual(fields["ALT_PROXY"], "")
        XCTAssertEqual(DetectText.title(for: fields), "换线·通")
        var down = fields
        down["HEALTHY"] = "0"
        XCTAssertEqual(DetectText.title(for: down), "换线·断")
        XCTAssertEqual(DetectText.title(for: [:]), "换线·断")
        let noisy = "[2026-11-19 02:15:40] detect ACTIVE=clash\nACTIVE=jilianyun\nHEALTHY=1\n"
        XCTAssertEqual(DetectText.parseKV(noisy)["ACTIVE"], "jilianyun")
        XCTAssertNil(DetectText.parseKV("# ACTIVE=clash\n")["ACTIVE"])
    }

    func testSwitchWhitelistAndPorts() {
        let defaults = ClientCatalog.defaults(vpnCtlPath: "/tmp/vpn_ctl.sh")
        XCTAssertEqual(defaults.map(\.id), ["shadowrocket", "clash", "jilianyun", "swiftgate"])
        XCTAssertEqual(defaults.map(\.proxyPort), [1082, 7890, 7892, 0])
        XCTAssertEqual(defaults.first { $0.id == "clash" }?.apiPort, 9090)
        XCTAssertEqual(defaults.map(\.mode), [.native, .native, .native, .native])
        XCTAssertEqual(defaults.map(\.scriptPath), ["", "", "", ""])
        XCTAssertNil(AdapterPlan.arguments(for: .activate, client: defaults[1]))
        XCTAssertNil(AdapterPlan.arguments(for: .detect, client: defaults[0]))
        let legacy = ClientSpec(
            id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090,
            enabled: true, order: 1, mode: .vpnCtl, scriptPath: "/tmp/test-ctl.sh"
        )
        XCTAssertEqual(AdapterPlan.arguments(for: .activate, client: legacy), ["switch", "clash"])
        XCTAssertEqual(AdapterPlan.arguments(for: .detect, client: legacy), ["detect"])
        XCTAssertNil(AdapterPlan.arguments(for: .activate, client: ClientSpec(
            id: "clash; rm", label: "坏", proxyPort: 1, proxyProtocol: .http, apiPort: nil,
            enabled: true, order: 0, mode: .vpnCtl, scriptPath: "/tmp/vpn_ctl.sh"
        )))
        XCTAssertFalse(ClientID.isSafe("clash; rm"))
        XCTAssertTrue(ClientID.isSafe("Clash"))
        XCTAssertFalse(defaults.contains { $0.id == "Clash" })
        XCTAssertEqual(ClientCatalog.nextEnabled(after: "shadowrocket", in: defaults)?.id, "clash")
        XCTAssertEqual(ClientCatalog.nextEnabled(after: "jilianyun", in: defaults)?.id, "swiftgate")
        XCTAssertEqual(LineEditor.mode(stored: "native"), .native)
        XCTAssertEqual(AdapterMode.fromEditorIndex(AdapterMode.native.editorIndex), .native)
        XCTAssertEqual(AdapterMode.fromEditorIndex(1), .vpnCtl)
        XCTAssertEqual(LineEditor.portCaption(port: 7890, apiPort: 9090, mode: "native"), "127.0.0.1:7890（API 9090）")
        XCTAssertTrue(LineEditor.portCaption(port: 7890, apiPort: 9090, mode: "vpn_ctl").contains("不调用"))
        XCTAssertTrue(AutoRule.summary.contains("原生模式"))
        XCTAssertFalse(AutoRule.summary.contains("切换仍只调用该线路的脚本"))
        XCTAssertTrue(CtlPath.resolve(env: [:], home: "/Users/apple").hasSuffix("vpn_ctl.sh"))
        XCTAssertEqual(CtlPath.resolve(env: ["VPN_CTL": "/tmp/fake.sh"], home: "/Users/apple"), "/tmp/fake.sh")
    }

    func testDefaultsAreOff() {
        XCTAssertTrue(AppConfig.default.autoSwitchEnabled)
        XCTAssertFalse(AppConfig.default.apiEnabled)
        XCTAssertFalse(AppConfig.default.autoTunEnabled)
        XCTAssertFalse(AppConfig.default.autoManageClients)
        XCTAssertFalse(AppConfig.default.externalAIEnabled)
        XCTAssertFalse(AppConfig.default.launchAtLogin)
        XCTAssertEqual(AppConfig.default.apiPort, 12721)
        XCTAssertEqual(AppConfig.default.debounceFailures, 2)
        XCTAssertEqual(AppConfig.default.cooldownSeconds, 90)
        XCTAssertTrue(AutoRule.summary.contains("30"))
        XCTAssertTrue(AutoRule.summary.contains("默认开启"))
        XCTAssertTrue(AutoRule.summary.contains("本机代理"))
        XCTAssertTrue(AutoRule.summary.contains("脚本"))
    }
}

final class PolicyTests: XCTestCase {
    private func input(
        enabled: Bool = true,
        active: String = "clash",
        healthy: Bool = false,
        down: Int = 2,
        cooldown: Int = 0,
        probes: [ProbeSample] = [],
        fresh: Bool = true,
        recommended: String? = nil,
        pending: Bool = false
    ) -> PolicyInput {
        PolicyInput(
            autoEnabled: enabled,
            active: active,
            healthy: healthy,
            consecutiveDown: down,
            debounceFailures: 2,
            cooldownRemaining: cooldown,
            probes: probes,
            probesAreFresh: fresh,
            recommended: recommended,
            preferSlackMs: 80,
            manualPending: pending
        )
    }

    func testGates() {
        XCTAssertEqual(AutoPolicy.decide(input(enabled: false)), .hold("自动换线已关闭"))
        XCTAssertEqual(AutoPolicy.decide(input(healthy: true)), .hold("当前线路正常"))
        XCTAssertEqual(AutoPolicy.decide(input(down: 1)), .waitDebounce(have: 1, need: 2))
        XCTAssertEqual(AutoPolicy.decide(input(cooldown: 40)), .cooldown(remaining: 40))
        XCTAssertEqual(AutoPolicy.decide(input(pending: true)), .hold("手动切换优先"))
        XCTAssertEqual(AutoPolicy.decide(input(fresh: false)), .needProbes)
        if case .noCandidate = AutoPolicy.decide(input()) {} else { XCTFail("expected no candidate") }
    }

    func testPicksLowestThenRecommendationWithinSlack() {
        let probes = [
            sample("clash", ms: 100),
            sample("shadowrocket", ms: 170),
            sample("jilianyun", ms: nil, reachable: false),
        ]
        let fastest = AutoPolicy.decide(input(active: "jilianyun", probes: probes))
        guard case .switchTo(let client, _) = fastest else { return XCTFail("\(fastest)") }
        XCTAssertEqual(client, "clash")

        let preferred = AutoPolicy.decide(input(active: "jilianyun", probes: probes, recommended: "shadowrocket"))
        guard case .switchTo(let picked, let reason) = preferred else { return XCTFail("\(preferred)") }
        XCTAssertEqual(picked, "shadowrocket")
        XCTAssertTrue(reason.contains("分析首选"))

        let tooSlow = [
            sample("clash", ms: 100),
            sample("shadowrocket", ms: 190),
        ]
        let fallback = AutoPolicy.decide(input(active: "jilianyun", probes: tooSlow, recommended: "shadowrocket"))
        guard case .switchTo(let again, _) = fallback else { return XCTFail("\(fallback)") }
        XCTAssertEqual(again, "clash")

        let same = AutoPolicy.decide(input(active: "clash", probes: [sample("clash", ms: 80)]))
        if case .noCandidate = same {} else { XCTFail("\(same)") }
    }

    func testExternalGuard() {
        let down = sample("jilianyun", ms: nil, reachable: false)
        let blocked = ExternalGuard.rejection(
            source: .cli,
            client: "jilianyun",
            active: "clash",
            cooldownRemaining: 12,
            freshProbe: down
        )
        XCTAssertEqual(blocked?.error, "cooldown")
        let dead = ExternalGuard.rejection(
            source: .api,
            client: "jilianyun",
            active: "clash",
            cooldownRemaining: 0,
            freshProbe: down
        )
        XCTAssertEqual(dead?.error, "target_down")
        XCTAssertNil(ExternalGuard.rejection(
            source: .window,
            client: "jilianyun",
            active: "clash",
            cooldownRemaining: 30,
            freshProbe: down
        ))
        XCTAssertEqual(
            ExternalGuard.rejection(source: .menu, client: "clash; rm", active: "clash", cooldownRemaining: 0, freshProbe: nil)?.error,
            "unknown_client"
        )
    }
}

final class AnalyzerTests: XCTestCase {
    func testPercentileMedianAndP95() {
        XCTAssertEqual(Analyzer.percentile([10, 20, 30, 40], 0.5), 25)
        XCTAssertEqual(Analyzer.percentile([10], 0.95), 10)
    }

    func testRecommendationJitterHourAndDisconnects() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func at(hour: Int, minute: Int) -> Date {
            var parts = DateComponents()
            parts.calendar = calendar
            parts.timeZone = TimeZone(secondsFromGMT: 0)
            parts.year = 2026
            parts.month = 1
            parts.day = 5
            parts.hour = hour
            parts.minute = minute
            return calendar.date(from: parts)!
        }
        var probes: [ProbeSample] = []
        for minute in 0..<6 {
            probes.append(sample("shadowrocket", ms: 40, at: at(hour: 9, minute: minute)))
            probes.append(sample("clash", ms: 300, at: at(hour: 9, minute: minute)))
        }
        for minute in 0..<2 {
            probes.append(sample("clash", ms: 35, at: at(hour: 21, minute: minute)))
            probes.append(sample("shadowrocket", ms: 200, at: at(hour: 21, minute: minute)))
        }
        for offset in 0..<16 {
            probes.append(sample("jilianyun", ms: offset < 8 ? 10 : 400, at: at(hour: 12, minute: offset)))
        }
        for _ in 0..<4 {
            probes.append(sample("jilianyun", ms: nil, reachable: false, at: at(hour: 12, minute: 30)))
        }
        let detects = [
            DetectRecord(at: at(hour: 9, minute: 0), active: "clash", healthy: true),
            DetectRecord(at: at(hour: 9, minute: 1), active: "clash", healthy: false),
            DetectRecord(at: at(hour: 9, minute: 2), active: "clash", healthy: false),
            DetectRecord(at: at(hour: 10, minute: 0), active: "clash", healthy: true),
            DetectRecord(at: at(hour: 10, minute: 1), active: "clash", healthy: false),
        ]
        let now = at(hour: 22, minute: 0)
        let report = Analyzer.report(probes: probes, detects: detects, switches: [], now: now, calendar: calendar)
        XCTAssertEqual(report.recommended, "shadowrocket")
        XCTAssertTrue(report.jittery.contains("shadowrocket"))
        XCTAssertEqual(report.lines.first { $0.client == "clash" }?.disconnects, 2)
        XCTAssertEqual(report.bestByHour.first { $0.hour == 9 }?.client, "shadowrocket")
        XCTAssertEqual(report.bestByHour.first { $0.hour == 21 }?.client, "clash")
        XCTAssertTrue(report.anomalies.contains { $0.kind == "jitter" })
        XCTAssertTrue(report.anomalies.contains { $0.kind == "availability_drop" && $0.client == "jilianyun" })
        XCTAssertTrue(report.anomalies.contains { $0.kind == "disconnect" })
        let text = AnalysisText.render(report)
        XCTAssertTrue(text.contains("首选：小火箭"))
        XCTAssertTrue(text.contains("断线"))
    }

    func testEmptyReport() {
        let report = Analyzer.report(probes: [], detects: [], switches: [], now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNil(report.recommended)
        XCTAssertTrue(report.reasons.joined().contains("还没有足够的测速记录"))
    }
}

final class ClientCatalogTests: XCTestCase {
    func testDefaultFileRoundTripAndValidation() throws {
        let dir = makeTempDir()
        let url = dir.appendingPathComponent("clients.json")
        let first = ClientCatalog.loadOrCreate(at: url, vpnCtlPath: "/tmp/vpn_ctl.sh")
        XCTAssertEqual(first.map(\.id), ["shadowrocket", "clash", "jilianyun", "swiftgate"])
        XCTAssertEqual(first.map(\.mode), [.native, .native, .native, .native])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("adapters").path))
        var edited = first
        edited[1].label = "自家 mihomo"
        ClientCatalog.save(edited, to: url)
        let again = ClientCatalog.load(from: url)
        XCTAssertTrue(again.exists)
        XCTAssertEqual(again.clients[1].label, "自家 mihomo")
        XCTAssertEqual(again.clients[1].scriptPath, "")
        XCTAssertEqual(again.clients[1].apiPort, 9090)
        let duplicated = edited + [ClientSpec(
            id: "clash", label: "重复", proxyPort: 1, proxyProtocol: .http, apiPort: nil,
            enabled: true, order: 9, mode: .adapter, scriptPath: "/tmp/a.sh"
        )]
        XCTAssertNotNil(ClientCatalog.validationError(duplicated))
    }

    func testAdapterConventionAndVpnCtlMapping() {
        let adapter = ClientSpec(
            id: "wire", label: "线", proxyPort: 1080, proxyProtocol: .http, apiPort: nil,
            enabled: true, order: 0, mode: .adapter, scriptPath: "/tmp/wire.sh"
        )
        XCTAssertEqual(AdapterPlan.arguments(for: .detect, client: adapter), ["detect"])
        XCTAssertEqual(AdapterPlan.arguments(for: .activate, client: adapter), ["activate"])
        XCTAssertEqual(AdapterPlan.arguments(for: .deactivate, client: adapter), ["deactivate"])
        let seen = DetectMerge.adapter(
            CtlResult(code: 0, stdout: "RUNNING=1\nACTIVE=1\nHEALTHY=0\n", stderr: ""),
            client: adapter
        )
        XCTAssertEqual(seen.running, true)
        XCTAssertTrue(seen.isCurrent)
        XCTAssertEqual(seen.healthy, false)
        let broken = DetectMerge.adapter(CtlResult(code: 1, stdout: "", stderr: "boom\n"), client: adapter)
        XCTAssertFalse(broken.ok)
        XCTAssertTrue(broken.error?.contains("boom") == true)
        let defaults = ClientCatalog.defaults(vpnCtlPath: "/tmp/vpn_ctl.sh")
        let mapped = DetectMerge.vpnCtl(
            CtlResult(code: 0, stdout: "ACTIVE=clash\nHEALTHY=1\nPROXY=http://127.0.0.1:7890\n", stderr: ""),
            clients: defaults
        )
        XCTAssertEqual(mapped.first { $0.id == "clash" }?.isCurrent, true)
        XCTAssertEqual(mapped.first { $0.id == "shadowrocket" }?.isCurrent, false)
        XCTAssertEqual(mapped.first { $0.id == "clash" }?.proxy, "http://127.0.0.1:7890")
    }

    func testOneBadScriptDoesNotBlankTheOther() {
        let scripts = PathScripts()
        let good = ClientSpec(
            id: "good", label: "好", proxyPort: 1, proxyProtocol: .http, apiPort: nil,
            enabled: true, order: 0, mode: .adapter, scriptPath: "/tmp/good.sh"
        )
        let bad = ClientSpec(
            id: "bad", label: "坏", proxyPort: 2, proxyProtocol: .socks, apiPort: nil,
            enabled: true, order: 1, mode: .adapter, scriptPath: "/tmp/bad.sh"
        )
        let found = CatalogDetector.detect(clients: [good, bad], scripts: scripts, timeout: 1)
        XCTAssertEqual(found.first { $0.id == "good" }?.ok, true)
        XCTAssertEqual(found.first { $0.id == "bad" }?.ok, false)
        XCTAssertTrue(found.first { $0.id == "bad" }?.error?.contains("不存在") == true)
        XCTAssertEqual(scripts.calls.map(\.1), [["detect"], ["detect"]])
    }
}

private final class PathScripts: ScriptRunning {
    private let store = LockedStore<(String, [String])>()
    var calls: [(String, [String])] { store.values }
    func run(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult {
        store.append((scriptPath, args))
        if scriptPath.hasSuffix("bad.sh") {
            return CtlResult(code: 127, stdout: "", stderr: "脚本不存在：\(scriptPath)\n")
        }
        return CtlResult(code: 0, stdout: "RUNNING=1\nACTIVE=1\nHEALTHY=1\n", stderr: "")
    }
}

final class ChildProcessTests: XCTestCase {
    func testLargeOutputDoesNotDeadlock() throws {
        let dir = makeTempDir()
        let script = dir.appendingPathComponent("big.sh")
        let body = """
        #!/bin/sh
        dd if=/dev/zero bs=1024 count=80 2>/dev/null | tr '\\0' 'x'
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let started = Date()
        let output = ChildProcess.run(executable: script.path, arguments: [], timeout: 5)
        XCTAssertFalse(output.timedOut)
        XCTAssertEqual(output.code, 0)
        XCTAssertGreaterThan(output.stdout.count, 64 * 1024)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        let hung = ChildProcess.run(executable: "/bin/sleep", arguments: ["30"], timeout: 0.4)
        XCTAssertTrue(hung.timedOut)
        XCTAssertEqual(hung.code, 124)
    }
}

final class RunnerTests: XCTestCase {
    func testForbidSwitchDoesNotExecuteScript() throws {
        let dir = makeTempDir()
        let marker = dir.appendingPathComponent("called").path
        let script = dir.appendingPathComponent("vpn_ctl.sh")
        try "#!/bin/sh\necho called > \(marker)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let runner = ProcessCtlRunner(scriptPath: script.path, forbidSwitch: true)
        let result = runner.run(["switch", "clash"])
        XCTAssertEqual(result.code, 126)
        XCTAssertTrue(result.stderr.contains("forbidden"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
        XCTAssertEqual(runner.run(["switch", "clash; rm"]).code, 126)
        XCTAssertEqual(runner.run(["activate"]).code, 126)
        XCTAssertEqual(runner.run(["rm", "-rf"]).code, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testDetectDoesNotPassSwitch() throws {
        let dir = makeTempDir()
        let log = dir.appendingPathComponent("calls")
        let script = dir.appendingPathComponent("ctl.sh")
        let body = """
        #!/bin/sh
        echo "$@" >> \(log.path)
        if [ "$1" = "switch" ]; then
          exit 9
        fi
        echo ACTIVE=shadowrocket
        echo HEALTHY=1
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        ClientCatalog.save([
            ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .vpnCtl, scriptPath: script.path),
        ], to: AppPaths(root: dir).clients)
        let result = CLIMain.run(["detect"], paths: AppPaths(root: dir), env: ["VPN_CTL": script.path], system: SystemView())
        XCTAssertEqual(result.code, 0, result.body)
        XCTAssertTrue(result.body.contains("当前客户端=shadowrocket"))
        XCTAssertTrue(result.body.contains("状态=通"))
        let calls = try String(contentsOf: log, encoding: .utf8)
        XCTAssertEqual(calls.trimmingCharacters(in: .whitespacesAndNewlines), "detect")
        XCTAssertFalse(calls.contains("switch"))
        XCTAssertFalse(calls.contains("activate"))
    }

    func testDefaultInitHonorsForbidEnvironment() {
        let previousForbid = getenv("HUANXIAN_FORBID_SWITCH").map { String(cString: $0) }
        let previousHarness = getenv("HUANXIAN_TEST_HARNESS").map { String(cString: $0) }
        setenv("HUANXIAN_FORBID_SWITCH", "1", 1)
        unsetenv("HUANXIAN_TEST_HARNESS")
        defer {
            if let previousForbid { setenv("HUANXIAN_FORBID_SWITCH", previousForbid, 1) } else { unsetenv("HUANXIAN_FORBID_SWITCH") }
            if let previousHarness { setenv("HUANXIAN_TEST_HARNESS", previousHarness, 1) } else { unsetenv("HUANXIAN_TEST_HARNESS") }
        }
        let leaked = ProcessCtlRunner()
        XCTAssertFalse(leaked.forbidSwitch)
        setenv("HUANXIAN_TEST_HARNESS", "1", 1)
        let runner = ProcessCtlRunner()
        let result = runner.run(["switch", "shadowrocket"])
        XCTAssertEqual(result.code, 126)
        XCTAssertFalse(result.stdout.contains("switch"))
        let explicit = ProcessCtlRunner(env: ["HUANXIAN_FORBID_SWITCH": "1"])
        XCTAssertEqual(explicit.run(["activate"]).code, 126)
        let installed = AppEnvironment.runtime(["HUANXIAN_FORBID_SWITCH": "1"])
        XCTAssertNil(installed["HUANXIAN_FORBID_SWITCH"])
        let harness = AppEnvironment.runtime(["HUANXIAN_FORBID_SWITCH": "1", "HUANXIAN_TEST_HARNESS": "1"])
        XCTAssertEqual(harness["HUANXIAN_FORBID_SWITCH"], "1")
    }

    func testMakeTestKeepsHarnessOffTheInstallRecipe() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
        for name in ["test", "detect"] {
            let body = makefileRecipe(name, text)
            XCTAssertTrue(body.contains("HUANXIAN_FORBID_SWITCH=1"), name)
            XCTAssertTrue(body.contains("HUANXIAN_TEST_HARNESS=1"), name)
        }
        for name in ["build", "app", "install", "open"] {
            XCTAssertFalse(makefileRecipe(name, text).contains("HUANXIAN_"), name)
        }
    }

    private func makefileRecipe(_ name: String, _ text: String) -> String {
        var collecting = false
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("\(name):") {
                collecting = true
                continue
            }
            if collecting {
                if !line.isEmpty && !line.hasPrefix("\t") && !line.hasPrefix(" ") { break }
                lines.append(String(line))
            }
        }
        return lines.joined(separator: "\n")
    }
}
