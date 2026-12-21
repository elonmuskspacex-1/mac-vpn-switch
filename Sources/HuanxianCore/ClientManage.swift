import Foundation

/// Which configured app a process belongs to. Shared or ambiguous processes are not ours.
public enum ClientManage {
    public static func owns(record: ProcessRecord, clientID: String) -> Bool {
        let command = record.command
        let name = record.name
        let lower = command.lowercased()
        switch clientID {
        case "shadowrocket":
            return command.contains("Shadowrocket.app") && !command.contains("MacPacket")
        case "clash":
            if lower.contains("verge") || lower.contains("swiftgate.app") || lower.contains("jilianyun") || command.contains("极连云") {
                return false
            }
            if name == "core" || lower.contains("/core") { return false }
            return name == "mihomo" || (lower.contains("/mihomo") && !lower.contains("verge-mihomo"))
        case "jilianyun":
            return command.contains("极连云.app") || command.contains("jilianyunCore") || name == "jilianyunCore"
        case "swiftgate":
            return command.contains("SwiftGate.app") || command.contains("com.shuttle.client")
        default:
            return false
        }
    }

    public struct Presence: Equatable {
        public var appRunning: Bool
        public var tunnelLeft: Bool
        public var text: String
    }

    /// Window close or a missing main process is not the same as the tunnel being gone.
    public static func presence(clientID: String, system: SystemView) -> Presence {
        let records = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        let app = records.contains { owns(record: $0, clientID: clientID) }
        let tunnel = tunnelLeft(clientID: clientID, system: system, appRunning: app)
        if !supported(clientID) {
            return Presence(appRunning: false, tunnelLeft: false, text: "这条线路没有明确的应用身份，换线不管理它")
        }
        if app && tunnel {
            return Presence(appRunning: true, tunnelLeft: true, text: "运行中，隧道也在")
        }
        if app {
            return Presence(appRunning: true, tunnelLeft: false, text: "运行中")
        }
        if tunnel {
            return Presence(appRunning: false, tunnelLeft: true, text: "主进程已退出，隧道或网络扩展仍在")
        }
        return Presence(appRunning: false, tunnelLeft: false, text: "未运行")
    }

    public static func supported(_ clientID: String) -> Bool {
        ["shadowrocket", "clash", "jilianyun", "swiftgate"].contains(clientID)
    }

    /// Empty string means this client can be launched. mihomo has no app to open.
    public static func launchRefusal(_ clientID: String) -> String? {
        switch clientID {
        case "shadowrocket", "jilianyun", "swiftgate":
            return nil
        case "clash":
            return "独立 mihomo 没有标准的启动入口，请自己启动。换线不会按进程名去结束其它 mihomo。"
        default:
            return "这条线路没有明确的应用身份，换线不会启动它。"
        }
    }

    public static func quitRefusal(clientID: String, system: SystemView) -> String? {
        if let launch = launchRefusal(clientID), clientID != "clash" { return launch }
        let records = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        let matched = records.filter { owns(record: $0, clientID: clientID) }
        if clientID == "clash" {
            if matched.isEmpty { return "没有找到命令行明确属于本机 mihomo 的进程，没有退出。" }
            if matched.count > 1 { return "匹配到多个 mihomo 进程，为避免误杀，没有退出。" }
            return nil
        }
        if matched.isEmpty && !presence(clientID: clientID, system: system).tunnelLeft {
            return "没有在运行"
        }
        return nil
    }

    /// Other configured apps that are actually running and uniquely identified. Shared kernels are omitted.
    public static func othersRunning(selected: String, configured: [String], system: SystemView) -> [String] {
        configured.filter { id in
            id != selected && supported(id) && presence(clientID: id, system: system).appRunning && quitRefusal(clientID: id, system: system) == nil
        }
    }

    public static func pids(clientID: String, system: SystemView) -> [Int] {
        let records = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        return records.filter { owns(record: $0, clientID: clientID) }.map(\.pid).filter { $0 > 0 }
    }

    private static func tunnelLeft(clientID: String, system: SystemView, appRunning: Bool) -> Bool {
        if appRunning { return false }
        switch clientID {
        case "shadowrocket":
            let packet = system.processes.contains { $0.contains("MacPacket") }
                || system.records.contains { $0.command.contains("MacPacketTunnel") || $0.name.contains("MacPacket") }
            let route = system.defaultInterface.lowercased().hasPrefix("utun")
                && system.tunAddresses.contains { $0.hasPrefix("198.18.") }
            return packet || route
        case "jilianyun":
            return system.records.contains { $0.command.contains("jilianyunCore") || $0.name == "jilianyunCore" }
        case "swiftgate":
            return system.records.contains { $0.command.contains("SwiftGate.app") }
        case "clash":
            return false
        default:
            return false
        }
    }
}

