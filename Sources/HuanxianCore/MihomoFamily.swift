import Foundation

public struct MihomoEndpoint: Equatable {
    public var clientID: String
    public var label: String
    public var bundleID: String
    public var pid: Int
    public var running: Bool
    public var mixedPort: Int
    public var controllerPort: Int
    public var controllerSocket: String
    public var secret: String
    public var tun: Bool
    public var note: String
    /// Per-node mixed listeners. Empty when the controller can list real nodes.
    public var nodePorts: [Int]

    public init(
        clientID: String,
        label: String,
        bundleID: String,
        pid: Int,
        running: Bool,
        mixedPort: Int,
        controllerPort: Int,
        controllerSocket: String,
        secret: String,
        tun: Bool,
        note: String,
        nodePorts: [Int] = []
    ) {
        self.clientID = clientID
        self.label = label
        self.bundleID = bundleID
        self.pid = pid
        self.running = running
        self.mixedPort = mixedPort
        self.controllerPort = controllerPort
        self.controllerSocket = controllerSocket
        self.secret = secret
        self.tun = tun
        self.note = note
        self.nodePorts = nodePorts
    }
}

public struct PortRole: Equatable {
    public var unauthorized: Bool
    public var proxyAlive: Bool

    public init(unauthorized: Bool, proxyAlive: Bool) {
        self.unauthorized = unauthorized
        self.proxyAlive = proxyAlive
    }
}

public protocol PortClassifying: AnyObject {
    func classify(ports: [Int]) -> [Int: PortRole]
}

public enum ListenerLayout {
    /// The controller is the port whose `/version` says Unauthorized. The main port is the one outside a consecutive run of listeners (SwiftGate's stable 7898). The run itself is one mixed listener per node.
    public static func split(listening: [Int], probes: [Int: PortRole], preferredMixed: Int, knownController: Int) -> (controller: Int, mixed: Int, nodes: [Int]) {
        let unique = Array(Set(listening)).sorted()
        let controller = knownController > 0 ? knownController : (unique.filter { probes[$0]?.unauthorized == true }.min() ?? 0)
        let rest = unique.filter { $0 != controller }
        let high = rest.filter { $0 >= 20_000 }
        let low = rest.filter { $0 < 20_000 }
        if high.count >= 3, let stable = low.sorted().first {
            let mixed = preferredMixed > 0 && low.contains(preferredMixed) ? preferredMixed : stable
            let nodes = high.filter { probes[$0]?.proxyAlive != false }.sorted()
            return (controller, mixed, nodes)
        }
        let cluster = longestRun(rest)
        let mixed: Int
        if preferredMixed > 0 && preferredMixed != controller && (rest.isEmpty || rest.contains(preferredMixed)) {
            mixed = preferredMixed
        } else {
            mixed = rest.filter { !cluster.contains($0) }.sorted().first ?? 0
        }
        let nodes = cluster.filter { $0 != mixed && probes[$0]?.proxyAlive != false }.sorted()
        return (controller, mixed, nodes)
    }

    public static func isController(status: Int, body: String) -> Bool {
        if status == 401 || status == 403 { return true }
        if body.localizedCaseInsensitiveContains("Unauthorized") { return true }
        return false
    }

    private static func longestRun(_ ports: [Int]) -> [Int] {
        let sorted = Array(Set(ports)).sorted()
        var best: [Int] = []
        var current: [Int] = []
        for port in sorted {
            if let last = current.last, port - last <= 1 {
                current.append(port)
            } else {
                if current.count > best.count { best = current }
                current = [port]
            }
        }
        if current.count > best.count { best = current }
        return best.count >= 3 ? best : []
    }
}

public struct SuggestedClient: Equatable {
    public var id: String
    public var label: String
    public var bundleID: String
    public var appPath: String

    public init(id: String, label: String, bundleID: String, appPath: String) {
        self.id = id
        self.label = label
        self.bundleID = bundleID
        self.appPath = appPath
    }
}

