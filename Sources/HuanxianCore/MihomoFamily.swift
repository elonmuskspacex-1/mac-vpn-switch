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
        note: String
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

    public static func discover(
        records: [ProcessRecord],
        tcp: [PortListener],
        unix: [SocketListener],
        configs: [String: String]
    ) -> [MihomoEndpoint] {
        var found: [MihomoEndpoint] = []
        var seen: Set<String> = []
        for record in records {
            guard let kind = identity(record), !seen.contains(kind.id) else { continue }
            seen.insert(kind.id)
            let launch = parseLaunch(record.command)
            let configText = configText(launch: launch, configs: configs)
            let fields = configText.flatMap { MihomoConfigText.runtimeFields(in: $0) } ?? MihomoConfigText.Runtime()
            let secret = firstNonEmpty(launch.secret, fields.secret)
            let controller = firstNonEmpty(launch.extCtl, fields.controller)
            let socket = firstNonEmpty(launch.extUnix, fields.controllerUnix)
            let controllerPort = port(from: controller)
            let listenPorts = tcp.filter { $0.pid == record.pid && $0.port > 0 }.map(\.port)
            let sockets = unix.filter { $0.pid == record.pid }.map(\.path)
            let mixed = chooseMixed(config: fields.mixedPort, http: fields.httpPort, listening: listenPorts, controller: controllerPort)
            let socketPath = socket.isEmpty ? (sockets.first ?? "") : socket
            var note = ""
            if mixed == 0 && socketPath.isEmpty && listenPorts.isEmpty {
                note = "客户端未连接"
            } else if controllerPort == 0 && socketPath.isEmpty {
                note = "没有控制器，按整个客户端检测"
            }
            found.append(MihomoEndpoint(
                clientID: kind.id,
                label: kind.label,
                bundleID: kind.bundle,
                pid: record.pid,
                running: true,
                mixedPort: mixed,
                controllerPort: controllerPort,
                controllerSocket: socketPath,
                secret: secret,
                tun: fields.tun,
                note: note
            ))
        }
        return found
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
        if blob.contains("SwiftGate.app") || blob.contains("ShuttleClient") || record.name == "core" && blob.contains("SwiftGate.app") {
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
        if !launch.file.isEmpty, let text = configs[launch.file] { return text }
        if !launch.dir.isEmpty {
            if let text = configs[launch.dir + "/config.yaml"] { return text }
            if let text = configs[launch.dir + "/config.yml"] { return text }
        }
        return nil
    }

    private static func chooseMixed(config: Int, http: Int, listening: [Int], controller: Int) -> Int {
        if config > 0 && (listening.isEmpty || listening.contains(config)) { return config }
        if http > 0 && (listening.isEmpty || listening.contains(http)) { return http }
        let candidates = listening.filter { $0 != controller }
        return candidates.sorted().first ?? 0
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
