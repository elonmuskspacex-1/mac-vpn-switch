import Foundation

public enum TunCapability: Equatable {
    case patch
    case accessibility
    case manual(String)
}

public enum TunRoute {
    /// mihomo with a controller and a secret can be patched. SwiftGate uses the accessibility checkbox.
    /// Shadowrocket has no documented scheme that toggles only TUN, and 极连云 without a secret is status-only.
    public static func capability(clientID: String, hasController: Bool, hasSecret: Bool) -> TunCapability {
        switch clientID {
        case "swiftgate":
            return .accessibility
        case "shadowrocket":
            return .manual("小火箭没有单独开关 TUN 的地址。请在小火箭里手动开。")
        case "jilianyun":
            if hasController && hasSecret { return .patch }
            return .manual("极连云没有可读的控制器密钥，换线只能看状态。请在极连云里手动开关 TUN。")
        default:
            if hasController && hasSecret { return .patch }
            return .manual("没有控制器密钥，请在客户端里手动开关 TUN。")
        }
    }

    public static var authorizationHint: String {
        "如果系统弹出网络授权，请点同意。"
    }
}

public struct TunDecision: Equatable {
    public var enable: Bool
    public var reason: String

    public init(enable: Bool, reason: String) {
        self.enable = enable
        self.reason = reason
    }
}

public enum TunPolicy {
    /// Nil means leave TUN alone. That is the default: the global switch is off, and changing lines does not touch TUN.
    /// When the switch is on, only the current line may turn TUN on, and leaving it turns TUN off.
    public static func decision(autoEnabled: Bool, isCurrent: Bool, proxyReachable: Bool?, kernelUp: Bool, watchedDown: Bool) -> TunDecision? {
        guard autoEnabled else { return nil }
        if !isCurrent {
            return TunDecision(enable: false, reason: "切走后关闭 TUN")
        }
        if kernelUp && proxyReachable == false {
            return TunDecision(enable: true, reason: "系统代理不通，但端口还在，改用 TUN")
        }
        if kernelUp && watchedDown {
            return TunDecision(enable: true, reason: "配置的地址走不通，改用 TUN")
        }
        return TunDecision(enable: false, reason: "自动模式先用系统代理")
    }
}

public struct TunOwner: Equatable {
    public var clientID: String
    public var label: String
    public var detail: String

    public init(clientID: String, label: String, detail: String) {
        self.clientID = clientID
        self.label = label
        self.detail = detail
    }
}

public enum TunSighting {
    /// A real TUN is a utun default route plus a 198.18 address. The process command says who owns it.
    public static func owner(system: SystemView) -> TunOwner? {
        let route = system.defaultInterface.lowercased().hasPrefix("utun")
        let fake = system.tunAddresses.contains { $0 == "198.18.0.1" || $0.hasPrefix("198.18.") }
        guard route && fake else { return nil }
        let commands = system.records.map { $0.name + " " + $0.command }.joined(separator: "\n")
        let processes = system.processes.joined(separator: " ").lowercased()
        if commands.contains("SwiftGate.app") || commands.contains("com.shuttle.client") {
            return TunOwner(clientID: "swiftgate", label: "SwiftGate", detail: "SwiftGate 占用了 utun 默认路由")
        }
        if processes.contains("macpacket") || processes.contains("shadowrocket") {
            return TunOwner(clientID: "shadowrocket", label: "小火箭", detail: "小火箭的网络扩展占用了 utun 默认路由")
        }
        if processes.contains("jilianyun") || commands.contains("jilianyunCore") || commands.contains("极连云.app") {
            return TunOwner(clientID: "jilianyun", label: "极连云", detail: "极连云占用了 utun 默认路由")
        }
        if commands.contains("verge-mihomo") || commands.contains("Clash Verge.app") {
            return TunOwner(clientID: "clashverge", label: "Clash Verge", detail: "Clash Verge 占用了 utun 默认路由")
        }
        if processes.contains("mihomo") || commands.contains("mihomo") {
            return TunOwner(clientID: "clash", label: "mihomo", detail: "mihomo 占用了 utun 默认路由")
        }
        return TunOwner(clientID: "", label: "别的程序", detail: "utun 默认路由在 198.18，认不出是哪一个客户端")
    }
}

public struct TunStep: Equatable {
    public var clientID: String
    public var enable: Bool

    public init(clientID: String, enable: Bool) {
        self.clientID = clientID
        self.enable = enable
    }
}

public enum TunPlan {
    /// Only one TUN. Controllable ones that are already on get turned off before the new one is turned on.
    public static func steps(enabling: String, controllableOn: [String]) -> [TunStep] {
        var rows: [TunStep] = []
        for id in controllableOn where id != enabling {
            rows.append(TunStep(clientID: id, enable: false))
        }
        rows.append(TunStep(clientID: enabling, enable: true))
        return rows
    }

    /// An owner we cannot switch off blocks a different line from enabling TUN.
    public static func conflict(enabling: String, owner: TunOwner?, canDisable: (String) -> Bool) -> String? {
        guard let owner, !owner.clientID.isEmpty, owner.clientID != enabling else {
            if let owner, owner.clientID.isEmpty {
                return owner.detail + "。请先关掉它，再开这一条。"
            }
            return nil
        }
        if canDisable(owner.clientID) { return nil }
        return "\(owner.label) 已经开了 TUN。换线关不掉它，请先在 \(owner.label) 里关掉。\(owner.detail)"
    }
}

public enum TunConfigJSON {
    public static func patchBody(enabled: Bool) -> Data {
        let object: [String: Any] = ["tun": ["enable": enabled]]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    public static func enabled(in body: String) -> Bool? {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tun = object["tun"] as? [String: Any] else { return nil }
        return tun["enable"] as? Bool
    }
}

public enum WatchHosts {
    public static func parse(_ text: String) -> [String] {
        text.split { $0 == "," || $0 == " " || $0 == "\n" || $0 == "，" }
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

public protocol TunActing: AnyObject {
    func patch(endpoint: MihomoEndpoint, enabled: Bool) -> String
    func toggleAccessibility(clientID: String, enabled: Bool) -> String
}
