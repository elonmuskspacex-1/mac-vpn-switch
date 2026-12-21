import Foundation
#if canImport(Darwin)
import Darwin
#endif

public struct PortListener: Equatable {
    public var port: Int
    public var process: String
    public var pid: Int

    public init(port: Int, process: String, pid: Int = 0) {
        self.port = port
        self.process = process
        self.pid = pid
    }
}

public struct SocketListener: Equatable {
    public var path: String
    public var process: String
    public var pid: Int

    public init(path: String, process: String, pid: Int) {
        self.path = path
        self.process = process
        self.pid = pid
    }
}

public struct ProcessRecord: Equatable {
    public var pid: Int
    public var ppid: Int
    public var name: String
    public var command: String

    public init(pid: Int, name: String, command: String, ppid: Int = 0) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.command = command
    }
}

public struct SystemView: Equatable {
    public var httpEnabled: Bool
    public var httpHost: String
    public var httpPort: Int
    public var httpsEnabled: Bool
    public var httpsHost: String
    public var httpsPort: Int
    public var socksEnabled: Bool
    public var socksHost: String
    public var socksPort: Int
    public var listeners: [PortListener]
    public var processes: [String]
    public var tunAddresses: [String]
    /// Interface that owns the default route, such as `utun6`. Empty when it is not a tunnel.
    public var defaultInterface: String
    /// `198.18.0.1/24` style prefixes collected from utun interfaces.
    public var tunCIDRs: [String]
    /// Full process command lines, used to find `mihomo -d`.
    public var commandLines: [String]
    public var records: [ProcessRecord]
    public var unixSockets: [SocketListener]
    /// `scutil --nc` says the Shadowrocket VPN is Connected. Root tunnel processes may be invisible to `lsof`.
    public var shadowrocketConnected: Bool

    public init(
        httpEnabled: Bool = false,
        httpHost: String = "",
        httpPort: Int = 0,
        httpsEnabled: Bool = false,
        httpsHost: String = "",
        httpsPort: Int = 0,
        socksEnabled: Bool = false,
        socksHost: String = "",
        socksPort: Int = 0,
        listeners: [PortListener] = [],
        processes: [String] = [],
        tunAddresses: [String] = [],
        defaultInterface: String = "",
        tunCIDRs: [String] = [],
        commandLines: [String] = [],
        records: [ProcessRecord] = [],
        unixSockets: [SocketListener] = [],
        shadowrocketConnected: Bool = false
    ) {
        self.httpEnabled = httpEnabled
        self.httpHost = httpHost
        self.httpPort = httpPort
        self.httpsEnabled = httpsEnabled
        self.httpsHost = httpsHost
        self.httpsPort = httpsPort
        self.socksEnabled = socksEnabled
        self.socksHost = socksHost
        self.socksPort = socksPort
        self.listeners = listeners
        self.processes = processes
        self.tunAddresses = tunAddresses
        self.defaultInterface = defaultInterface
        self.tunCIDRs = tunCIDRs
        self.commandLines = commandLines
        self.records = records
        self.unixSockets = unixSockets
        self.shadowrocketConnected = shadowrocketConnected
    }

    public func listener(port: Int) -> String? {
        listeners.first { $0.port == port }?.process
    }
}

public struct ClashPicture: Equatable {
    public var apiUp: Bool
    public var selectors: Int
    public var nodes: Int
    public var alive: Int
    public var providerNote: String
    public var delayMissing: Bool
    public var emptyGroups: [String]
    public var unauthorized: Bool
    public var listedNodes: [ClashNode]
    public var diagnosis: String
    /// Name currently selected in the controller. Empty when it was not read.
    public var currentNode: String

    public init(apiUp: Bool, selectors: Int, nodes: Int, alive: Int, providerNote: String, delayMissing: Bool, emptyGroups: [String] = [], unauthorized: Bool = false, listedNodes: [ClashNode] = [], diagnosis: String = "", currentNode: String = "") {
        self.apiUp = apiUp
        self.selectors = selectors
        self.nodes = nodes
        self.alive = alive
        self.providerNote = providerNote
        self.delayMissing = delayMissing
        self.emptyGroups = emptyGroups
        self.unauthorized = unauthorized
        self.listedNodes = listedNodes
        self.diagnosis = diagnosis
        self.currentNode = currentNode
    }

    public static let unavailable = ClashPicture(apiUp: false, selectors: 0, nodes: 0, alive: 0, providerNote: "", delayMissing: false)
    public static let needsSecret = ClashPicture(apiUp: false, selectors: 0, nodes: 0, alive: 0, providerNote: "", delayMissing: false, unauthorized: true)
}

public struct ClashNode: Equatable, Codable {
    public var name: String
    public var group: String
    public var selectable: Bool
    public var selected: Bool
    /// Non-zero when this row is a per-node listener and switching sets the system proxy to this port.
    public var port: Int

    public init(name: String, group: String, selectable: Bool = true, selected: Bool = false, port: Int = 0) {
        self.name = name
        self.group = group
        self.selectable = selectable
        self.selected = selected
        self.port = port
    }
}

public enum ClashJSON {
    private static let metaTypes: Set<String> = ["Selector", "URLTest", "Fallback", "LoadBalance", "Compatible", "Pass", "Direct", "Reject", "RejectDrop"]