public protocol AppControlling: AnyObject {
    func launch(clientID: String) -> CtlResult
    /// Graceful quit only. `pids` is the single mihomo process when there is no app to tell to quit. Never a force kill.
    func requestQuit(clientID: String, pids: [Int]) -> CtlResult
}

public struct ProxyBackup: Equatable {
    public var httpOn: Bool
    public var httpHost: String
    public var httpPort: Int
    public var httpsOn: Bool
    public var httpsHost: String
    public var httpsPort: Int
    public var socksOn: Bool
    public var socksHost: String
    public var socksPort: Int
    public var pacOn: Bool
    public var pacURL: String

    public init(httpOn: Bool = false, httpHost: String = "", httpPort: Int = 0, httpsOn: Bool = false, httpsHost: String = "", httpsPort: Int = 0, socksOn: Bool = false, socksHost: String = "", socksPort: Int = 0, pacOn: Bool = false, pacURL: String = "") {
        self.httpOn = httpOn
        self.httpHost = httpHost
        self.httpPort = httpPort
        self.httpsOn = httpsOn
        self.httpsHost = httpsHost
        self.httpsPort = httpsPort
        self.socksOn = socksOn
        self.socksHost = socksHost
        self.socksPort = socksPort
        self.pacOn = pacOn
        self.pacURL = pacURL
    }

    public init(system: SystemView, pacOn: Bool = false, pacURL: String = "") {
        self.init(
            httpOn: system.httpEnabled,
            httpHost: system.httpHost,
            httpPort: system.httpPort,
            httpsOn: system.httpsEnabled,
            httpsHost: system.httpsHost,
            httpsPort: system.httpsPort,
            socksOn: system.socksEnabled,
            socksHost: system.socksHost,
            socksPort: system.socksPort,
            pacOn: pacOn,
            pacURL: pacURL
        )
    }
}

public enum ProxyPlan {
    /// Turn on only the selected protocol. The other one, and PAC, are turned off. PAC can be restored from the backup.
    public static func applyCommands(service: String, port: Int, kind: ProxyProtocol) -> [[String]] {
        let portText = String(port)
        switch kind {
        case .http:
            return [
                ["-setwebproxy", service, "127.0.0.1", portText],
                ["-setsecurewebproxy", service, "127.0.0.1", portText],
                ["-setwebproxystate", service, "on"],
                ["-setsecurewebproxystate", service, "on"],
                ["-setsocksfirewallproxystate", service, "off"],
                ["-setautoproxystate", service, "off"],
            ]
        case .socks:
            return [
                ["-setsocksfirewallproxy", service, "127.0.0.1", portText],
                ["-setsocksfirewallproxystate", service, "on"],
                ["-setwebproxystate", service, "off"],
                ["-setsecurewebproxystate", service, "off"],
                ["-setautoproxystate", service, "off"],
            ]
        }
    }

    public static func restoreCommands(service: String, saved: ProxyBackup) -> [[String]] {
        var commands: [[String]] = []
        if saved.httpOn {
            commands.append(["-setwebproxy", service, saved.httpHost, String(saved.httpPort)])
            commands.append(["-setwebproxystate", service, "on"])
        } else {
            commands.append(["-setwebproxystate", service, "off"])
        }
        if saved.httpsOn {
            commands.append(["-setsecurewebproxy", service, saved.httpsHost, String(saved.httpsPort)])
            commands.append(["-setsecurewebproxystate", service, "on"])
        } else {
            commands.append(["-setsecurewebproxystate", service, "off"])
        }
        if saved.socksOn {
            commands.append(["-setsocksfirewallproxy", service, saved.socksHost, String(saved.socksPort)])
            commands.append(["-setsocksfirewallproxystate", service, "on"])
        } else {
            commands.append(["-setsocksfirewallproxystate", service, "off"])
        }
        if saved.pacOn, !saved.pacURL.isEmpty {
            commands.append(["-setautoproxyurl", service, saved.pacURL])
            commands.append(["-setautoproxystate", service, "on"])
        } else {
            commands.append(["-setautoproxystate", service, "off"])
        }
        return commands
    }

