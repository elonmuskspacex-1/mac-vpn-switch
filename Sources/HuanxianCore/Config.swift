import Foundation

public struct AppPaths: Equatable {
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public var config: URL { root.appendingPathComponent("config.json") }
    public var clients: URL { root.appendingPathComponent("clients.json") }
    public var token: URL { root.appendingPathComponent("token") }
    public var logs: URL { root.appendingPathComponent("logs.jsonl") }
    public var probes: URL { root.appendingPathComponent("probes.jsonl") }
    public var detects: URL { root.appendingPathComponent("detects.jsonl") }
    public var state: URL { root.appendingPathComponent("state.json") }
    public var aiKey: URL { root.appendingPathComponent("ai.key") }

    public static func production(home: String = NSHomeDirectory()) -> AppPaths {
        AppPaths(
            root: URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("Library/Application Support/换线", isDirectory: true)
        )
    }

    public static func resolve(
        env: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> AppPaths {
        if let dir = env["HUANXIAN_SUPPORT_DIR"], !dir.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: dir, isDirectory: true))
        }
        return production(home: home)
    }
}

public struct AppConfig: Codable, Equatable {
    public var autoSwitchEnabled: Bool
    public var detectIntervalSeconds: Double
    public var cooldownSeconds: Double
    public var debounceFailures: Int
    public var probeTimeoutSeconds: Double
    public var probeStaleSeconds: Double
    public var preferSlackMs: Int
    public var apiEnabled: Bool
    public var apiPort: Int
    public var launchAtLogin: Bool
    public var hotkeyEnabled: Bool
    public var externalAIEnabled: Bool
    public var externalAIEndpoint: String
    public var externalAIModel: String
    public var probeTargetHost: String
    public var probeTargetPort: Int
    public var probePath: String
    public var scriptTimeoutSeconds: Double

    public static let `default` = AppConfig(
        autoSwitchEnabled: false,
        detectIntervalSeconds: 20,
        cooldownSeconds: 90,
        debounceFailures: 2,
        probeTimeoutSeconds: 3,
        probeStaleSeconds: 60,
        preferSlackMs: 80,
        apiEnabled: false,
        apiPort: 12721,
        launchAtLogin: false,
        hotkeyEnabled: true,
        externalAIEnabled: false,
        externalAIEndpoint: "",
        externalAIModel: "",
        probeTargetHost: "www.gstatic.com",
        probeTargetPort: 80,
        probePath: "/generate_204",
        scriptTimeoutSeconds: 12
    )

    public static func load(from url: URL) -> AppConfig {
        guard let data = try? Data(contentsOf: url) else { return .default }
        let decoder = JSONDecoder()
        guard let partial = try? decoder.decode(Partial.self, from: data) else { return .default }
        var config = AppConfig.default
        if let value = partial.autoSwitchEnabled { config.autoSwitchEnabled = value }
        if let value = partial.detectIntervalSeconds { config.detectIntervalSeconds = value }
        if let value = partial.cooldownSeconds { config.cooldownSeconds = value }
        if let value = partial.debounceFailures { config.debounceFailures = value }
        if let value = partial.probeTimeoutSeconds { config.probeTimeoutSeconds = value }
        if let value = partial.probeStaleSeconds { config.probeStaleSeconds = value }
        if let value = partial.preferSlackMs { config.preferSlackMs = value }
        if let value = partial.apiEnabled { config.apiEnabled = value }
        if let value = partial.apiPort { config.apiPort = value }
        if let value = partial.launchAtLogin { config.launchAtLogin = value }
        if let value = partial.hotkeyEnabled { config.hotkeyEnabled = value }
        if let value = partial.externalAIEnabled { config.externalAIEnabled = value }
        if let value = partial.externalAIEndpoint { config.externalAIEndpoint = value }
        if let value = partial.externalAIModel { config.externalAIModel = value }
        if let value = partial.probeTargetHost { config.probeTargetHost = value }
        if let value = partial.probeTargetPort { config.probeTargetPort = value }
        if let value = partial.probePath { config.probePath = value }
        if let value = partial.scriptTimeoutSeconds { config.scriptTimeoutSeconds = value }
        config.clamp()
        return config
    }

    public func save(to url: URL) {
        let encoder = JSONCoders.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        FileStore.write(data, to: url, mode: 0o600)
    }