    public static func picture(proxiesJSON: String, providersJSON: String, delayStatus: Int) -> ClashPicture {
        var selectors = 0
        var nodes = 0
        var alive = 0
        var emptyGroups: [String] = []
        var proxies: [String: Any] = [:]
        if let data = proxiesJSON.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let decoded = root["proxies"] as? [String: Any] {
            proxies = decoded
            for (name, value) in proxies {
                guard let info = value as? [String: Any] else { continue }
                let type = info["type"] as? String ?? ""
                if type == "Selector" || type == "URLTest" || type == "Fallback" {
                    selectors += 1
                    let all = info["all"] as? [String] ?? []
                    if all.isEmpty { emptyGroups.append(name) }
                }
                if !metaTypes.contains(type) && !type.isEmpty && !SubscriptionNodes.isAnnouncement(name) {
                    nodes += 1
                    if info["alive"] as? Bool == true { alive += 1 }
                }
            }
        }
        var note = ""
        if providersJSON.contains("EOF") { note = "EOF" }
        let providers = providerNodes(in: providersJSON)
        let grouped = Set(proxies.values.compactMap { $0 as? [String: Any] }.flatMap { $0["all"] as? [String] ?? [] })
        let report = diagnose(proxies: proxies, providers: providers, groupedNames: grouped, emptyGroups: emptyGroups)
        let current = currentSelection(in: proxies) ?? ""
        let usableLeaves = proxies.reduce(0) { count, item in
            guard let info = item.value as? [String: Any] else { return count }
            return count + (usableLeaf(name: item.key, type: info["type"] as? String ?? "") ? 1 : 0)
        }
        return ClashPicture(
            apiUp: !proxiesJSON.isEmpty,
            selectors: selectors,
            nodes: usableLeaves,
            alive: alive,
            providerNote: note,
            delayMissing: delayStatus == 404,
            emptyGroups: report.emptyGroups,
            listedNodes: report.nodes,
            diagnosis: report.diagnosis,
            currentNode: current
        )
    }

    /// The node GLOBAL is using. If that choice is itself a group, use the group's own `now`. Built-in names are not a node.
    public static func currentSelection(in proxies: [String: Any]) -> String? {
        guard let global = proxies["GLOBAL"] as? [String: Any] else { return nil }
        let chosen = (global["now"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if chosen.isEmpty { return nil }
        var name = chosen
        if let info = proxies[chosen] as? [String: Any] {
            let type = info["type"] as? String ?? ""
            if type == "Selector" || type == "URLTest" || type == "Fallback" || type == "LoadBalance" {
                let nested = (info["now"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !nested.isEmpty { name = nested }
            }
        }
        if builtinNames.contains(name.uppercased()) { return nil }
        if SubscriptionNodes.isAnnouncement(name) { return nil }
        return name
    }

    private static let builtinNames: Set<String> = ["DIRECT", "REJECT", "REJECT-DROP", "COMPATIBLE", "PASS", "GLOBAL"]

    static func usableLeaf(name: String, type: String) -> Bool {
        if builtinNames.contains(name.uppercased()) { return false }
        if SubscriptionNodes.isAnnouncement(name) { return false }
        if metaTypes.contains(type) || metaTypes.contains(type.capitalized) { return false }
        if type.compare("Compatible", options: .caseInsensitive) == .orderedSame { return false }
        if type.isEmpty { return false }
        return true
    }

    private struct ProviderNode {
        var name: String
        var type: String
    }

    private static func providerNodes(in json: String) -> [ProviderNode] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let providers = root["providers"] as? [String: Any] else { return [] }
        var nodes: [ProviderNode] = []
        for (_, value) in providers {
            guard let info = value as? [String: Any] else { continue }
            let proxies = info["proxies"] as? [[String: Any]] ?? []
            for proxy in proxies {
                let name = proxy["name"] as? String ?? ""
                if name.isEmpty { continue }
                nodes.append(ProviderNode(name: name, type: proxy["type"] as? String ?? ""))
            }
        }
        return nodes
    }

    private static func diagnose(
        proxies: [String: Any],
        providers: [ProviderNode],
        groupedNames: Set<String>,
        emptyGroups: [String]
    ) -> (emptyGroups: [String], nodes: [ClashNode], diagnosis: String) {
        var types: [String: String] = [:]
        for (name, value) in proxies {
            guard let info = value as? [String: Any] else { continue }
            types[name] = info["type"] as? String ?? ""
        }
        var unmatched: [(name: String, filter: String)] = []
        var globalNames: [String] = []
        var globalNow = ""
        for (name, value) in proxies {
            guard let info = value as? [String: Any] else { continue }
            let type = types[name] ?? ""
            guard type == "Selector" || type == "URLTest" || type == "Fallback" else { continue }
            let all = info["all"] as? [String] ?? []
            if name == "GLOBAL" {
                globalNames = all
                globalNow = info["now"] as? String ?? ""
            }
            let usable = all.filter { usableLeaf(name: $0, type: types[$0] ?? "") }
            if usable.isEmpty {
                unmatched.append((name, info["filter"] as? String ?? ""))
            }
        }
        var nodes: [ClashNode] = []
        var seen = Set<String>()
        for name in globalNames where usableLeaf(name: name, type: types[name] ?? "") && seen.insert(name).inserted {
            nodes.append(ClashNode(name: name, group: "GLOBAL", selected: name == globalNow))
        }
        var infoCount = 0
        for provider in providers {
            if SubscriptionNodes.isAnnouncement(provider.name) {
                infoCount += 1
                continue
            }
            guard usableLeaf(name: provider.name, type: provider.type) else { continue }
            if groupedNames.contains(provider.name) { continue }
            if seen.insert(provider.name).inserted {
                nodes.append(ClashNode(name: provider.name, group: "不在任何组", selectable: false))
            }
        }
        var parts: [String] = []
        if nodes.filter(\.selectable).isEmpty { parts.append("没有可用节点") }
        if !providers.isEmpty {
            parts.append("订阅里有 \(providers.count) 个节点，其中 \(infoCount) 个是信息节点")
        }
        for item in unmatched {
            if item.filter.isEmpty {
                parts.append("代理组 \(item.name) 的筛选没有匹配到节点")
            } else {
                parts.append("代理组 \(item.name) 的筛选「\(item.filter)」没有匹配到节点")
            }
        }
        if nodes.contains(where: { !$0.selectable }) {
            parts.append("有 \(nodes.filter { !$0.selectable }.count) 个节点不在任何组，无法切换")
        }
        let labels = unmatched.map { item in item.filter.isEmpty ? item.name : "\(item.name)（\(item.filter)）" }
        return (labels, nodes, parts.joined(separator: "。"))
    }

    /// Nodes inside GLOBAL and the fullest selector. Empty filter groups stay out of this list.
    public static func listedNodes(in proxies: [String: Any]) -> [ClashNode] {
        struct Group {
            var name: String
            var names: [String]
        }
        var types: [String: String] = [:]
        var groups: [Group] = []
        for (name, value) in proxies {
            guard let info = value as? [String: Any] else { continue }
            let type = info["type"] as? String ?? ""
            types[name] = type
            if type == "Selector" || type == "URLTest" || type == "Fallback" {
                groups.append(Group(name: name, names: info["all"] as? [String] ?? []))
            }
        }
        func usable(_ name: String) -> Bool {
            if SubscriptionNodes.isAnnouncement(name) { return false }
            if let type = types[name], metaTypes.contains(type) { return false }
            return true
        }
        let global = groups.first { $0.name == "GLOBAL" }
        let main = groups.filter { $0.name != "GLOBAL" }.max { lhs, rhs in
            lhs.names.filter(usable).count < rhs.names.filter(usable).count
        }
        var seen = Set<String>()
        var listed: [ClashNode] = []
        for group in [global, main].compactMap({ $0 }) {
            for name in group.names where usable(name) {
                let key = group.name + "\u{1f}" + name
                if seen.insert(key).inserted {
                    listed.append(ClashNode(name: name, group: group.name))
                }
            }
        }
        return listed
    }
}

public enum NetworksetupText {
    public static func enabled(from text: String) -> Bool {
        text.lowercased().contains("enabled: yes")
    }

    public static func server(from text: String) -> String {
        value("server", text)
    }

    public static func port(from text: String) -> Int {
        Int(value("port", text)) ?? 0
    }

    public static func services(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("An asterisk") && !trimmed.hasPrefix("*")
        }
    }

    public static func valuePublic(_ key: String, _ text: String) -> String {
        value(key, text)
    }

    private static func value(_ key: String, _ text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = String(line)
            let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == key { return parts[1] }
        }
        return ""
    }
}

public struct TunAddress: Equatable {
    public var interfaceName: String
    public var address: String
    public var prefix: Int