public enum MihomoFamily {
    public static func bundleID(for clientID: String) -> String {
        switch clientID {
        case "swiftgate": return "com.shuttle.client.cf76889727b634760a737adfa09f9366e"
        case "jilianyun": return "com.jilianyun"
        case "clashverge": return "io.github.clash-verge-rev.clash-verge-rev"
        default: return ""
        }
    }

    /// Installed apps that are not already in the line list. Nothing here is enabled automatically.
    public static func suggestions(appPaths: [String], existingIDs: [String]) -> [SuggestedClient] {
        let catalog: [(String, String, String, String)] = [
            ("swiftgate", "SwiftGate", bundleID(for: "swiftgate"), "SwiftGate.app"),
            ("clashverge", "Clash Verge", bundleID(for: "clashverge"), "Clash Verge.app"),
            ("jilianyun", "极连云", bundleID(for: "jilianyun"), "极连云.app"),
        ]
        return catalog.compactMap { id, label, bundle, suffix in
            guard !existingIDs.contains(id) else { return nil }
            guard let path = appPaths.first(where: { $0.contains(suffix) }) else { return nil }
            return SuggestedClient(id: id, label: label, bundleID: bundle, appPath: path)
        }
    }

    /// Ports whose role is not already fixed by argv or config. A long extra run is the per-node listener fallback.
    public static func portsToClassify(records: [ProcessRecord], tcp: [PortListener], configs: [String: String]) -> [Int] {
        var needed: [Int] = []
        for record in records {
            guard identity(record) != nil else { continue }
            let launch = parseLaunch(record.command)
            let fields = configText(launch: launch, configs: configs).flatMap { MihomoConfigText.runtimeFields(in: $0) } ?? MihomoConfigText.Runtime()
            let knownController = port(from: firstNonEmpty(launch.extCtl, fields.controller))
            let preferred = fields.mixedPort > 0 ? fields.mixedPort : fields.httpPort
            let listening = tcp.filter { $0.pid == record.pid && $0.port > 0 }.map(\.port)
            let known = Set([knownController, preferred, fields.socksPort].filter { $0 > 0 })
            let extras = listening.filter { !known.contains($0) }
            if knownController == 0 || preferred == 0 || extras.count >= 3 {
                needed.append(contentsOf: listening)
            }
        }
        return Array(Set(needed)).sorted()
    }

    public static func discover(
        records: [ProcessRecord],
        tcp: [PortListener],
        unix: [SocketListener],
        configs: [String: String],
        probes: [Int: PortRole] = [:]
    ) -> [MihomoEndpoint] {
        var found: [MihomoEndpoint] = []
        for group in groups(records) {
            let kind = group.kind
            let pids = ownedPids(root: group.records, all: records, clientID: kind.id)
            let primary = group.records.max { listenCount($0, tcp: tcp) < listenCount($1, tcp: tcp) } ?? group.records[0]
            let launch = parseLaunch(primary.command)
            let configText = configText(launch: launch, configs: configs)
            let fields = configText.flatMap { MihomoConfigText.runtimeFields(in: $0) } ?? MihomoConfigText.Runtime()
            let secret = firstNonEmpty(launch.secret, fields.secret)
            let controller = firstNonEmpty(launch.extCtl, fields.controller)
            let socket = firstNonEmpty(launch.extUnix, fields.controllerUnix)
            let knownController = port(from: controller)
            let listenPorts = tcp.filter { pids.contains($0.pid) && $0.port > 0 }.map(\.port)
            let preferred = fields.mixedPort > 0 ? fields.mixedPort : fields.httpPort
            let layout = ListenerLayout.split(listening: listenPorts, probes: probes, preferredMixed: preferred, knownController: knownController)
            let sockets = unix.filter { pids.contains($0.pid) }.map(\.path)
            let socketPath = socket.isEmpty ? (sockets.first ?? "") : socket
            let controllerPort = layout.controller
            let mixed = layout.mixed
            var note = ""
            if mixed == 0 && socketPath.isEmpty && listenPorts.isEmpty {
                note = "客户端未连接"
            } else if controllerPort == 0 && socketPath.isEmpty {
                note = "没有控制器，按整个客户端检测"
            } else if secret.isEmpty && probes[controllerPort]?.unauthorized == true {
                note = kind.id == "swiftgate" ? "控制接口需要密钥，SwiftGate 不公开" : "控制接口需要密钥"
            }
            found.append(MihomoEndpoint(
                clientID: kind.id,
                label: kind.label,
                bundleID: kind.bundle,
                pid: primary.pid,
                running: true,
                mixedPort: mixed,
                controllerPort: controllerPort,
                controllerSocket: socketPath,
                secret: secret,
                tun: fields.tun,
                note: note,
                nodePorts: layout.nodes
            ))
        }
        return found
    }

