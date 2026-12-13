import Foundation

public struct PolicyInput: Equatable {
    public var autoEnabled: Bool
    public var active: String
    public var healthy: Bool
    public var consecutiveDown: Int
    public var debounceFailures: Int
    public var cooldownRemaining: Int
    public var probes: [ProbeSample]
    public var probesAreFresh: Bool
    public var recommended: String?
    public var preferSlackMs: Int
    public var manualPending: Bool
    public var clientOrder: [String]

    public init(
        autoEnabled: Bool,
        active: String,
        healthy: Bool,
        consecutiveDown: Int,
        debounceFailures: Int,
        cooldownRemaining: Int,
        probes: [ProbeSample],
        probesAreFresh: Bool,
        recommended: String?,
        preferSlackMs: Int,
        manualPending: Bool,
        clientOrder: [String] = []
    ) {
        self.autoEnabled = autoEnabled
        self.active = active
        self.healthy = healthy
        self.consecutiveDown = consecutiveDown
        self.debounceFailures = debounceFailures
        self.cooldownRemaining = cooldownRemaining
        self.probes = probes
        self.probesAreFresh = probesAreFresh
        self.recommended = recommended
        self.preferSlackMs = preferSlackMs
        self.manualPending = manualPending
        self.clientOrder = clientOrder
    }
}

public enum PolicyDecision: Equatable {
    case hold(String)
    case waitDebounce(have: Int, need: Int)
    case cooldown(remaining: Int)
    case noCandidate(String)
    case needProbes
    case switchTo(client: String, reason: String)
}

public enum AutoPolicy {
    public static func decide(_ input: PolicyInput) -> PolicyDecision {
        if !input.autoEnabled { return .hold("自动换线已关闭") }
        if input.manualPending { return .hold("手动切换优先") }
        if input.healthy { return .hold("当前线路正常") }
        if input.consecutiveDown < input.debounceFailures {
            return .waitDebounce(have: input.consecutiveDown, need: input.debounceFailures)
        }
        if input.cooldownRemaining > 0 { return .cooldown(remaining: input.cooldownRemaining) }
        if !input.probesAreFresh { return .needProbes }
        guard let pick = LinePicker.pick(
            probes: input.probes,
            recommended: input.recommended,
            slackMs: input.preferSlackMs,
            order: input.clientOrder.isEmpty ? ["shadowrocket", "clash", "jilianyun"] : input.clientOrder
        ) else {
            return .noCandidate("没有测速可用的线路")
        }
        if pick.client == input.active {
            return .noCandidate("测通的线路仍是当前这条")
        }
        let reason = "当前线路连续 \(input.consecutiveDown) 次检测为断。" + pick.reason
        return .switchTo(client: pick.client, reason: reason)
    }
}

public enum LinePicker {
    public static func pick(
        probes: [ProbeSample],
        recommended: String?,
        slackMs: Int,
        order: [String] = ["shadowrocket", "clash", "jilianyun"]
    ) -> (client: String, reason: String)? {
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let usable = probes.filter { $0.reachable && $0.latencyMs != nil }
        guard let fastest = usable.min(by: { lhs, rhs in
            let left = lhs.latencyMs ?? 0
            let right = rhs.latencyMs ?? 0
            if left != right { return left < right }
            return (rank[lhs.client] ?? 0) < (rank[rhs.client] ?? 0)
        }), let fastMs = fastest.latencyMs else {
            return nil
        }
        if let recommended,
           let chosen = usable.first(where: { $0.client == recommended }),
           let chosenMs = chosen.latencyMs,
           chosenMs <= fastMs + slackMs {
            if recommended == fastest.client {
                return (recommended, "分析首选\(label(recommended))，延迟 \(chosenMs) ms，也是测速最低")
            }
            return (
                recommended,
                "分析首选\(label(recommended))，延迟 \(chosenMs) ms，接近最快的 \(label(fastest.client)) \(fastMs) ms"
            )
        }
        return (fastest.client, "\(label(fastest.client)) 延迟 \(fastMs) ms，是测速可用线路里最低的")
    }

    private static func label(_ id: String) -> String {
        switch id {
        case "shadowrocket": return "小火箭"
        case "clash": return "mihomo"
        case "jilianyun": return "极连云"
        case "swiftgate": return "SwiftGate"
        case "clashverge": return "Clash Verge"
        default: return id.isEmpty ? "未知" : id
        }
    }
}

public enum ExternalGuard {
    public static func rejection(
        source: SwitchOrigin,
        client: String,
        active: String,
        cooldownRemaining: Int,
        freshProbe: ProbeSample?,
        known: Bool = true,
        enabled: Bool = true
    ) -> (error: String, message: String, retryAfter: Int?)? {
        guard ClientID.isSafe(client), known else {
            return ("unknown_client", "未知线路", nil)
        }
        if !enabled {
            return ("disabled", "这条线路已停用", nil)
        }
        if client == active {
            return ("already_active", "已经是当前线路", nil)
        }
        guard source.respectsGuards else { return nil }
        if cooldownRemaining > 0 {
            return ("cooldown", "冷却中，还要 \(cooldownRemaining) 秒", cooldownRemaining)
        }
        if let freshProbe, !freshProbe.reachable {
            return ("target_down", "目标线路刚刚测速不可达", nil)
        }
        return nil
    }
}