    public init(interfaceName: String, address: String, prefix: Int) {
        self.interfaceName = interfaceName
        self.address = address
        self.prefix = prefix
    }
}

public enum IfconfigText {
    public static func tuns(from text: String) -> [TunAddress] {
        var found: [TunAddress] = []
        var interfaceName = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if !line.hasPrefix("\t") && !line.hasPrefix(" ") {
                interfaceName = line.split(separator: ":").first.map(String.init) ?? ""
                continue
            }
            guard interfaceName.lowercased().hasPrefix("utun") else { continue }
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let inet = fields.firstIndex(of: "inet"), inet + 1 < fields.count else { continue }
            let address = fields[inet + 1]
            let prefix = netmaskPrefix(fields)
            found.append(TunAddress(interfaceName: interfaceName, address: address, prefix: prefix))
        }
        return found
    }

    private static func netmaskPrefix(_ fields: [String]) -> Int {
        guard let index = fields.firstIndex(of: "netmask"), index + 1 < fields.count else { return 32 }
        let raw = fields[index + 1]
        if raw.contains(".") {
            let bits = raw.split(separator: ".").compactMap { UInt8($0) }.map { $0.nonzeroBitCount }.reduce(0, +)
            return bits == 0 ? 32 : bits
        }
        let hex = raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw
        guard let value = UInt32(hex, radix: 16) else { return 32 }
        let bits = value.nonzeroBitCount
        return bits == 0 ? 32 : bits
    }
}

public enum RouteText {
    public static func defaultInterface(from text: String) -> String {
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = String(raw).split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "interface" { return parts[1] }
        }
        return ""
    }
}

public enum ProcessText {
    public static func names(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { line in
            let raw = String(line).trimmingCharacters(in: .whitespaces)
            return raw.split(separator: "/").last.map(String.init) ?? raw
        }.filter { !$0.isEmpty }
    }
}

public enum LsofText {
    public static func listeners(from text: String) -> [PortListener] {
        var found: [PortListener] = []
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let columns = String(line).split(whereSeparator: \.isWhitespace).map(String.init)
            guard let name = columns.first else { continue }
            guard let address = columns.last(where: { $0.contains(":") }) else { continue }
            let portText = address.split(separator: ":").last.map(String.init) ?? ""
            let digits = portText.filter(\.isNumber)
            guard let port = Int(digits), port > 0 else { continue }
            let pid = columns.count > 1 ? Int(columns[1]) ?? 0 : 0
            if !found.contains(where: { $0.port == port && $0.pid == pid }) {
                found.append(PortListener(port: port, process: name, pid: pid))
            }
        }
        return found
    }
}

