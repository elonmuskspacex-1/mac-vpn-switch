import Foundation

public enum ScriptCommand: Equatable {
    case detect
    case activate
    case deactivate
}

public enum AdapterPlan {
    /// Arguments passed to the line's script. vpn_ctl activate is `switch <id>` and does not reimplement switching.
    public static func arguments(for command: ScriptCommand, client: ClientSpec) -> [String]? {
        switch (client.mode, command) {
        case (.native, _), (.unknown, _):
            return nil
        case (_, .detect):
            return ["detect"]
        case (.adapter, .activate):
            return ["activate"]
        case (.adapter, .deactivate):
            return ["deactivate"]
        case (.vpnCtl, .activate):
            guard ClientID.isSafe(client.id) else { return nil }
            return ["switch", client.id]
        case (.vpnCtl, .deactivate):
            return nil
        }
    }
}

public struct LineObservation: Equatable {
    public var id: String
    public var running: Bool?
    public var isCurrent: Bool
    public var healthy: Bool?
    public var proxy: String
    public var ok: Bool
    public var exitCode: Int32
    public var output: String
    public var error: String?

    public init(
        id: String,
        running: Bool?,
        isCurrent: Bool,
        healthy: Bool?,
        proxy: String,
        ok: Bool,
        exitCode: Int32,
        output: String,
        error: String?
    ) {
        self.id = id
        self.running = running
        self.isCurrent = isCurrent
        self.healthy = healthy
        self.proxy = proxy
        self.ok = ok
        self.exitCode = exitCode
        self.output = output
        self.error = error
    }
}

public enum DetectMerge {
    public static func vpnCtl(_ result: CtlResult, clients: [ClientSpec]) -> [LineObservation] {
        if !result.ok {
            return clients.map { failed($0.id, result, fallback: "vpn_ctl 检测失败") }
        }
        let active = result.fields["ACTIVE"] ?? ""
        let healthyFlag = result.fields["HEALTHY"]
        let proxy = result.fields["PROXY"] ?? ""
        return clients.map { client in
            let current = client.id == active && !active.isEmpty
            return LineObservation(
                id: client.id,
                running: current ? true : nil,
                isCurrent: current,
                healthy: current ? (healthyFlag.map { $0 == "1" } ?? true) : nil,
                proxy: current ? proxy : "",
                ok: true,
                exitCode: result.code,
                output: combined(result),
                error: nil
            )
        }
    }

    public static func adapter(_ result: CtlResult, client: ClientSpec) -> LineObservation {
        if !result.ok {
            return failed(client.id, result, fallback: "适配脚本检测失败")
        }
        let running = boolField(result.fields["RUNNING"])
        let current = result.fields["ACTIVE"] == "1"
        let healthy = boolField(result.fields["HEALTHY"]) ?? (current ? running : nil)
        return LineObservation(
            id: client.id,
            running: running,
            isCurrent: current,
            healthy: healthy,
            proxy: result.fields["PROXY"] ?? "",
            ok: true,
            exitCode: result.code,
            output: combined(result),
            error: nil
        )
    }

    private static func failed(_ id: String, _ result: CtlResult, fallback: String) -> LineObservation {
        let text = combined(result).trimmingCharacters(in: .whitespacesAndNewlines)
        return LineObservation(
            id: id,
            running: nil,
            isCurrent: false,
            healthy: nil,
            proxy: "",
            ok: false,
            exitCode: result.code,
            output: combined(result),
            error: text.isEmpty ? fallback : text
        )
    }