    mutating func clamp() {
        if detectIntervalSeconds < 5 { detectIntervalSeconds = 5 }
        if cooldownSeconds < 0 { cooldownSeconds = 0 }
        if debounceFailures < 1 { debounceFailures = 1 }
        if probeTimeoutSeconds < 0.2 { probeTimeoutSeconds = 0.2 }
        if probeStaleSeconds < 1 { probeStaleSeconds = 1 }
        if preferSlackMs < 0 { preferSlackMs = 0 }
        if !(1024...65535).contains(apiPort) { apiPort = AppConfig.default.apiPort }
        if probeTargetPort < 1 || probeTargetPort > 65535 { probeTargetPort = 80 }
        if probePath.isEmpty { probePath = "/generate_204" }
        if !probePath.hasPrefix("/") { probePath = "/" + probePath }
        if scriptTimeoutSeconds < 1 { scriptTimeoutSeconds = 1 }
    }
}

private struct Partial: Codable {
    var autoSwitchEnabled: Bool?
    var detectIntervalSeconds: Double?
    var cooldownSeconds: Double?
    var debounceFailures: Int?
    var probeTimeoutSeconds: Double?
    var probeStaleSeconds: Double?
    var preferSlackMs: Int?
    var apiEnabled: Bool?
    var apiPort: Int?
    var launchAtLogin: Bool?
    var hotkeyEnabled: Bool?
    var externalAIEnabled: Bool?
    var externalAIEndpoint: String?
    var externalAIModel: String?
    var probeTargetHost: String?
    var probeTargetPort: Int?
    var probePath: String?
    var scriptTimeoutSeconds: Double?
}

struct RuntimeState: Codable, Equatable {
    var lastSwitchAt: Date?
    var notified: [String: Date]

    static let empty = RuntimeState(lastSwitchAt: nil, notified: [:])

    static func load(from url: URL) -> RuntimeState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONCoders.decoder().decode(RuntimeState.self, from: data) else {
            return .empty
        }
        return state
    }

    func save(to url: URL) {
        guard let data = try? JSONCoders.encoder().encode(self) else { return }
        FileStore.write(data, to: url, mode: 0o600)
    }
}

public enum AutoRule {
    public static let summary = """
自动换线默认关闭。打开后大约每 \(Int(AppConfig.default.detectIntervalSeconds)) 秒做一次只读检测。当前线路连续 \(AppConfig.default.debounceFailures) 次为断，并且距离上一次真正执行的切换已超过 \(Int(AppConfig.default.cooldownSeconds)) 秒，才会换线。候选必须是测速通过的线路，优先选延迟最低的；如果分析首选的延迟不超过最快线路 \(AppConfig.default.preferSlackMs) 毫秒，就改选首选。测速只连接 127.0.0.1 上的本机代理端口，不会调用 switch，也不会修改系统代理。菜单、主窗口和全局快捷键的手动切换随时可用，不受冷却限制，并会重新计算冷却。命令行和本地接口的切换记为外部来源，与自动换线共用冷却；目标若刚刚测速失败，则拒绝切换。
"""
}

public enum JSONCoders {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func stringify<T: Encodable>(_ value: T) -> String {
        guard let data = try? encoder().encode(value) else { return "{\"ok\":false}" }
        return String(data: data, encoding: .utf8) ?? "{\"ok\":false}"
    }
}

enum FileStore {
    static func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    static func write(_ data: Data, to url: URL, mode: Int) {
        ensureDirectory(url.deletingLastPathComponent())
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
}

enum JSONLFile {
    static let maxCount = 2000

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> [T] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONCoders.decoder()
        var items: [T] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = String(line)
            guard let data = raw.data(using: .utf8),
                  let item = try? decoder.decode(T.self, from: data) else { continue }
            items.append(item)
        }
        if items.count > maxCount {
            return Array(items.suffix(maxCount))
        }
        return items
    }

    static func save<T: Encodable>(_ items: [T], to url: URL) {
        let kept = Array(items.suffix(maxCount))
        let encoder = JSONCoders.encoder()
        var text = ""
        for item in kept {
            guard let data = try? encoder.encode(item),
                  let line = String(data: data, encoding: .utf8) else { continue }
            text += line
            text += "\n"
        }
        FileStore.write(Data(text.utf8), to: url, mode: 0o600)
    }
}

public enum TokenStore {
    public static func loadOrCreate(at url: URL) -> String {
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            let token = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.count >= 32 {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                return token
            }
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255)
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        FileStore.write(Data(token.utf8), to: url, mode: 0o600)
        return token
    }

    public static func equals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        if left.count != right.count { return false }
        var diff: UInt8 = 0
        for index in left.indices {
            diff |= left[index] ^ right[index]
        }
        return diff == 0
    }
}

public enum SecretStore {
    /// Key comes from the environment or `ai.key` in the support directory. Never from the repo.
    public static func aiKey(env: [String: String], directory: URL) -> String? {
        if let value = env["HUANXIAN_AI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
        let url = directory.appendingPathComponent("ai.key")
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }
}