public enum NativeLogic {
    public static func observe(
        clients: [ClientSpec],
        system: SystemView,
        clash: ClashPicture?,
        endpoints: [MihomoEndpoint] = [],
        pictures: [String: ClashPicture] = [:]
    ) -> [LineObservation] {
        let overlap = fakeIPOverlap(system)
        return clients.map { client in
            let endpoint = endpoints.first { $0.clientID == client.id }
            let port = (endpoint?.mixedPort ?? 0) > 0 ? endpoint!.mixedPort : client.proxyPort
            let owner = port > 0 ? system.listener(port: port) : nil
            let processUp = processRunning(client, system) || endpoint?.running == true
            var current = proxyMatches(system, port: port)
            let rocketLive = client.id == "shadowrocket" && shadowrocketLive(system, port: port)
            if rocketLive { current = true }
            if client.id == "shadowrocket", tunRouteIsCurrent(system) { current = true }
            if let endpoint, endpoint.nodePorts.contains(where: { proxyMatches(system, port: $0) }) { current = true }
            if !system.httpEnabled && !system.httpsEnabled && !system.socksEnabled,
               let endpoint, endpoint.tun, system.defaultInterface.lowercased().hasPrefix("utun"),
               !system.processes.contains(where: { $0.lowercased().contains("macpacket") }) {
                current = true
            }
            var notes: [String] = []
            if let owner, !expectedOwner(client, owner), endpoint == nil {
                notes.append("端口 \(port) 被 \(owner) 占用")
            }
            if processUp && owner == nil && (endpoint?.mixedPort ?? 0) == 0 && client.id != "swiftgate" && client.id != "clashverge" && !rocketLive {
                notes.append("客户端未连接")
            }
            if let endpoint {
                if !endpoint.running || (endpoint.mixedPort == 0 && endpoint.controllerSocket.isEmpty && owner == nil) {
                    notes.append("客户端未连接")
                } else if !endpoint.note.isEmpty {
                    notes.append(endpoint.note)
                }
            } else if client.id == "swiftgate" || client.id == "clashverge" {
                notes.append("客户端未连接")
            }
            let familyPicture = pictures[client.id] ?? (client.id == "clash" ? clash : nil)
            if let familyPicture, client.id == "clash" || endpoints.contains(where: { $0.clientID == client.id }) {
                notes.append(clashDetail(portOpen: owner != nil || (endpoints.first { $0.clientID == client.id }?.mixedPort ?? 0) > 0, picture: familyPicture))
            }
            if overlap, client.id == "shadowrocket" || client.id == "clash" {
                notes.append("小火箭 TUN 198.18.0.1/24 与 mihomo fake-ip 198.18.0.1/16 重叠")
            }
            let running = owner != nil || endpoint?.running == true || rocketLive || (client.id == "shadowrocket" && tunActive(system))
            var uniqueNotes: [String] = []
            for note in notes where !note.isEmpty && !uniqueNotes.contains(note) { uniqueNotes.append(note) }
            let detail = uniqueNotes.joined(separator: "。")
            return LineObservation(
                id: client.id,
                running: running,
                isCurrent: current,
                healthy: current ? (detail.contains("没有可用节点") ? false : true) : nil,
                proxy: current ? StatusText.systemProxy(system) : "",
                ok: true,
                exitCode: 0,
                output: detail,
                error: detail.isEmpty ? nil : detail
            )
        }
    }

    public static func clashDetail(portOpen: Bool, picture: ClashPicture) -> String {
        if picture.unauthorized {
            return portOpen ? "端口已开，但 9090 需要密钥" : "9090 需要密钥"
        }
        guard picture.apiUp else {
            return portOpen ? "端口已开，但 9090 控制器没有响应" : ""
        }
        var extra = ""
        if !picture.emptyGroups.isEmpty {
            extra = "。代理组 \(picture.emptyGroups.joined(separator: "、")) 的筛选没有匹配到节点"
        }
        if !picture.diagnosis.isEmpty {
            var text = portOpen ? "端口已开，但\(picture.diagnosis)" : picture.diagnosis
            if picture.providerNote == "EOF" { text += "。订阅刷新失败（EOF）" }
            if picture.delayMissing { text += "。delay 接口返回 404，改用端口和订阅状态判断" }
            return text
        }
        if picture.nodes == 0 || picture.alive == 0 {
            let why = picture.providerNote.isEmpty ? "订阅里没有可用节点" : "订阅刷新失败（\(picture.providerNote)）"
            var text = portOpen ? "端口已开，但没有可用节点。\(why)" : why
            if picture.delayMissing { text += "。delay 接口返回 404，改用端口和订阅状态判断" }
            return text + extra
        }
        if picture.delayMissing { return "delay 接口返回 404，改用端口和订阅状态判断" + extra }
        return extra.isEmpty ? "" : String(extra.dropFirst())
    }

