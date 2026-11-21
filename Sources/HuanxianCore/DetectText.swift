import Foundation

public enum DetectText {
    public static func parseKV(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = String(line).trimmingCharacters(in: .whitespaces)
            if raw.isEmpty || raw.hasPrefix("#") || raw.hasPrefix("[") { continue }
            guard let eq = raw.firstIndex(of: "=") else { continue }
            let key = String(raw[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(raw[raw.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            let keyOK = !key.isEmpty && key.allSatisfy { $0.isLetter || $0 == "_" }
            if keyOK { out[key] = val }
        }
        return out
    }

    public static func isHealthy(_ fields: [String: String]) -> Bool {
        fields["HEALTHY"] == "1"
    }

    public static func title(for fields: [String: String]) -> String {
        isHealthy(fields) ? "换线·通" : "换线·断"
    }
}

public enum CtlPath {
    public static func resolve(env: [String: String], home: String) -> String {
        if let value = env["VPN_CTL"], !value.isEmpty { return value }
        return home + "/.hermes/skills/devops/vpn-stability-agent/scripts/vpn_ctl.sh"
    }
}

public struct CtlResult: Equatable {
    public var code: Int32
    public var stdout: String
    public var stderr: String

    public init(code: Int32, stdout: String, stderr: String) {
        self.code = code
        self.stdout = stdout
        self.stderr = stderr
    }

    public var fields: [String: String] { DetectText.parseKV(stdout) }
}

public protocol CtlRunning {
    func run(_ args: [String]) -> CtlResult
}

public struct ProcessCtlRunner: CtlRunning {
    public var scriptPath: String
    public var forbidSwitch: Bool
    public var executable: String

    public init(scriptPath: String, forbidSwitch: Bool, executable: String = "/bin/bash") {
        self.scriptPath = scriptPath
        self.forbidSwitch = forbidSwitch
        self.executable = executable
    }

    public init(env: [String: String]? = nil, home: String? = nil) {
        let env = env ?? ProcessInfo.processInfo.environment
        self.init(
            scriptPath: CtlPath.resolve(env: env, home: home ?? NSHomeDirectory()),
            forbidSwitch: env["HUANXIAN_FORBID_SWITCH"] == "1"
        )
    }

    public func run(_ args: [String]) -> CtlResult {
        guard let command = args.first,
              command == "detect" || command == "switch" || command == "activate" || command == "deactivate" else {
            return CtlResult(code: 2, stdout: "", stderr: "unsupported ctl command\n")
        }
        if command == "switch" || command == "activate" || command == "deactivate" {
            if forbidSwitch {
                return CtlResult(
                    code: 126,
                    stdout: "",
                    stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n"
                )
            }
            if command == "switch" {
                guard args.count == 2, ClientID.isSafe(args[1]) else {
                    return CtlResult(code: 2, stdout: "", stderr: "rejected client\n")
                }
            } else if args.count != 1 {
                return CtlResult(code: 2, stdout: "", stderr: "rejected script args\n")
            }
        } else if args.count != 1 {
            return CtlResult(code: 2, stdout: "", stderr: "rejected detect args\n")
        }
        guard FileManager.default.isExecutableFile(atPath: scriptPath) else {
            return CtlResult(code: 127, stdout: "", stderr: "missing \(scriptPath)\n")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = [scriptPath] + args
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        do {
            try proc.run()
        } catch {
            return CtlResult(code: 127, stdout: "", stderr: "\(error)\n")
        }
        proc.waitUntilExit()
        let stdout = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return CtlResult(code: proc.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
