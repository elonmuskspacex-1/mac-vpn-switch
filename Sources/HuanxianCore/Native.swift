import Foundation

public struct PortListener: Equatable {
    public var port: Int
    public var process: String

    public init(port: Int, process: String) {
        self.port = port
        self.process = process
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
        tunAddresses: [String] = []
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

    public init(apiUp: Bool, selectors: Int, nodes: Int, alive: Int, providerNote: String, delayMissing: Bool) {
        self.apiUp = apiUp
        self.selectors = selectors
        self.nodes = nodes
        self.alive = alive
        self.providerNote = providerNote
        self.delayMissing = delayMissing
    }

    public static let unavailable = ClashPicture(apiUp: false, selectors: 0, nodes: 0, alive: 0, providerNote: "", delayMissing: false)
}

public enum ClashJSON {
    private static let metaTypes: Set<String> = ["Selector", "URLTest", "Fallback", "LoadBalance", "Compatible", "Pass", "Direct", "Reject", "RejectDrop"]

    public static func picture(proxiesJSON: String, providersJSON: String, delayStatus: Int) -> ClashPicture {
        var selectors = 0
        var nodes = 0
        var alive = 0
        if let data = proxiesJSON.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let proxies = root["proxies"] as? [String: Any] {
            for (_, value) in proxies {
                guard let info = value as? [String: Any] else { continue }
                let type = info["type"] as? String ?? ""
                if type == "Selector" || type == "URLTest" || type == "Fallback" { selectors += 1 }
                if !metaTypes.contains(type) && !type.isEmpty {
                    nodes += 1
                    if info["alive"] as? Bool == true { alive += 1 }
                }
            }
        }
        var note = ""
        if providersJSON.contains("EOF") { note = "EOF" }
        return ClashPicture(
            apiUp: !proxiesJSON.isEmpty,
            selectors: selectors,
            nodes: nodes,
            alive: alive,
            providerNote: note,
            delayMissing: delayStatus == 404
        )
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

    private static func value(_ key: String, _ text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = String(line)
            let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == key { return parts[1] }
        }
        return ""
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
            if !found.contains(where: { $0.port == port }) {
                found.append(PortListener(port: port, process: name))
            }
        }
        return found
    }
}

public enum NativeLogic {
    public static func observe(clients: [ClientSpec], system: SystemView, clash: ClashPicture?) -> [LineObservation] {
        let overlap = fakeIPOverlap(system)
        return clients.map { client in
            let owner = system.listener(port: client.proxyPort)
            let processUp = processRunning(client, system)
            let current = isCurrent(client, system)
            var notes: [String] = []
            if let owner, !expectedOwner(client, owner) {
                notes.append("端口 \(client.proxyPort) 被 \(owner) 占用")
            }
            if processUp && owner == nil {
                notes.append("客户端未连接")
            }
            if client.id == "clash", let clash {
                notes.append(clashDetail(portOpen: owner != nil, picture: clash))
            }
            if overlap, client.id == "shadowrocket" || client.id == "clash" {
                notes.append("小火箭 TUN 198.18.0.1/24 与 mihomo fake-ip 198.18.0.1/16 重叠")
            }
            let running = owner != nil || (client.id == "shadowrocket" && tunActive(system))
            let detail = notes.filter { !$0.isEmpty }.joined(separator: "。")
            return LineObservation(
                id: client.id,
                running: running,
                isCurrent: current,
                healthy: current ? (detail.contains("没有可用节点") ? false : true) : nil,
                proxy: current ? "127.0.0.1:\(client.proxyPort)" : "",
                ok: true,
                exitCode: 0,
                output: detail,
                error: detail.isEmpty ? nil : detail
            )
        }
    }

    public static func clashDetail(portOpen: Bool, picture: ClashPicture) -> String {
        guard picture.apiUp else {
            return portOpen ? "端口已开，但 9090 控制器没有响应" : ""
        }
        if picture.nodes == 0 || picture.alive == 0 {
            let why = picture.providerNote.isEmpty ? "订阅里没有可用节点" : "订阅刷新失败（\(picture.providerNote)）"
            var text = portOpen ? "端口已开，但没有可用节点。\(why)" : why
            if picture.delayMissing { text += "。delay 接口返回 404，改用端口和订阅状态判断" }
            return text
        }
        if picture.delayMissing { return "delay 接口返回 404，改用端口和订阅状态判断" }
        return ""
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
            return client.id == "shadowrocket" && tunActive(system) && !otherProxy(system, except: client.proxyPort)
        }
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
        case "shadowrocket": return ["shadowrocket"]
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

