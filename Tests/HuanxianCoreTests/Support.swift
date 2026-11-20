import Foundation
import XCTest
@testable import HuanxianCore

func makeTempDir() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("huanxian-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class FakeCtl: CtlRunning {
    var fields: [String: String]
    var calls: [String] = []
    var switchCode: Int32 = 0
    var updateActiveOnSwitch = true

    init(fields: [String: String]) {
        self.fields = fields
    }

    func run(_ args: [String]) -> CtlResult {
        calls.append(args.joined(separator: " "))
        if args.first == "detect" {
            let text = fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "")\n" }.joined()
            return CtlResult(code: 0, stdout: text, stderr: "")
        }
        if args == ["switch", "clash"] || args == ["switch", "shadowrocket"] || args == ["switch", "jilianyun"] {
            if switchCode == 0 && updateActiveOnSwitch {
                fields["ACTIVE"] = args[1]
            }
            return CtlResult(code: switchCode, stdout: "switched \(args[1])\n", stderr: switchCode == 0 ? "" : "fail\n")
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

    func measure(client: String, port: Int, timeout: TimeInterval) -> ProbeSample {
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
    let ctl = FakeCtl(fields: fields)
    let prober = FakeProber()
    let box = Box(now)
    let engine = Engine(
        runner: ctl,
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

func sample(_ client: String, ms: Int?, reachable: Bool = true, at: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> ProbeSample {
    ProbeSample(client: client, reachable: reachable, latencyMs: ms, error: reachable ? nil : "down", at: at)
}
