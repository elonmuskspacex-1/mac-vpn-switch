import Foundation
import XCTest
@testable import HuanxianCore

final class LockedStore<Element> {
    private let lock = NSLock()
    private var storage: [Element] = []

    func append(_ element: Element) {
        lock.lock()
        storage.append(element)
        lock.unlock()
    }

    var values: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

final class LockedMap<Key: Hashable, Value> {
    private let lock = NSLock()
    private var storage: [Key: Value]

    init(_ storage: [Key: Value] = [:]) {
        self.storage = storage
    }

    subscript(key: Key) -> Value? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage[key]
        }
        set {
            lock.lock()
            storage[key] = newValue
            lock.unlock()
        }
    }

    var snapshot: [Key: Value] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func replaceAll(_ next: [Key: Value]) {
        lock.lock()
        storage = next
        lock.unlock()
    }
}

final class LockedCounter {
    private let lock = NSLock()
    private var storage = 0

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

func makeTempDir() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("huanxian-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class FakeCtl: ScriptRunning {
    let fields: LockedMap<String, String>
    private let callStore = LockedStore<String>()
    var calls: [String] { callStore.values }
    var switchCode: Int32 = 0
    var updateActiveOnSwitch = true
    var failPaths: Set<String> = []

    init(fields: [String: String]) {
        self.fields = LockedMap(fields)
    }

    func run(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult {
        callStore.append(args.joined(separator: " "))
        if failPaths.contains(scriptPath) {
            return CtlResult(code: 127, stdout: "", stderr: "脚本不存在：\(scriptPath)\n")
        }
        if args == ["detect"] {
            let copy = fields.snapshot
            let text = copy.keys.sorted().map { "\($0)=\(copy[$0] ?? "")\n" }.joined()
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
    private let sampleStore = LockedMap<String, ProbeSample>()
    private let portStore = LockedStore<Int>()
    var samples: [String: ProbeSample] {
        get { sampleStore.snapshot }
        set { sampleStore.replaceAll(newValue) }
    }
    var ports: [Int] { portStore.values }

    func measure(client: String, port: Int, proxyProtocol: ProxyProtocol, timeout: TimeInterval) -> ProbeSample {
        portStore.append(port)
        return sampleStore[client] ?? ProbeSample(
            client: client,
            reachable: false,
            latencyMs: nil,
            error: "missing",
            at: Date()
        )
    }
}

final class FakeTransport: InsightTransport {
    private let callStore = LockedStore<(URL, Data, String)>()
    var calls: [(URL, Data, String)] { callStore.values }
    var result: Result<Data, InsightError> = .failure(.disabled)

    func post(url: URL, body: Data, apiKey: String) -> Result<Data, InsightError> {
        callStore.append((url, body, apiKey))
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