    public init(failures: Int = 0, paused: Bool = false, reason: String = "", nextProbeAt: Date? = nil) {
        self.failures = failures
        self.paused = paused
        self.reason = reason
        self.nextProbeAt = nextProbeAt
    }

    public var banner: String {
        paused ? "已暂停（\(failures) 次失败）\(reason.isEmpty ? "" : "：\(reason)")" : ""
    }
}

public enum PausePolicy {
    public static let strike = 3
    public static let cap: TimeInterval = 30 * 60

    public static func record(failed: Bool, reason: String, state: LinePause, now: Date) -> LinePause {
        if !failed {
            return LinePause()
        }
        let count = state.failures + 1
        let paused = count >= strike
        let step = min(cap, 300.0 * pow(2.0, Double(max(0, count - strike))))
        return LinePause(
            failures: count,
            paused: paused,
            reason: reason,
            nextProbeAt: paused ? now.addingTimeInterval(step) : nil
        )
    }

    public static func shouldProbe(state: LinePause, now: Date, force: Bool) -> Bool {
        if force || !state.paused { return true }
        guard let next = state.nextProbeAt else { return true }
        return now >= next
    }
}

public protocol NativeControlling: AnyObject {
    func readSystem() -> SystemView
    func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult
    func openApplication(_ name: String) -> CtlResult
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
}

#if canImport(Darwin)
public final class DarwinNativeControl: NativeControlling {
    public var forbidSwitch: Bool
    public init(env: [String: String]? = nil) {
        let env = env ?? ProcessInfo.processInfo.environment
        forbidSwitch = env["HUANXIAN_FORBID_SWITCH"] == "1"
    }

    public func readSystem() -> SystemView {
        let service = NetworksetupText.services(from: run(["-listallnetworkservices"])).first ?? "Wi-Fi"
        let web = run(["-getwebproxy", service])
        let secure = run(["-getsecurewebproxy", service])
        let socks = run(["-getsocksfirewallproxy", service])
        let lsof = runProgram("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"])
        return SystemView(
            httpEnabled: NetworksetupText.enabled(from: web),
            httpHost: NetworksetupText.server(from: web),
            httpPort: NetworksetupText.port(from: web),
            httpsEnabled: NetworksetupText.enabled(from: secure),
            httpsHost: NetworksetupText.server(from: secure),
            httpsPort: NetworksetupText.port(from: secure),
            socksEnabled: NetworksetupText.enabled(from: socks),
            socksHost: NetworksetupText.server(from: socks),
            socksPort: NetworksetupText.port(from: socks),
            listeners: LsofText.listeners(from: lsof)
        )
    }

    public func setProxy(port: Int, kind: ProxyProtocol) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        let service = NetworksetupText.services(from: run(["-listallnetworkservices"])).first ?? "Wi-Fi"
        var text = ""
        switch kind {
        case .http:
            text += run(["-setwebproxy", service, "127.0.0.1", String(port)])
            text += run(["-setsecurewebproxy", service, "127.0.0.1", String(port)])
            text += run(["-setwebproxystate", service, "on"])
            text += run(["-setsecurewebproxystate", service, "on"])
        case .socks:
            text += run(["-setsocksfirewallproxy", service, "127.0.0.1", String(port)])
            text += run(["-setsocksfirewallproxystate", service, "on"])
        }
        if text.lowercased().contains("permission") || text.lowercased().contains("not permitted") {
            return CtlResult(code: 1, stdout: "", stderr: "设置系统代理需要当前用户权限。系统设置里允许后再试。\n\(text)")
        }
        return CtlResult(code: 0, stdout: "proxy 127.0.0.1:\(port)\n", stderr: text)
    }

    public func openApplication(_ name: String) -> CtlResult {
        let output = runProgram("/usr/bin/open", ["-a", name])
        return CtlResult(code: 0, stdout: output, stderr: "")
    }

    private func run(_ args: [String]) -> String {
        runProgram("/usr/sbin/networksetup", args)
    }

    private func runProgram(_ path: String, _ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return "" }
        process.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
#endif