    private struct Group {
        var kind: (id: String, label: String, bundle: String)
        var records: [ProcessRecord]
    }

    /// Records with the same client are one endpoint. A parent app with no sockets must not hide its core child.
    private static func groups(_ records: [ProcessRecord]) -> [Group] {
        var order: [String] = []
        var grouped: [String: Group] = [:]
        for record in records {
            guard let kind = identity(record) else { continue }
            if grouped[kind.id] == nil {
                order.append(kind.id)
                grouped[kind.id] = Group(kind: kind, records: [record])
            } else {
                grouped[kind.id]?.records.append(record)
            }
        }
        return order.compactMap { grouped[$0] }
    }

    /// Include child processes that are not already claimed by another client.
    private static func ownedPids(root: [ProcessRecord], all: [ProcessRecord], clientID: String) -> Set<Int> {
        var pids = Set(root.map(\.pid).filter { $0 > 0 })
        var changed = true
        while changed {
            changed = false
            for record in all where record.pid > 0 && record.ppid > 0 && pids.contains(record.ppid) && !pids.contains(record.pid) {
                if let other = identity(record), other.id != clientID { continue }
                pids.insert(record.pid)
                changed = true
            }
        }
        return pids
    }

    private static func listenCount(_ record: ProcessRecord, tcp: [PortListener]) -> Int {
        tcp.filter { $0.pid == record.pid && $0.port > 0 }.count
    }

    public static func parseLaunch(_ command: String) -> (dir: String, file: String, extCtl: String, extUnix: String, secret: String) {
        let parts = split(command)
        var dir = ""
        var file = ""
        var extCtl = ""
        var extUnix = ""
        var secret = ""
        var index = 0
        func take(_ flag: String) -> String? {
            if parts[index] == flag, index + 1 < parts.count {
                index += 1
                return parts[index]
            }
            if parts[index].hasPrefix(flag + "=") {
                return String(parts[index].dropFirst(flag.count + 1))
            }
            return nil
        }
        while index < parts.count {
            if let value = take("-d") ?? take("--dir") ?? take("--directory") {
                dir = value
            } else if let value = take("-f") ?? take("--config") {
                file = value
            } else if let value = take("-ext-ctl") ?? take("--ext-ctl") {
                extCtl = value
            } else if let value = take("-ext-ctl-unix") ?? take("--ext-ctl-unix") {
                extUnix = value
            } else if let value = take("-secret") ?? take("--secret") {
                secret = value
            }
            index += 1
        }
        return (dir, file, extCtl, extUnix, secret)
    }

    private static func identity(_ record: ProcessRecord) -> (id: String, label: String, bundle: String)? {
        let blob = record.name + " " + record.command
        let lower = blob.lowercased()
        if blob.contains("SwiftGate.app") || blob.contains("ShuttleClient") || blob.contains("com.shuttle.client") || record.name == "core" && blob.contains("SwiftGate.app") {
            return ("swiftgate", "SwiftGate", bundleID(for: "swiftgate"))
        }
        if record.name == "jilianyunCore" || blob.contains("极连云.app") || lower.contains("jilianyuncore") {
            return ("jilianyun", "极连云", bundleID(for: "jilianyun"))
        }
        if lower.contains("verge-mihomo") || blob.contains("Clash Verge.app") || lower.contains("clash-verge") {
            return ("clashverge", "Clash Verge", bundleID(for: "clashverge"))
        }
        if record.name == "mihomo" || (record.name == "clash" && !lower.contains("verge")) {
            return ("clash", "mihomo", "")
        }
        return nil
    }

