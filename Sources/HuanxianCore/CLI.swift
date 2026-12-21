import Foundation

public enum CLICommand: Equatable {
    case status
    case speedtest
    case switchTo(String)
    case logs
    case auto(Bool)
    case analyze
    case metrics
    case clients
    case check
    case pin(String?)
    case secrets
    case refreshSubscription
    case relogin(String)
    case detect(String?)
    case tunStatus(String?)
    case tunSet(String, Bool)
    case tunAuto(Bool)
    case monitor
    case help
}

public struct CLIParseError: Error, Equatable {
    public var message: String
}

public enum CLIParser {
    public static func parse(_ args: [String]) -> Result<CLICommand, CLIParseError> {
        guard let first = args.first else { return .success(.help) }
        switch first {
        case "help", "-h", "--help":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.help)
        case "status":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.status)
        case "speedtest":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.speedtest)
        case "switch":
            guard args.count == 2 else { return .failure(CLIParseError(message: "用法：switch <线路 id>")) }
            guard ClientID.isSafe(args[1]) else {
                return .failure(CLIParseError(message: "线路 id 只能以字母开头，后面使用字母、数字、下划线或连字符"))
            }
            return .success(.switchTo(args[1]))
        case "clients":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.clients)
        case "check":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.check)
        case "pin":
            guard args.count == 2 else { return .failure(CLIParseError(message: "用法：pin <线路 id>|off")) }
            if args[1] == "off" { return .success(.pin(nil)) }
            guard ClientID.isSafe(args[1]) else {
                return .failure(CLIParseError(message: "线路 id 不合法"))
            }
            return .success(.pin(args[1]))
        case "secrets":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.secrets)
        case "refresh-sub":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.refreshSubscription)
        case "relogin":
            guard args.count == 2, SecretAccount.clients.contains(args[1]) else {
                return .failure(CLIParseError(message: "用法：relogin clash|shadowrocket|jilianyun"))
            }
            return .success(.relogin(args[1]))
        case "logs":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.logs)
        case "auto":
            guard args.count == 2, args[1] == "on" || args[1] == "off" else {
                return .failure(CLIParseError(message: "auto 只能是 on 或 off"))
            }
            return .success(.auto(args[1] == "on"))
        case "analyze":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.analyze)
        case "metrics":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.metrics)
        case "monitor":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.monitor)
        case "detect":
            if args.count == 1 { return .success(.detect(nil)) }
            guard args.count == 2, ClientID.isSafe(args[1]) else {
                return .failure(CLIParseError(message: "用法：detect [线路 id]，只读，不改系统代理"))
            }
            return .success(.detect(args[1]))
        case "tun":
            return parseTun(Array(args.dropFirst()))
        default:
            return .failure(CLIParseError(message: usage))
        }
    }

    public static let usage = """
    用法：
      huanxian status
      huanxian speedtest
      huanxian switch <线路 id>
      huanxian logs
      huanxian auto on|off
      huanxian analyze
      huanxian metrics
      huanxian clients
      huanxian check
      huanxian pin <线路 id>|off
      huanxian secrets
      huanxian refresh-sub
      huanxian relogin <clash|shadowrocket|jilianyun>
      huanxian detect [线路 id]
      huanxian tun status [线路 id]
      huanxian tun on|off <线路 id>
      huanxian tun auto on|off
      huanxian monitor
    外部控制关闭时，status、clients、secrets、logs、metrics、analyze、check、detect、tun status、monitor 在本机只读，不会切换。
    switch、pin、auto、refresh-sub、relogin、tun on、tun off、tun auto 仍需要打开外部控制，并且换线正在运行。detect 和 monitor 只读，不改系统代理，也不调用外部分析。
    """
}

extension CLIParser {
    static func parseTun(_ args: [String]) -> Result<CLICommand, CLIParseError> {
        guard let first = args.first else {
            return .failure(CLIParseError(message: "用法：tun status [线路 id] | tun on|off <线路 id> | tun auto on|off"))
        }
        switch first {
        case "status":
            if args.count == 1 { return .success(.tunStatus(nil)) }
            guard args.count == 2, ClientID.isSafe(args[1]) else {
                return .failure(CLIParseError(message: "用法：tun status [线路 id]"))
            }
            return .success(.tunStatus(args[1]))
        case "on", "off":
            guard args.count == 2, ClientID.isSafe(args[1]) else {
                return .failure(CLIParseError(message: "用法：tun on|off <线路 id>"))
            }
            return .success(.tunSet(args[1], first == "on"))
        case "auto":
            guard args.count == 2, args[1] == "on" || args[1] == "off" else {
                return .failure(CLIParseError(message: "用法：tun auto on|off"))
            }
            return .success(.tunAuto(args[1] == "on"))
        default:
            return .failure(CLIParseError(message: "用法：tun status [线路 id] | tun on|off <线路 id> | tun auto on|off"))
        }
    }
}

public struct CLIResult: Equatable {
    public var code: Int32
    public var body: String

    public init(code: Int32, body: String) {
        self.code = code
        self.body = body
    }
}

