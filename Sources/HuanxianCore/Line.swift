import Foundation

public enum ProxyProtocol: String, Codable, Equatable {
    case http
    case socks
}

public enum AdapterMode: Equatable {
    /// `<script> detect|activate|deactivate`
    case adapter
    /// Legacy `vpn_ctl.sh`. New installs migrate this to native.
    case vpnCtl
    /// App reads the system proxy and listening ports, and sets the proxy itself.
    case native
    /// Kept so a future mode string does not drop the whole client list.
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .adapter: return "adapter"
        case .vpnCtl: return "vpn_ctl"
        case .native: return "native"
        case .unknown(let value): return value
        }
    }

    public var editorIndex: Int {
        switch self {
        case .adapter: return 0
        case .vpnCtl: return 1
        case .native, .unknown: return 2
        }
    }

    public static func fromEditorIndex(_ index: Int) -> AdapterMode {
        switch index {
        case 0: return .adapter
        case 1: return .vpnCtl
        default: return .native
        }
    }

    public var usesScript: Bool {
        switch self {
        case .adapter, .vpnCtl: return true
        case .native, .unknown: return false
        }
    }

    public init(raw: String) {
        switch raw {
        case "adapter": self = .adapter
        case "vpn_ctl": self = .vpnCtl
        case "native": self = .native
        default: self = .unknown(raw)
        }
    }
}

extension AdapterMode: Codable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AdapterMode(raw: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct ClientSpec: Codable, Equatable {
    public var id: String
    public var label: String
    public var proxyPort: Int
    public var proxyProtocol: ProxyProtocol
    public var apiPort: Int?
    public var enabled: Bool
    public var order: Int
    public var mode: AdapterMode
    public var scriptPath: String

    public init(
        id: String,
        label: String,
        proxyPort: Int,
        proxyProtocol: ProxyProtocol,
        apiPort: Int?,
        enabled: Bool,
        order: Int,
        mode: AdapterMode,
        scriptPath: String
    ) {
        self.id = id
        self.label = label
        self.proxyPort = proxyPort
        self.proxyProtocol = proxyProtocol
        self.apiPort = apiPort
        self.enabled = enabled
        self.order = order
        self.mode = mode
        self.scriptPath = scriptPath
    }

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case proxyPort
        case proxyProtocol = "protocol"
        case apiPort
        case enabled
        case order
        case mode
        case scriptPath
    }
}

public enum LineEditor {
    public static let modeTitles = ["适配脚本", "vpn_ctl 兼容", "原生"]

    public static func mode(stored: String) -> AdapterMode {
        AdapterMode(raw: stored)
    }

    public static func portCaption(port: Int, apiPort: Int?, mode: String) -> String {
        if mode == "native", let apiPort {
            return "127.0.0.1:\(port)（API \(apiPort)）"
        }
        if let apiPort {
            return "127.0.0.1:\(port)（API \(apiPort) 不调用）"
        }
        return "127.0.0.1:\(port)"
    }
}

public enum ClientID {
    /// Ids are passed to scripts as a single argument. Keep them free of shell syntax.
    public static func isSafe(_ id: String) -> Bool {
        guard (1...32).contains(id.count) else { return false }
        guard let first = id.first, first.isLetter else { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }
}

public enum ClientCatalog {
    public static func defaults(vpnCtlPath: String) -> [ClientSpec] {
        [
            ClientSpec(
                id: "shadowrocket",
                label: "小火箭",
                proxyPort: 1082,
                proxyProtocol: .socks,
                apiPort: nil,
                enabled: true,
                order: 0,
                mode: .native,
                scriptPath: ""
            ),
            ClientSpec(
                id: "clash",
                label: "mihomo",
                proxyPort: 7890,
                proxyProtocol: .http,
                apiPort: 9090,
                enabled: true,
                order: 1,
                mode: .native,
                scriptPath: ""
            ),
            ClientSpec(
                id: "jilianyun",
                label: "极连云",
                proxyPort: 7892,
                proxyProtocol: .http,
                apiPort: nil,
                enabled: true,
                order: 2,
                mode: .native,
                scriptPath: ""
            ),
            ClientSpec(
                id: "swiftgate",
                label: "SwiftGate",
                proxyPort: 0,
                proxyProtocol: .http,
                apiPort: nil,
                enabled: true,
                order: 3,
                mode: .native,
                scriptPath: ""
            ),
        ]
    }

    /// vpn_ctl.sh entries become native. Custom adapter scripts stay as they are.
    public static func migrateLegacy(_ clients: [ClientSpec]) -> (clients: [ClientSpec], changed: Bool) {
        var changed = false
        let mapped = clients.map { client -> ClientSpec in
            guard case .vpnCtl = client.mode, client.scriptPath.hasSuffix("vpn_ctl.sh") else { return client }
            var copy = client
            copy.mode = .native
            copy.scriptPath = ""
            changed = true
            return copy
        }
        return (mapped, changed)
    }