    public static func matches(system: SystemView, port: Int, kind: ProxyProtocol) -> Bool {
        let loopback = ["127.0.0.1", "localhost", "::1"]
        switch kind {
        case .http:
            let web = system.httpEnabled && loopback.contains(system.httpHost) && system.httpPort == port
            let secure = system.httpsEnabled && loopback.contains(system.httpsHost) && system.httpsPort == port
            return web && secure && !system.socksEnabled
        case .socks:
            let socks = system.socksEnabled && loopback.contains(system.socksHost) && system.socksPort == port
            return socks && !system.httpEnabled && !system.httpsEnabled
        }
    }
}

public enum SwitchCheck {
    public enum Verdict: Equatable {
        case success
        case partial(String)
        case failed(String)
    }

    /// `setProxy` exiting 0 is not enough. A live system proxy that is still the old port is a failure.
    /// An empty proxy snapshot means this caller did not model readback, so the exit code stands.
    public static func judge(port: Int, kind: ProxyProtocol, code: Int32, stderr: String, system: SystemView, exclusiveNote: String) -> Verdict {
        if code != 0 {
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(detail.isEmpty ? "切换没有完成（退出码 \(code)）。" : detail)
        }
        let sawProxy = system.httpEnabled || system.httpsEnabled || system.socksEnabled
        if sawProxy && !ProxyPlan.matches(system: system, port: port, kind: kind) {
            let now = StatusText.systemProxy(system)
            if now.isEmpty {
                return .failed("系统代理未开启（空），不是 127.0.0.1:\(port)。没有把它当成切换成功。")
            }
            return .failed("系统代理读回是 \(now)，不是 127.0.0.1:\(port)。没有把它当成切换成功。")
        }
        if !exclusiveNote.isEmpty {
            return .partial(exclusiveNote)
        }
        return .success
    }
}

public enum StatusText {
    /// The string the menu, main window, and API all show. Empty proxy means we could not name a live endpoint.
    public static func menu(activeLabel: String, proxy: String) -> String {
        if proxy.isEmpty { return "当前 \(activeLabel)" }
        return "当前 \(activeLabel)  \(proxy)"
    }

    public static func systemProxy(_ system: SystemView) -> String {
        let loopback = ["127.0.0.1", "localhost", "::1"]
        if system.httpEnabled, loopback.contains(system.httpHost), system.httpPort > 0 {
            return "127.0.0.1:\(system.httpPort)"
        }
        if system.httpsEnabled, loopback.contains(system.httpsHost), system.httpsPort > 0 {
            return "127.0.0.1:\(system.httpsPort)"
        }
        if system.socksEnabled, loopback.contains(system.socksHost), system.socksPort > 0 {
            return "127.0.0.1:\(system.socksPort)"
        }
        return ""
    }
}

public enum ScutilProxyText {
    /// `scutil --proxy` is the live system proxy. networksetup on the wrong service must not override it.
    public static func read(_ text: String) -> SystemView? {
        guard text.contains("HTTPEnable") || text.contains("HTTPSEnable") || text.contains("SOCKSEnable") else { return nil }
        func flag(_ key: String) -> Bool {
            guard let value = raw(key, text) else { return false }
            return value == "1" || value.lowercased() == "yes"
        }
        func number(_ key: String) -> Int { Int(raw(key, text) ?? "") ?? 0 }
        func host(_ key: String) -> String { raw(key, text) ?? "" }
        return SystemView(
            httpEnabled: flag("HTTPEnable"),
            httpHost: host("HTTPProxy"),
            httpPort: number("HTTPPort"),
            httpsEnabled: flag("HTTPSEnable"),
            httpsHost: host("HTTPSProxy"),
            httpsPort: number("HTTPSPort"),
            socksEnabled: flag("SOCKSEnable"),
            socksHost: host("SOCKSProxy"),
            socksPort: number("SOCKSPort")
        )
    }

    private static func raw(_ key: String, _ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == key { return parts[1] }
        }
        return nil
    }
}

public enum ProxyDisplay {
    public struct Status: Equatable {
        public var label: String
        public var proxy: String
        public var note: String
        public var consistent: Bool
    }