    /// Connected when the system proxy, the VPN session, or the packet tunnel says so.
    /// `lsof` often cannot see `MacPacketTunnel` because it runs as root, and the Mac app may publish HTTP 1082 with SOCKS off.
    private static func shadowrocketLive(_ system: SystemView, port: Int) -> Bool {
        if proxyMatches(system, port: port) { return true }
        if system.shadowrocketConnected { return true }
        let packet = processRunning(ClientSpec(
            id: "shadowrocket", label: "", proxyPort: port, proxyProtocol: .http,
            apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""
        ), system) || expectedOwner(
            ClientSpec(id: "shadowrocket", label: "", proxyPort: port, proxyProtocol: .http, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            system.listener(port: port) ?? ""
        )
        return packet && system.defaultInterface.lowercased().hasPrefix("utun")
    }

    private static func proxyMatches(_ system: SystemView, port: Int) -> Bool {
        guard port > 0 else { return false }
        let loopback = ["127.0.0.1", "localhost", "::1"]
        let http = system.httpEnabled && loopback.contains(system.httpHost) && system.httpPort == port
        let https = system.httpsEnabled && loopback.contains(system.httpsHost) && system.httpsPort == port
        let socks = system.socksEnabled && loopback.contains(system.socksHost) && system.socksPort == port
        return http || https || socks
    }

    private static func isCurrent(_ client: ClientSpec, _ system: SystemView) -> Bool {
        let loopback = ["127.0.0.1", "localhost", "::1"]
        switch client.proxyProtocol {
        case .http:
            let http = system.httpEnabled && loopback.contains(system.httpHost) && system.httpPort == client.proxyPort
            let https = system.httpsEnabled && loopback.contains(system.httpsHost) && system.httpsPort == client.proxyPort
            return http || https
        case .socks:
            if system.socksEnabled && loopback.contains(system.socksHost) && system.socksPort == client.proxyPort {
                return true
            }
            return client.id == "shadowrocket" && tunRouteIsCurrent(system)
        }
    }

    /// Shadowrocket's packet tunnel keeps the system proxy off and sends traffic through utun.
    private static func tunRouteIsCurrent(_ system: SystemView) -> Bool {
        guard system.defaultInterface.lowercased().hasPrefix("utun") else { return false }
        guard !system.httpEnabled && !system.httpsEnabled && !system.socksEnabled else { return false }
        let fakeIP = system.tunAddresses.contains { $0 == "198.18.0.1" || $0.hasPrefix("198.18.0.") }
        guard fakeIP else { return false }
        let extensionUp = processRunning(ClientSpec(
            id: "shadowrocket", label: "", proxyPort: 1082, proxyProtocol: .socks,
            apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""
        ), system) || expectedOwner(
            ClientSpec(id: "shadowrocket", label: "", proxyPort: 1082, proxyProtocol: .socks, apiPort: nil, enabled: true, order: 0, mode: .native, scriptPath: ""),
            system.listener(port: 1082) ?? ""
        )
        return extensionUp
    }

    private static func otherProxy(_ system: SystemView, except port: Int) -> Bool {
        (system.httpEnabled && system.httpPort != 0 && system.httpPort != port)
            || (system.httpsEnabled && system.httpsPort != 0 && system.httpsPort != port)
    }

    private static func tunActive(_ system: SystemView) -> Bool {
        system.tunAddresses.contains { $0 == "198.18.0.1" || $0.hasPrefix("198.18.0.") }
    }

    private static func fakeIPOverlap(_ system: SystemView) -> Bool {
        let rocket = system.processes.contains { $0.lowercased().contains("shadowrocket") } || tunActive(system)
        let clash = system.processes.contains { name in
            let lower = name.lowercased()
            return lower.contains("mihomo") || lower.contains("clash")
        }
        return rocket && clash && tunActive(system)
    }

    private static func processRunning(_ client: ClientSpec, _ system: SystemView) -> Bool {
        let names = expectedNames(client)
        return system.processes.contains { process in
            let lower = process.lowercased()
            return names.contains { lower.contains($0) }
        }
    }

    private static func expectedOwner(_ client: ClientSpec, _ owner: String) -> Bool {
        let lower = owner.lowercased()
        return expectedNames(client).contains { lower.contains($0) }
    }

    private static func expectedNames(_ client: ClientSpec) -> [String] {
        switch client.id {
        case "shadowrocket": return ["shadowrocket", "macpacket"]
        case "clash": return ["mihomo", "clash"]
        case "jilianyun": return ["jilianyun", "极连云"]
        default: return [client.id.lowercased()]
        }
    }
}

public struct LinePause: Codable, Equatable {
    public var failures: Int
    public var paused: Bool
    public var reason: String
    public var nextProbeAt: Date?
    /// User turned this off. The 30 minute recovery probe must not bring it back.
    public var manual: Bool

    public init(failures: Int = 0, paused: Bool = false, reason: String = "", nextProbeAt: Date? = nil, manual: Bool = false) {
        self.failures = failures
        self.paused = paused
        self.reason = reason
        self.nextProbeAt = nextProbeAt
        self.manual = manual
    }

    public var banner: String {
        if manual && paused { return "已手动暂停" }
        return paused ? "已暂停（\(failures) 次失败）\(reason.isEmpty ? "" : "：\(reason)")" : ""
    }

    enum CodingKeys: String, CodingKey {
        case failures, paused, reason, nextProbeAt, manual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        failures = try container.decodeIfPresent(Int.self, forKey: .failures) ?? 0
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        reason = try container.decodeIfPresent(String.self, forKey: .reason) ?? ""
        nextProbeAt = try container.decodeIfPresent(Date.self, forKey: .nextProbeAt)
        manual = try container.decodeIfPresent(Bool.self, forKey: .manual) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(failures, forKey: .failures)
        try container.encode(paused, forKey: .paused)
        try container.encode(reason, forKey: .reason)
        try container.encodeIfPresent(nextProbeAt, forKey: .nextProbeAt)
        try container.encode(manual, forKey: .manual)
    }
}

public enum PausePolicy {
    public static let strike = 3
    /// One cheap recovery probe this long after a failure pause. Not the health-check interval.
    public static let recoveryInterval: TimeInterval = 30 * 60

    public static func manual(_ reason: String) -> LinePause {
        LinePause(failures: 0, paused: true, reason: reason, nextProbeAt: nil, manual: true)
    }

    public static func record(failed: Bool, reason: String, state: LinePause, now: Date) -> LinePause {
        if state.manual { return state }
        if !failed {
            return LinePause()
        }
        if state.paused {
            var copy = state
            copy.reason = reason
            copy.nextProbeAt = now.addingTimeInterval(recoveryInterval)
            return copy
        }
        let count = state.failures + 1
        let paused = count >= strike
        return LinePause(
            failures: count,
            paused: paused,
            reason: reason,
            nextProbeAt: paused ? now.addingTimeInterval(recoveryInterval) : nil
        )
    }