public enum CLIMain {
    public static func run(
        _ args: [String],
        paths: AppPaths? = nil,
        env: [String: String]? = nil,
        scripts: ScriptRunning? = nil,
        system: SystemView? = nil
    ) -> CLIResult {
        let env = env ?? AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        let paths = paths ?? AppPaths.resolve(env: env)
        switch CLIParser.parse(args) {
        case .failure(let error):
            return CLIResult(code: 2, body: jsonError("usage", error.message))
        case .success(.help):
            return CLIResult(code: 0, body: CLIParser.usage + "\n")
        case .success(.detect(let id)):
            return detect(id: id, paths: paths, env: env, scripts: scripts, system: system)
        case .success(let command):
            return remote(command, paths: paths, env: env, system: system)
        }
    }

    private static func detect(id: String?, paths: AppPaths, env: [String: String], scripts: ScriptRunning?, system: SystemView?) -> CLIResult {
        let vpn = CtlPath.resolve(env: env, home: NSHomeDirectory())
        let clients = ClientCatalog.loadReadOnly(at: paths.clients, vpnCtlPath: vpn)
        let runner = scripts ?? ProcessScriptRunner(env: env)
        let timeout = AppConfig.load(from: paths.config).scriptTimeoutSeconds
        let rows = id == nil ? clients : clients.filter { $0.id == id }
        if let id, rows.isEmpty {
            return CLIResult(code: 2, body: jsonError("unknown_client", "线路列表里没有 \(id)"))
        }
        let found = CatalogDetector.detect(
            clients: rows,
            scripts: runner,
            timeout: timeout,
            system: localSystem(env, override: system)
        )
        let summary = CurrentLine.resolve(observations: Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) }), clients: rows)
        var text = ""
        for line in found {
            let state = line.ok ? (line.isCurrent ? "当前" : "不是当前") : "失败"
            text += "\(line.id) \(state)\n"
            if let error = line.error, !error.isEmpty { text += error + "\n" }
        }
        text += "当前客户端=\(summary.id.isEmpty ? "unknown" : summary.id)\n"
        text += "状态=\(summary.healthy ? "通" : "断")\n"
        for suggestion in MihomoFamily.suggestions(appPaths: installedApps(), existingIDs: clients.map(\.id)) {
            text += "可添加 \(suggestion.label)，尚未加入线路，不会自动启用。\n"
        }
        let failed = found.contains { !$0.ok }
        return CLIResult(code: failed && found.allSatisfy { !$0.ok } ? 1 : 0, body: text)
    }

    private static func remote(_ command: CLICommand, paths: AppPaths, env: [String: String], system: SystemView?) -> CLIResult {
        let config = AppConfig.load(from: paths.config)
        guard config.apiEnabled else {
            if readOnly(command) {
                return localRead(command, paths: paths, env: env, system: system)
            }
            return CLIResult(code: 1, body: jsonError("api_disabled", "换线的外部控制没有打开"))
        }
        let token = (try? String(contentsOf: paths.token, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            return CLIResult(code: 1, body: jsonError("no_token", "还没有本机令牌"))
        }
        let call: (String, String, Data?) -> (Int, Data) = { method, path, body in
            LocalHTTPClient.call(port: config.apiPort, method: method, path: path, token: token, body: body)
        }
        let response: (Int, Data)
        switch command {
        case .status:
            response = call("GET", "/v1/status", nil)
        case .speedtest:
            response = call("POST", "/v1/speedtest", Data())
        case .switchTo(let client):
            let known = ClientCatalog.load(from: paths.clients).clients
            if !known.contains(where: { $0.id == client }) {
                return CLIResult(code: 2, body: jsonError("unknown_client", "线路列表里没有 \(client)。先在换线里添加这条线路。"))
            }
            response = call("POST", "/v1/switch", Data("{\"client\":\"\(client)\"}".utf8))
        case .clients:
            response = call("GET", "/v1/clients", nil)
        case .check:
            response = call("POST", "/v1/check", Data())
        case .pin(let client):
            if let client {
                response = call("POST", "/v1/pin", Data("{\"client\":\"\(client)\"}".utf8))
            } else {
                response = call("POST", "/v1/pin", Data("{\"enabled\":false}".utf8))
            }
        case .secrets:
            response = call("GET", "/v1/secrets", nil)
        case .refreshSubscription:
            response = call("POST", "/v1/secrets/refresh", Data())
        case .relogin(let client):
            response = call("POST", "/v1/secrets/relogin", Data("{\"client\":\"\(client)\"}".utf8))
        case .tunStatus(let client):
            if let client {
                response = call("GET", "/v1/tun?client=\(client)", nil)
            } else {
                response = call("GET", "/v1/tun", nil)
            }
        case .tunSet(let client, let enabled):
            response = call("POST", "/v1/tun", Data("{\"client\":\"\(client)\",\"enabled\":\(enabled)}".utf8))
        case .tunAuto(let enabled):
            response = call("POST", "/v1/tun/auto", Data("{\"enabled\":\(enabled)}".utf8))
        case .logs:
            response = call("GET", "/v1/logs?limit=100", nil)
        case .auto(let enabled):
            response = call("POST", "/v1/auto", Data("{\"enabled\":\(enabled)}".utf8))
        case .analyze:
            response = call("GET", "/v1/analyze", nil)
        case .metrics:
            response = call("GET", "/v1/metrics", nil)
        case .monitor:
            response = call("GET", "/v1/monitor", nil)
        case .detect, .help:
            return CLIResult(code: 2, body: jsonError("usage", CLIParser.usage))
        }
        if response.0 < 0 {
            return CLIResult(code: 1, body: jsonError("app_not_running", "换线没有在运行，或外部控制没有在监听"))
        }
        var text = String(data: response.1, encoding: .utf8) ?? ""
        if !text.hasSuffix("\n") { text += "\n" }
        let ok = (try? JSONSerialization.jsonObject(with: response.1) as? [String: Any])?["ok"] as? Bool ?? false
        let code: Int32 = (response.0 == 200 && ok) ? 0 : 1
        return CLIResult(code: code, body: text)
    }

    private static func readOnly(_ command: CLICommand) -> Bool {
        switch command {
        case .status, .clients, .secrets, .logs, .metrics, .analyze, .check, .tunStatus, .monitor:
            return true
        default:
            return false
        }
    }

    private static func installedApps() -> [String] {
        #if canImport(Darwin)
        return ["/Applications/SwiftGate.app", "/Applications/Clash Verge.app", "/Applications/极连云.app"].filter {
            FileManager.default.fileExists(atPath: $0)
        }
        #else
        return []
        #endif
    }

    private static func localSystem(_ env: [String: String], override: SystemView?) -> SystemView {
        if let override { return override }
        #if canImport(Darwin)
        return DarwinNativeControl(env: env).readSystem()
        #else
        _ = env
        return SystemView()
        #endif
    }

    private static func localRead(_ command: CLICommand, paths: AppPaths, env: [String: String], system: SystemView?) -> CLIResult {
        let vpn = CtlPath.resolve(env: env, home: NSHomeDirectory())
        let clients = ClientCatalog.loadReadOnly(at: paths.clients, vpnCtlPath: vpn)
        switch command {
        case .status, .check:
            let found = CatalogDetector.detect(
                clients: clients,
                scripts: ProcessScriptRunner(env: env),
                timeout: AppConfig.load(from: paths.config).scriptTimeoutSeconds,
                system: localSystem(env, override: system)
            )
            let summary = CurrentLine.resolve(
                observations: Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) }),
                clients: clients
            )
            let lines = found.map { line in
                [
                    "id": line.id,
                    "current": line.isCurrent ? "true" : "false",
                    "detail": line.error ?? "",
                ]
            }
            let payload: [String: Any] = [
                "ok": true,
                "active": summary.id,
                "source": "local",
                "switched": false,
                "lines": lines,
            ]
            return CLIResult(code: 0, body: jsonObject(payload))
        case .clients:
            let payload: [String: Any] = [
                "ok": true,
                "source": "local",
                "clients": clients.map(\.id),
            ]
            return CLIResult(code: 0, body: jsonObject(payload))
        case .secrets:
            let payload: [String: Any] = [
                "ok": true,
                "source": "local",
                "items": SecretAccount.clients.map { ["client": $0, "subscription": false, "username": false, "password": false] },
            ]
            return CLIResult(code: 0, body: jsonObject(payload))
        case .logs, .metrics, .analyze:
            return CLIResult(code: 0, body: jsonObject(["ok": true, "source": "local", "message": "外部控制关闭，这里只确认本机可读"]))
        case .monitor:
            return CLIResult(code: 0, body: jsonObject([
                "ok": true,
                "source": "local",
                "aiCalled": false,
                "message": "外部控制关闭。监控记录只在换线运行时写入本机，这条命令不测速、不切线、不调用外部分析。电脑睡眠或关机时无法继续监控。",
            ]))
        case .tunStatus(let id):
            let owner = TunSighting.owner(system: localSystem(env, override: system))
            var lines = ["自动 TUN 关", "source=local"]
            let shown = id == nil ? clients : clients.filter { $0.id == id }
            if let id, shown.isEmpty {
                return CLIResult(code: 2, body: jsonError("unknown_client", "线路列表里没有 \(id)"))
            }
            for client in shown {
                let on = owner?.clientID == client.id
                lines.append("\(client.id) TUN \(on ? "开" : "关")")
            }
            if let owner, id == nil || owner.clientID == id {
                lines.append(owner.detail)
            }
            return CLIResult(code: 0, body: lines.joined(separator: "\n") + "\n")
        default:
            return CLIResult(code: 1, body: jsonError("api_disabled", "换线的外部控制没有打开"))
        }
    }

    private static func jsonObject(_ payload: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              var text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false}\n"
        }
        text += "\n"
        return text
    }

    private static func jsonError(_ error: String, _ message: String) -> String {
        let payload = ["ok": false, "error": error, "message": message] as [String: Any]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              var text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false}\n"
        }
        text += "\n"
        return text
    }
}
