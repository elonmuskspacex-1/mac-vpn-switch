import Foundation

public enum CLICommand: Equatable {
    case status
    case speedtest
    case switchTo(String)
    case logs
    case auto(Bool)
    case analyze
    case metrics
    case detect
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
            guard args.count == 2 else { return .failure(CLIParseError(message: "switch 只能是 shadowrocket、clash、jilianyun")) }
            guard Line.switchArgs(for: args[1]) != nil else {
                return .failure(CLIParseError(message: "switch 只能是 shadowrocket、clash、jilianyun"))
            }
            return .success(.switchTo(args[1]))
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
        case "detect":
            guard args.count == 1 else { return .failure(CLIParseError(message: usage)) }
            return .success(.detect)
        default:
            return .failure(CLIParseError(message: usage))
        }
    }

    public static let usage = """
    用法：
      huanxian status
      huanxian speedtest
      huanxian switch <shadowrocket|clash|jilianyun>
      huanxian logs
      huanxian auto on|off
      huanxian analyze
      huanxian metrics
      huanxian detect
    除 detect 外，这些命令都通过 127.0.0.1 上的本地接口控制正在运行的换线。detect 只读，不改系统代理。
    """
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
        runner: CtlRunning? = nil
    ) -> CLIResult {
        let env = env ?? ProcessInfo.processInfo.environment
        let paths = paths ?? AppPaths.resolve(env: env)
        switch CLIParser.parse(args) {
        case .failure(let error):
            return CLIResult(code: 2, body: jsonError("usage", error.message))
        case .success(.help):
            return CLIResult(code: 0, body: CLIParser.usage + "\n")
        case .success(.detect):
            return detect(env: env, runner: runner)
        case .success(let command):
            return remote(command, paths: paths)
        }
    }

    private static func detect(env: [String: String], runner: CtlRunning?) -> CLIResult {
        let ctl = runner ?? ProcessCtlRunner(env: env)
        let result = ctl.run(["detect"])
        let active = result.fields["ACTIVE"] ?? "unknown"
        let state = DetectText.isHealthy(result.fields) ? "通" : "断"
        var text = result.stdout
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += "当前客户端=\(active)\n状态=\(state)\n"
        if result.code != 0 && !result.stderr.isEmpty { text += result.stderr }
        let code: Int32 = result.code == 0 ? 0 : result.code
        return CLIResult(code: code, body: text)
    }

    private static func remote(_ command: CLICommand, paths: AppPaths) -> CLIResult {
        let config = AppConfig.load(from: paths.config)
        guard config.apiEnabled else {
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
            response = call("POST", "/v1/switch", Data("{\"client\":\"\(client)\"}".utf8))
        case .logs:
            response = call("GET", "/v1/logs?limit=100", nil)
        case .auto(let enabled):
            response = call("POST", "/v1/auto", Data("{\"enabled\":\(enabled)}".utf8))
        case .analyze:
            response = call("GET", "/v1/analyze", nil)
        case .metrics:
            response = call("GET", "/v1/metrics", nil)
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