    /// `force` does not wake a paused line early. An overdue pause is probed once, then waits another 30 minutes.
    public static func shouldProbe(state: LinePause, now: Date, force: Bool) -> Bool {
        if state.manual { return false }
        if !state.paused { return true }
        _ = force
        guard let next = state.nextProbeAt else { return false }
        return now >= next
    }
}

public protocol ClashPicturing: AnyObject {
    func picture(port: Int, secret: String?) -> ClashPicture
    func pictureUnix(path: String, secret: String?) -> ClashPicture
    func selectNode(port: Int, unixPath: String, secret: String?, group: String, node: String) -> CtlResult
    func nodeDelay(port: Int, unixPath: String, secret: String?, node: String) -> (milliseconds: Int?, timedOut: Bool)
    func setTun(port: Int, unixPath: String, secret: String?, enabled: Bool) -> CtlResult
}

public enum MihomoConfigText {
    public struct Controller: Equatable {
        public var port: Int
        public var secret: String

        public init(port: Int, secret: String) {
            self.port = port
            self.secret = secret
        }
    }

    /// Reads only top-level `secret` and `external-controller`. Nested node fields are ignored.
    public static func controller(in yaml: String) -> Controller {
        var port = 0
        var secret = ""
        for raw in yaml.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            guard indent == 0 else { continue }
            if trimmed.hasPrefix("secret:") {
                secret = scalar(String(trimmed.dropFirst("secret:".count)))
            } else if trimmed.hasPrefix("external-controller:") {
                port = controllerPort(scalar(String(trimmed.dropFirst("external-controller:".count))))
            }
        }
        return Controller(port: port, secret: secret)
    }

    private static func scalar(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if let comment = value.firstIndex(of: "#"), !value.hasPrefix("\"") && !value.hasPrefix("'") {
            value = String(value[..<comment]).trimmingCharacters(in: .whitespaces)
        }
        if value.hasPrefix("\"") || value.hasPrefix("'") {
            let quote = value.removeFirst()
            if let end = value.firstIndex(of: quote) { value = String(value[..<end]) }
        }
        return value
    }

    private static func controllerPort(_ value: String) -> Int {
        let hostPort = value.split(separator: ":").last.map(String.init) ?? ""
        return Int(hostPort) ?? 0
    }
}

public enum MihomoLaunch {
    public static func directories(in commandLines: [String]) -> [String] {
        var found: [String] = []
        for line in commandLines {
            let parts = split(line)
            var index = 0
            while index < parts.count {
                let part = parts[index]
                if part == "-d" || part == "--dir" || part == "--directory" {
                    if index + 1 < parts.count { found.append(parts[index + 1]) }
                    index += 2
                    continue
                }
                for prefix in ["-d=", "--dir=", "--directory="] where part.hasPrefix(prefix) {
                    let value = String(part.dropFirst(prefix.count))
                    if !value.isEmpty { found.append(value) }
                }
                index += 1
            }
        }
        return found
    }

    public static func configFiles(commandLines: [String], home: String) -> [String] {
        var paths: [String] = []
        for dir in directories(in: commandLines) {
            let expanded = expand(dir, home: home)
            paths.append(URL(fileURLWithPath: expanded).appendingPathComponent("config.yaml").path)
        }
        for candidate in MihomoConfigLocations.candidates(home: home) where !paths.contains(candidate) {
            paths.append(candidate)
        }
        return paths
    }