    /// Reads the list without creating or rewriting it. Migration is applied only in memory.
    public static func loadReadOnly(at url: URL, vpnCtlPath: String) -> [ClientSpec] {
        let loaded = load(from: url)
        if loaded.exists { return migrateLegacy(loaded.clients).clients }
        return defaults(vpnCtlPath: vpnCtlPath)
    }

    public static func loadOrCreate(at url: URL, vpnCtlPath: String) -> [ClientSpec] {
        let loaded = load(from: url)
        if loaded.exists {
            let migrated = migrateLegacy(loaded.clients)
            if migrated.changed {
                let backup = url.appendingPathExtension("huanxian-backup")
                if !FileManager.default.fileExists(atPath: backup.path) {
                    try? FileManager.default.copyItem(at: url, to: backup)
                }
                save(migrated.clients, to: url)
            }
            return migrated.clients
        }
        let clients = defaults(vpnCtlPath: vpnCtlPath)
        save(clients, to: url)
        let adapters = url.deletingLastPathComponent().appendingPathComponent("adapters", isDirectory: true)
        FileStore.ensureDirectory(adapters)
        return clients
    }

    public static func load(from url: URL) -> (exists: Bool, clients: [ClientSpec]) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (false, [])
        }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONCoders.decoder().decode([ClientSpec].self, from: data) else {
            return (true, [])
        }
        return (true, normalize(decoded))
    }

    @discardableResult
    public static func save(_ clients: [ClientSpec], to url: URL) -> [ClientSpec] {
        let clean = normalize(clients)
        let encoder = JSONCoders.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(clean) {
            FileStore.write(data, to: url, mode: 0o600)
        }
        return clean
    }

    public static func normalize(_ clients: [ClientSpec]) -> [ClientSpec] {
        let sorted = clients.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.id < rhs.id
        }
        return sorted.enumerated().map { index, client in
            var copy = client
            copy.order = index
            copy.label = copy.label.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.scriptPath = copy.scriptPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if copy.apiPort == 0 { copy.apiPort = nil }
            return copy
        }
    }

    /// Empty string means the list is usable.
    public static func validationError(_ clients: [ClientSpec]) -> String? {
        var seen: Set<String> = []
        for client in clients {
            if !ClientID.isSafe(client.id) {
                return "线路 id「\(client.id)」只能以字母开头，后面使用字母、数字、下划线或连字符"
            }
            if seen.contains(client.id) {
                return "线路 id「\(client.id)」重复了"
            }
            seen.insert(client.id)
            if client.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "\(client.id) 缺少显示名"
            }
            if client.proxyPort == 0 && client.mode == .native {
                // Port is filled in at runtime from the mihomo core process.
            } else if !(1...65535).contains(client.proxyPort) {
                return "\(client.label) 的本机端口无效"
            }
            if let api = client.apiPort, !(1...65535).contains(api) {
                return "\(client.label) 的 API 端口无效"
            }
            let path = client.scriptPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if client.mode.usesScript && (path.isEmpty || path.contains("\n") || path.contains("\0")) {
                return "\(client.label) 缺少脚本路径"
            }
        }
        return nil
    }

    public static func label(for id: String, in clients: [ClientSpec]) -> String {
        if let label = clients.first(where: { $0.id == id })?.label { return label }
        return id.isEmpty ? "未知" : id
    }

    public static func enabled(in clients: [ClientSpec]) -> [ClientSpec] {
        normalize(clients).filter(\.enabled)
    }

    public static func nextEnabled(after id: String, in clients: [ClientSpec]) -> ClientSpec? {
        let rows = enabled(in: clients)
        guard !rows.isEmpty else { return nil }
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return rows[0] }
        return rows[(index + 1) % rows.count]
    }
}

public enum SwitchOrigin: String, Codable, Equatable {
    case menu
    case window
    case hotkey
    case cli
    case api
    case auto
    case detect

    public var respectsGuards: Bool {
        switch self {
        case .cli, .api, .auto: return true
        case .menu, .window, .hotkey, .detect: return false
        }
    }

    public var label: String {
        switch self {
        case .menu: return "手动·菜单"
        case .window: return "手动·窗口"
        case .hotkey: return "手动·快捷键"
        case .cli: return "外部·命令行"
        case .api: return "外部·接口"
        case .auto: return "自动"
        case .detect: return "检测"
        }
    }
}

public enum HotkeySpec {
    public static let display = "⌃⌥⌘S"
    public static let summary = "全局快捷键 \(display) 按已启用线路的排序切到下一条，记为手动切换。"
}
