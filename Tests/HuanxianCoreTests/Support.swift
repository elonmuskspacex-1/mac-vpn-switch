import Foundation
import XCTest
@testable import HuanxianCore

func makeTempDir() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("huanxian-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class FakeCtl: ScriptRunning {
    var fields: [String: String]
    var calls: [String] = []
    var switchCode: Int32 = 0
    var updateActiveOnSwitch = true
    var failPaths: Set<String> = []

    init(fields: [String: String]) {
        self.fields = fields
    }

    func run(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult {
        calls.append(args.joined(separator: " "))
        if failPaths.contains(scriptPath) {
            return CtlResult(code: 127, stdout: "", stderr: "脚本不存在：\(scriptPath)\n")
        }
        if args == ["detect"] {
            let text = fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "")\n" }.joined()
            return CtlResult(code: 0, stdout: text, stderr: "")
        }
        if args.first == "switch", args.count == 2 {
            if switchCode == 0 && updateActiveOnSwitch {
                fields["ACTIVE"] = args[1]
            }
            let stderr = switchCode == 0 ? "" : "fail \(args[1])\n"
            return CtlResult(code: switchCode, stdout: switchCode == 0 ? "switched \(args[1])\n" : "", stderr: stderr)
        }
        if args == ["activate"] {
            return CtlResult(code: switchCode, stdout: switchCode == 0 ? "activated\n" : "", stderr: switchCode == 0 ? "" : "activate failed\n")
        }
        return CtlResult(code: 2, stdout: "", stderr: "bad\n")
    }

    func switchCalls() -> [String] {
        calls.filter { $0.hasPrefix("switch ") }
    }
}

final class FakeProber: LatencyProbing {
    var samples: [String: ProbeSample] = [:]
    var ports: [Int] = []
    private let lock = NSLock()

    func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample {
        lock.lock()
        ports.append(port)
        let sample = samples[client] ?? ProbeSample(
            client: client,
            reachable: false,
            latencyMs: nil,
            error: "missing",
            at: Date()
        )
        lock.unlock()
        return sample
    }
}

final class FakeTransport: InsightTransport {
    var calls: [(URL, Data, String)] = []
    var result: Result<Data, InsightError> = .failure(.disabled)

    func post(url: URL, body: Data, apiKey: String) -> Result<Data, InsightError> {
        calls.append((url, body, apiKey))
        return result
    }
}

func makeEngine(
    fields: [String: String] = ["ACTIVE": "clash", "HEALTHY": "1", "PROXY": "http://127.0.0.1:7890"],
    now: Date = Date(timeIntervalSince1970: 1_700_000_000),
    clock: Date? = nil
) -> (Engine, FakeCtl, FakeProber, URL, Box) {
    let dir = makeTempDir()
    ClientCatalog.save(scriptPreset(path: "/tmp/test-ctl.sh"), to: AppPaths(root: dir).clients)
    let ctl = FakeCtl(fields: fields)
    let prober = FakeProber()
    let box = Box(now)
    let engine = Engine(
        scripts: ctl,
        prober: prober,
        paths: AppPaths(root: dir),
        clock: { box.now },
        env: [:],
        transport: FakeTransport()
    )
    if let clock { box.now = clock }
    return (engine, ctl, prober, dir, box)
}

final class Box {
    var now: Date
    init(_ now: Date) { self.now = now }
}

func scriptPreset(path: String) -> [ClientSpec] {
    [
        ClientSpec(id: "shadowrocket", label: "小火箭", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .vpnCtl, scriptPath: path),
        ClientSpec(id: "clash", label: "mihomo", proxyPort: 7890, proxyProtocol: .http, apiPort: 9090, enabled: true, order: 1, mode: .vpnCtl, scriptPath: path),
        ClientSpec(id: "jilianyun", label: "极连云", proxyPort: 7892, proxyProtocol: .http, apiPort: nil, enabled: true, order: 2, mode: .vpnCtl, scriptPath: path),
    ]
}

func sample(_ client: String, ms: Int?, reachable: Bool = true, at: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> ProbeSample {
    ProbeSample(client: client, reachable: reachable, latencyMs: ms, error: reachable ? nil : "down", at: at)
}