    private static func expand(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + "/" + String(path.dropFirst(2)) }
        return path
    }

    private static func split(_ line: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        for character in line {
            if quote == nil && (character == "\"" || character == "'") {
                quote = character
                continue
            }
            if let active = quote, character == active {
                quote = nil
                continue
            }
            if quote == nil && character.isWhitespace {
                if !current.isEmpty {
                    parts.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}

public enum ClashAPISecret {
    public static let keychainAccount = "clash.apiSecret"

    /// Environment, then keychain, then the support-directory file, then the mihomo config text.
    public static func resolve(environment: String?, keychain: String?, file: String?, configText: String?) -> String? {
        let configSecret = configText.map { MihomoConfigText.controller(in: $0).secret }
        for candidate in [environment, keychain, file, configSecret] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}

public protocol NativeControlling: AnyObject {
    func readSystem() -> SystemView
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult
    func openApplication(_ name: String) -> CtlResult
    func openBundle(_ bundleID: String) -> CtlResult
    func vpnServices() -> [VPNService]
    func stopVPN(_ service: String) -> CtlResult
    func startVPN(_ service: String) -> CtlResult
    func openURL(_ url: String) -> CtlResult
}

extension NativeControlling {
    public func vpnServices() -> [VPNService] { [] }

    public func stopVPN(_ service: String) -> CtlResult {
        _ = service
        return CtlResult(code: 1, stdout: "", stderr: "当前环境不能断开系统 VPN\n")
    }

    public func startVPN(_ service: String) -> CtlResult {
        _ = service
        return CtlResult(code: 1, stdout: "", stderr: "当前环境不能连接系统 VPN\n")
    }

    public func openURL(_ url: String) -> CtlResult {
        _ = url
        return CtlResult(code: 1, stdout: "", stderr: "当前环境不能打开地址\n")
    }
}

public final class EmptyNative: NativeControlling {
    public init() {}
    public func readSystem() -> SystemView { SystemView() }
    public func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        CtlResult(code: 1, stdout: "", stderr: "当前环境不能修改系统代理\n")
    }
    public func openApplication(_ name: String) -> CtlResult {
        CtlResult(code: 1, stdout: "", stderr: "当前环境不能打开 \(name)\n")
    }
    public func openBundle(_ bundleID: String) -> CtlResult {
        CtlResult(code: 1, stdout: "", stderr: "当前环境不能打开 \(bundleID)\n")
    }
}

#if canImport(Darwin)
public final class DarwinNativeControl: NativeControlling {
    public var forbidSwitch: Bool
    public init(env: [String: String]? = nil) {
        let env = env ?? AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        forbidSwitch = env["HUANXIAN_FORBID_SWITCH"] == "1"
    }

    public func readSystem() -> SystemView {
        let chosen = chosenService()
        let web = run(["-getwebproxy", chosen])
        let secure = run(["-getsecurewebproxy", chosen])
        let socks = run(["-getsocksfirewallproxy", chosen])
        let lsof = runProgram("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"])
        let tuns = IfconfigText.tuns(from: runProgram("/sbin/ifconfig", ["-a"]))
        let records = DarwinProcesses.records()
        let names = records.map(\.name)
        var view = SystemView(
            httpEnabled: NetworksetupText.enabled(from: web),
            httpHost: NetworksetupText.server(from: web),
            httpPort: NetworksetupText.port(from: web),
            httpsEnabled: NetworksetupText.enabled(from: secure),
            httpsHost: NetworksetupText.server(from: secure),
            httpsPort: NetworksetupText.port(from: secure),
            socksEnabled: NetworksetupText.enabled(from: socks),
            socksHost: NetworksetupText.server(from: socks),
            socksPort: NetworksetupText.port(from: socks),
            listeners: LsofText.listeners(from: lsof),
            processes: names,
            tunAddresses: tuns.map(\.address),
            defaultInterface: RouteText.defaultInterface(from: runProgram("/sbin/route", ["-n", "get", "default"])),
            tunCIDRs: tuns.map { "\($0.address)/\($0.prefix)" },
            commandLines: records.map(\.command),
            records: records,
            unixSockets: unixSockets(for: records)
        )
        if let live = ScutilProxyText.read(runProgram("/usr/sbin/scutil", ["--proxy"])) {
            view.httpEnabled = live.httpEnabled
            view.httpHost = live.httpHost
            view.httpPort = live.httpPort
            view.httpsEnabled = live.httpsEnabled
            view.httpsHost = live.httpsHost
            view.httpsPort = live.httpsPort
            view.socksEnabled = live.socksEnabled
            view.socksHost = live.socksHost
            view.socksPort = live.socksPort
        }
        view.shadowrocketConnected = vpnServices().contains { $0.shadowrocket && $0.connected }
        return view
    }

    /// One resolution for read, write, and rollback. Never the first item of `-listallnetworkservices`.
    private func chosenService() -> String {
        let order = NetworkServicePick.order(from: run(["-listnetworkserviceorder"]))
        let primary = NetworkServicePick.primary(from: scutilState())
        let ipv4 = NetworkServicePick.ipv4Devices(from: runProgram("/sbin/ifconfig", ["-a"]))
        if let chosen = NetworkServicePick.choose(primary: primary, order: order, ipv4Devices: ipv4) {
            return chosen
        }
        return "Wi-Fi"
    }

    private func scutilState() -> String {
        let result = ChildProcess.run(
            executable: "/bin/sh",
            arguments: ["-c", "printf 'show State:/Network/Global/IPv4\\n' | /usr/sbin/scutil"],
            timeout: 8
        )
        return result.stdoutText + result.stderrText
    }

    public func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        let service = chosenService()
        let backup = readBackup(service)
        var text = ""
        for command in ProxyPlan.applyCommands(service: service, port: port, kind: kind) {
            text += run(command)
        }
        if text.lowercased().contains("permission") || text.lowercased().contains("not permitted") {
            for command in ProxyPlan.restoreCommands(service: service, saved: backup) {
                _ = run(command)
            }
            return CtlResult(code: 1, stdout: "", stderr: "设置系统代理需要当前用户权限。已尝试恢复原来的代理。\n\(text)")
        }
        let after = readBackup(service)
        let view = SystemView(
            httpEnabled: after.httpOn, httpHost: after.httpHost, httpPort: after.httpPort,
            httpsEnabled: after.httpsOn, httpsHost: after.httpsHost, httpsPort: after.httpsPort,
            socksEnabled: after.socksOn, socksHost: after.socksHost, socksPort: after.socksPort
        )
        if !ProxyPlan.matches(system: view, port: port, kind: kind) {
            var restored = ""
            for command in ProxyPlan.restoreCommands(service: service, saved: backup) {
                restored += run(command)
            }
            return CtlResult(code: 1, stdout: "", stderr: "系统代理读回和要设置的不一致，写入的网络服务是 \(service)。已尝试恢复原来的代理。\n\(text)\n\(restored)")
        }
        let liveText = runProgram("/usr/sbin/scutil", ["--proxy"])
        let live = ScutilProxyText.read(liveText)
        if live == nil || !ProxyPlan.matches(system: live ?? SystemView(), port: port, kind: kind) {
            var restored = ""
            for command in ProxyPlan.restoreCommands(service: service, saved: backup) {
                restored += run(command)
            }
            let detail = NetworkServicePick.readbackFailure(live: live, port: port, service: service)
            return CtlResult(code: 1, stdout: "", stderr: "\(detail)已尝试恢复原来的代理。\n\(restored)")
        }
        return CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port) 服务 \(service)\n", stderr: text)
    }

    private func readBackup(_ service: String) -> ProxyBackup {
        let web = run(["-getwebproxy", service])
        let secure = run(["-getsecurewebproxy", service])
        let socks = run(["-getsocksfirewallproxy", service])
        let pac = run(["-getautoproxyurl", service])
        return ProxyBackup(
            httpOn: NetworksetupText.enabled(from: web),
            httpHost: NetworksetupText.server(from: web),
            httpPort: NetworksetupText.port(from: web),
            httpsOn: NetworksetupText.enabled(from: secure),
            httpsHost: NetworksetupText.server(from: secure),
            httpsPort: NetworksetupText.port(from: secure),
            socksOn: NetworksetupText.enabled(from: socks),
            socksHost: NetworksetupText.server(from: socks),
            socksPort: NetworksetupText.port(from: socks),
            pacOn: NetworksetupText.enabled(from: pac),
            pacURL: NetworksetupText.valuePublic("url", pac)
        )
    }

    public func openApplication(_ name: String) -> CtlResult {
        let output = runProgram("/usr/bin/open", ["-a", name])
        return CtlResult(code: 0, stdout: output, stderr: "")
    }

    public func openBundle(_ bundleID: String) -> CtlResult {
        let output = runProgram("/usr/bin/open", ["-b", bundleID])
        return CtlResult(code: 0, stdout: output, stderr: "")
    }

    public func vpnServices() -> [VPNService] {
        VPNServiceList.parse(runProgram("/usr/sbin/scutil", VPNControl.listArguments()))
    }

    public func stopVPN(_ service: String) -> CtlResult {
        vpnCommand(VPNControl.stopArguments(service), denied: "断开系统 VPN 没有权限。")
    }

    public func startVPN(_ service: String) -> CtlResult {
        vpnCommand(VPNControl.startArguments(service), denied: "连接系统 VPN 没有权限。")
    }

    public func openURL(_ url: String) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        guard url == ShadowrocketVPN.disconnectURL else {
            return CtlResult(code: 1, stdout: "", stderr: "不打开这个地址\n")
        }
        let output = runProgram("/usr/bin/open", [url])
        return CtlResult(code: 0, stdout: output, stderr: "")
    }

    private func vpnCommand(_ args: [String], denied: String) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        guard args.count >= 3, VPNControl.isSafe(args[2]) else {
            return CtlResult(code: 1, stdout: "", stderr: "系统 VPN 服务名无效\n")
        }
        let output = runProgram("/usr/sbin/scutil", args)
        let lower = output.lowercased()
        if lower.contains("permission") || lower.contains("not permitted") || lower.contains("not authorized") {
            return CtlResult(code: 1, stdout: "", stderr: "\(denied)\(output)\n")
        }
        return CtlResult(code: 0, stdout: output, stderr: "")
    }

    private func unixSockets(for records: [ProcessRecord]) -> [SocketListener] {
        let interesting = records.filter { record in
            let lower = (record.name + record.command).lowercased()
            return lower.contains("mihomo") || lower.contains("jilianyun") || lower.contains("swiftgate") || lower.contains("verge") || record.name == "core"
        }
        var sockets: [SocketListener] = []
        for record in interesting {
            let text = runProgram("/usr/sbin/lsof", ["-nP", "-a", "-p", String(record.pid), "-U"])
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = String(raw)
                guard let path = line.split(whereSeparator: \.isWhitespace).map(String.init).last(where: { $0.contains(".sock") || $0.hasPrefix("/") }) else { continue }
                if path == "NAME" { continue }
                sockets.append(SocketListener(path: path, process: record.name, pid: record.pid))
            }
        }
        return sockets
    }

    private func run(_ args: [String]) -> String {
        runProgram("/usr/sbin/networksetup", args)
    }

    private func runProgram(_ path: String, _ args: [String]) -> String {
        let result = ChildProcess.run(executable: path, arguments: args, timeout: 8)
        return result.stdoutText + result.stderrText
    }
}