    /// Prefer what the system proxy is actually doing. A remembered line is only a label when it agrees.
    public static func status(system: SystemView, ports: [String: Int], labels: [String: String], protocols: [String: String], rememberedID: String, rememberedProxy: String) -> Status {
        let http = endpoint(on: system.httpEnabled, host: system.httpHost, port: system.httpPort)
        let https = endpoint(on: system.httpsEnabled, host: system.httpsHost, port: system.httpsPort)
        let socks = endpoint(on: system.socksEnabled, host: system.socksHost, port: system.socksPort)
        var described: [String] = []
        if let http { described.append("HTTP \(http)") }
        if let https, https != http { described.append("HTTPS \(https)") }
        if let socks { described.append("SOCKS \(socks)") }
        if described.isEmpty {
            let remembered = rememberedText(id: rememberedID, proxy: rememberedProxy, labels: labels)
            if remembered.isEmpty {
                return Status(label: "未知", proxy: "", note: "未知", consistent: false)
            }
            return Status(label: "未知", proxy: "", note: "未知：系统代理是关的，记录是 \(remembered)", consistent: false)
        }
        let httpPort = system.httpEnabled ? system.httpPort : 0
        let socksPort = system.socksEnabled ? system.socksPort : 0
        if system.httpEnabled && system.socksEnabled && httpPort != socksPort {
            return Status(label: "不一致", proxy: "", note: "不一致：\(described.joined(separator: "，"))", consistent: false)
        }
        let socksOnly = system.socksEnabled && !system.httpEnabled
        let actualPort = socksOnly ? system.socksPort : (system.httpEnabled ? system.httpPort : system.socksPort)
        let proto = socksOnly ? "socks" : "http"
        _ = proto
        let matched = ports.filter { $0.value == actualPort && actualPort > 0 }.map(\.key).sorted()
        let actualID = matched.count == 1 ? matched[0] : ""
        let actualLabel = labels[actualID] ?? (actualID.isEmpty ? "未知" : actualID)
        let proxy = "127.0.0.1:\(actualPort)"
        let remembered = rememberedText(id: rememberedID, proxy: rememberedProxy, labels: labels)
        if actualID.isEmpty {
            return Status(label: "未知", proxy: proxy, note: "未知：系统是 \(described.joined(separator: "，"))，对不上已配置的线路", consistent: false)
        }
        if !rememberedID.isEmpty && rememberedID != actualID {
            return Status(label: actualLabel, proxy: proxy, note: "不一致：系统 \(described.joined(separator: "，"))（\(actualLabel)），记录是 \(remembered)", consistent: false)
        }
        return Status(label: actualLabel, proxy: proxy, note: "", consistent: true)
    }

    private static func endpoint(on: Bool, host: String, port: Int) -> String? {
        guard on, port > 0 else { return nil }
        return "\(host):\(port)"
    }

    private static func rememberedText(id: String, proxy: String, labels: [String: String]) -> String {
        if id.isEmpty && proxy.isEmpty { return "" }
        let name = labels[id] ?? id
        if proxy.isEmpty { return name }
        return "\(name) \(proxy)"
    }
}

#if canImport(Darwin)
public final class DarwinAppControl: AppControlling {
    public var forbidSwitch: Bool
    public init(env: [String: String]? = nil) {
        let env = env ?? AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        forbidSwitch = env["HUANXIAN_FORBID_SWITCH"] == "1"
    }

    public func launch(clientID: String) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        switch clientID {
        case "shadowrocket":
            return run("/usr/bin/open", ["-a", "Shadowrocket"])
        case "jilianyun":
            return run("/usr/bin/open", ["-b", "com.jilianyun"])
        case "swiftgate":
            return run("/usr/bin/open", ["-b", "com.shuttle.client.cf76889727b634760a737adfa09f9366e"])
        default:
            return CtlResult(code: 1, stdout: "", stderr: ClientManage.launchRefusal(clientID) ?? "不能启动\n")
        }
    }

    public func requestQuit(clientID: String, pids: [Int]) -> CtlResult {
        if forbidSwitch {
            return CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n")
        }
        let appName: String?
        switch clientID {
        case "shadowrocket": appName = "Shadowrocket"
        case "jilianyun": appName = "极连云"
        case "swiftgate": appName = "SwiftGate"
        default: appName = nil
        }
        if let appName {
            let script = "tell application \"\(appName)\" to quit"
            return run("/usr/bin/osascript", ["-e", script])
        }
        guard clientID == "clash", pids.count == 1, let pid = pids.first, pid > 0 else {
            return CtlResult(code: 1, stdout: "", stderr: "没有唯一的 mihomo 进程，没有退出\n")
        }
        return run("/bin/kill", ["-TERM", String(pid)])
    }

    private func run(_ path: String, _ args: [String]) -> CtlResult {
        let result = ChildProcess.run(executable: path, arguments: args, timeout: 8)
        let text = result.stdoutText + result.stderrText
        if result.timedOut {
            return CtlResult(code: 124, stdout: "", stderr: "退出等待超时，没有强行结束\n\(text)")
        }
        return CtlResult(code: result.code, stdout: text, stderr: "")
    }
}
#endif