    private static func boolField(_ raw: String?) -> Bool? {
        switch raw {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    public static func combined(_ result: CtlResult) -> String {
        var text = result.stdout
        if !result.stderr.isEmpty {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += result.stderr
        }
        if text.count > 4000 { text = String(text.prefix(4000)) }
        return text
    }
}

extension CtlResult {
    var ok: Bool { code == 0 }
}

public struct CurrentSummary: Equatable {
    public var id: String
    public var label: String
    public var healthy: Bool
    public var proxy: String
    public var conflict: Bool
    public var detail: String
}

public enum CurrentLine {
    public static func resolve(observations: [String: LineObservation], clients: [ClientSpec]) -> CurrentSummary {
        let rows = ClientCatalog.enabled(in: clients)
        let currents = rows.filter { observations[$0.id]?.isCurrent == true }
        if currents.count > 1 {
            let names = currents.map(\.label).joined(separator: "、")
            let first = currents[0]
            let obs = observations[first.id]
            return CurrentSummary(
                id: first.id,
                label: first.label,
                healthy: obs?.healthy == true,
                proxy: obs?.proxy ?? "",
                conflict: true,
                detail: "多条线路都声明自己是当前代理：\(names)"
            )
        }
        if let only = currents.first, let obs = observations[only.id] {
            return CurrentSummary(
                id: only.id,
                label: only.label,
                healthy: obs.healthy == true,
                proxy: obs.proxy,
                conflict: false,
                detail: obs.output
            )
        }
        return CurrentSummary(id: "", label: "未知", healthy: false, proxy: "", conflict: false, detail: "没有线路声明自己是当前代理")
    }
}

public protocol ScriptRunning: AnyObject {
    func run(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult
}

public enum CatalogDetector {
    /// Detect every enabled line. One vpn_ctl script is invoked once and mapped onto each line that shares it.
    /// A failing script fills only the lines bound to that script.
    public static func detect(
        clients: [ClientSpec],
        scripts: ScriptRunning,
        timeout: TimeInterval,
        system: SystemView? = nil,
        clash: ClashPicture? = nil
    ) -> [LineObservation] {
        var output: [LineObservation] = []
        let enabled = ClientCatalog.enabled(in: clients)
        var vpnGroups: [String: [ClientSpec]] = [:]
        var adapters: [ClientSpec] = []
        var natives: [ClientSpec] = []
        for client in enabled {
            switch client.mode {
            case .vpnCtl:
                vpnGroups[client.scriptPath, default: []].append(client)
            case .adapter:
                adapters.append(client)
            case .native, .unknown:
                natives.append(client)
            }
        }
        if let system {
            output.append(contentsOf: NativeLogic.observe(clients: natives, system: system, clash: clash))
        } else {
            for client in natives {
                output.append(LineObservation(
                    id: client.id,
                    running: nil,
                    isCurrent: false,
                    healthy: nil,
                    proxy: "",
                    ok: false,
                    exitCode: 1,
                    output: "",
                    error: "没有系统快照"
                ))
            }
        }
        for path in vpnGroups.keys.sorted() {
            let group = vpnGroups[path] ?? []
            let result = scripts.run(scriptPath: path, args: ["detect"], timeout: timeout)
            output.append(contentsOf: DetectMerge.vpnCtl(result, clients: group))
        }
        for client in adapters {
            let result = scripts.run(scriptPath: client.scriptPath, args: ["detect"], timeout: timeout)
            output.append(DetectMerge.adapter(result, client: client))
        }
        return output
    }
}

public final class ProcessScriptRunner: ScriptRunning {
    public var forbidSwitch: Bool

    public init(forbidSwitch: Bool) {
        self.forbidSwitch = forbidSwitch
    }

    public init(env: [String: String]? = nil) {
        let env = env ?? ProcessInfo.processInfo.environment
        self.forbidSwitch = env["HUANXIAN_FORBID_SWITCH"] == "1"
    }

    public func run(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult {
        if isMutating(args) {
            if forbidSwitch {
                return CtlResult(
                    code: 126,
                    stdout: "",
                    stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n"
                )
            }
            if let rejection = rejectedMutation(args) {
                return rejection
            }
        } else if args != ["detect"] {
            return CtlResult(code: 2, stdout: "", stderr: "unsupported script command\n")
        }
        if !FileManager.default.fileExists(atPath: scriptPath) {
            return CtlResult(code: 127, stdout: "", stderr: "脚本不存在：\(scriptPath)\n")
        }
        if !FileManager.default.isExecutableFile(atPath: scriptPath) {
            return CtlResult(code: 125, stdout: "", stderr: "脚本不可执行：\(scriptPath)\n")
        }
        return launch(scriptPath: scriptPath, args: args, timeout: timeout)
    }

    private func isMutating(_ args: [String]) -> Bool {
        guard let name = args.first else { return false }
        return name == "activate" || name == "deactivate" || name == "switch"
    }

    private func rejectedMutation(_ args: [String]) -> CtlResult? {
        switch args.first {
        case "activate", "deactivate":
            if args.count != 1 {
                return CtlResult(code: 2, stdout: "", stderr: "rejected script args\n")
            }
            return nil
        case "switch":
            if args.count != 2 || !ClientID.isSafe(args[1]) {
                return CtlResult(code: 2, stdout: "", stderr: "rejected client\n")
            }
            return nil
        default:
            return CtlResult(code: 2, stdout: "", stderr: "rejected script args\n")
        }
    }

    private func launch(scriptPath: String, args: [String], timeout: TimeInterval) -> CtlResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: scriptPath)
        process.arguments = args
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            return CtlResult(code: 127, stdout: "", stderr: "\(error)\n")
        }
        let limit = timeout > 0 ? timeout : 12
        let deadline = Date().addingTimeInterval(limit)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            return CtlResult(code: 124, stdout: "", stderr: "超时（\(Int(limit)) 秒），已停止这条线路的脚本\n")
        }
        process.waitUntilExit()
        let stdout = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return CtlResult(code: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