enum DarwinProcesses {
    static func records() -> [ProcessRecord] {
        commandLines().compactMap { pair in
            let command = pair.command
            guard !command.isEmpty else { return nil }
            let name = command.split(separator: " ").first.map { part in
                part.split(separator: "/").last.map(String.init) ?? String(part)
            } ?? command
            return ProcessRecord(pid: Int(pair.pid), name: name, command: command, ppid: pair.ppid)
        }
    }

    /// Arguments of this user's processes via `sysctl`, not `ps`.
    static func commandLines() -> [(pid: Int32, ppid: Int, command: String)] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        if call(&name, nil, &size) != 0 || size <= 0 { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride
        var info = [kinfo_proc](repeating: kinfo_proc(), count: max(count, 1))
        let listed = info.withUnsafeMutableBytes { raw -> Int32 in
            call(&name, raw.baseAddress, &size)
        }
        if listed != 0 { return [] }
        let used = size / MemoryLayout<kinfo_proc>.stride
        var lines: [(pid: Int32, ppid: Int, command: String)] = []
        for proc in info.prefix(used) {
            let pid = proc.kp_proc.p_pid
            if pid <= 0 { continue }
            if let line = arguments(pid: pid), !line.isEmpty {
                lines.append((pid, Int(proc.kp_eproc.e_ppid), line))
            }
        }
        return lines
    }

    private static func call(_ name: inout [Int32], _ pointer: UnsafeMutableRawPointer?, _ size: inout Int) -> Int32 {
        name.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, u_int(buffer.count), pointer, &size, nil, 0)
        }
    }

    private static func arguments(pid: Int32) -> String? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        if call(&name, nil, &size) != 0 || size <= 0 { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        let copied = bytes.withUnsafeMutableBytes { raw -> Int32 in
            call(&name, raw.baseAddress, &size)
        }
        if copied != 0 || size < 4 { return nil }
        bytes.removeLast(bytes.count - size)
        let argc = Int(UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24))
        guard argc > 0, argc < 128 else { return nil }
        var index = 4
        while index < bytes.count && bytes[index] != 0 { index += 1 }
        while index < bytes.count && bytes[index] == 0 { index += 1 }
        var args: [String] = []
        while args.count < argc && index < bytes.count {
            let start = index
            while index < bytes.count && bytes[index] != 0 { index += 1 }
            if index > start, let text = String(bytes: bytes[start..<index], encoding: .utf8), !text.isEmpty {
                args.append(text)
            }
            index += 1
        }
        return args.joined(separator: " ")
    }
}
#endif