    private static func configText(launch: (dir: String, file: String, extCtl: String, extUnix: String, secret: String), configs: [String: String]) -> String? {
        if !launch.file.isEmpty, launch.file != "-", let text = configs[launch.file] { return text }
        if !launch.dir.isEmpty {
            if let text = configs[launch.dir + "/config.yaml"] { return text }
            if let text = configs[launch.dir + "/config.yml"] { return text }
        }
        return nil
    }

    private static func port(from controller: String) -> Int {
        guard !controller.isEmpty else { return 0 }
        let text = controller.split(separator: ":").last.map(String.init) ?? ""
        return Int(text) ?? 0
    }

    private static func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty } ?? ""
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

extension MihomoConfigText {
    public struct Runtime: Equatable {
        public var mixedPort: Int
        public var httpPort: Int
        public var socksPort: Int
        public var controller: String
        public var controllerUnix: String
        public var secret: String
        public var tun: Bool

        public init(mixedPort: Int = 0, httpPort: Int = 0, socksPort: Int = 0, controller: String = "", controllerUnix: String = "", secret: String = "", tun: Bool = false) {
            self.mixedPort = mixedPort
            self.httpPort = httpPort
            self.socksPort = socksPort
            self.controller = controller
            self.controllerUnix = controllerUnix
            self.secret = secret
            self.tun = tun
        }
    }

    /// Top-level mihomo keys only. A single encrypted line returns nil so it is not parsed as a secret.
    public static func runtimeFields(in text: String) -> Runtime? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains("\n"), trimmed.count > 80,
           !trimmed.contains("mixed-port"), !trimmed.contains("external-controller"), !trimmed.contains("secret:") {
            return nil
        }
        var runtime = Runtime()
        var inTun = false
        var tunIndent = 0
        var sawKey = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.isEmpty || trimmedLine.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            if inTun && indent <= tunIndent { inTun = false }
            if indent != 0 && !inTun { continue }
            if indent == 0 && trimmedLine == "tun:" {
                inTun = true
                tunIndent = indent
                sawKey = true
                continue
            }
            if inTun && trimmedLine.hasPrefix("enable:") {
                runtime.tun = scalar(String(trimmedLine.dropFirst("enable:".count))) == "true"
                continue
            }
            guard indent == 0 else { continue }
            if trimmedLine.hasPrefix("mixed-port:") {
                runtime.mixedPort = Int(scalar(String(trimmedLine.dropFirst("mixed-port:".count)))) ?? 0
                sawKey = true
            } else if trimmedLine.hasPrefix("port:") {
                runtime.httpPort = Int(scalar(String(trimmedLine.dropFirst("port:".count)))) ?? 0
                sawKey = true
            } else if trimmedLine.hasPrefix("socks-port:") {
                runtime.socksPort = Int(scalar(String(trimmedLine.dropFirst("socks-port:".count)))) ?? 0
                sawKey = true
            } else if trimmedLine.hasPrefix("external-controller-unix:") {
                runtime.controllerUnix = scalar(String(trimmedLine.dropFirst("external-controller-unix:".count)))
                sawKey = true
            } else if trimmedLine.hasPrefix("external-controller:") {
                runtime.controller = scalar(String(trimmedLine.dropFirst("external-controller:".count)))
                sawKey = true
            } else if trimmedLine.hasPrefix("secret:") {
                runtime.secret = scalar(String(trimmedLine.dropFirst("secret:".count)))
                sawKey = true
            }
        }
        return sawKey ? runtime : nil
    }

    private static func scalar(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if let comment = value.firstIndex(of: "#"), !value.hasPrefix("\""), !value.hasPrefix("'") {
            value = String(value[..<comment]).trimmingCharacters(in: .whitespaces)
        }
        if value.hasPrefix("\"") || value.hasPrefix("'") {
            let quote = value.removeFirst()
            if let end = value.firstIndex(of: quote) { value = String(value[..<end]) }
        }
        return value
    }
}
