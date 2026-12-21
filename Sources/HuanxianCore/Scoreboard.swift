import Foundation

public enum SiteGroup: String, Codable, Equatable, CaseIterable {
    case google
    case youtube
    case github
    case ai
    case telegram
    case local
}

public struct CheckTarget: Codable, Equatable {
    public var id: String
    public var group: SiteGroup
    public var url: String

    public init(id: String, group: SiteGroup, url: String) {
        self.id = id
        self.group = group
        self.url = url
    }
}

public enum CheckCatalog {
    /// Sites probed through each line's local proxy. Local network uses a direct request and is not part of the score.
    public static let throughProxy: [CheckTarget] = [
        CheckTarget(id: "google", group: .google, url: "https://www.google.com/generate_204"),
        CheckTarget(id: "youtube", group: .youtube, url: "https://www.youtube.com/generate_204"),
        CheckTarget(id: "github", group: .github, url: "https://github.com"),
        CheckTarget(id: "github-api", group: .github, url: "https://api.github.com"),
        CheckTarget(id: "chatgpt", group: .ai, url: "https://chatgpt.com"),
        CheckTarget(id: "claude", group: .ai, url: "https://claude.ai"),
        CheckTarget(id: "grok", group: .ai, url: "https://grok.com"),
        CheckTarget(id: "gemini", group: .ai, url: "https://gemini.google.com"),
        CheckTarget(id: "cursor", group: .ai, url: "https://cursor.com"),
        CheckTarget(id: "cursor-api", group: .ai, url: "https://api2.cursor.sh"),
        CheckTarget(id: "telegram-api", group: .telegram, url: "https://api.telegram.org"),
        CheckTarget(id: "telegram-web", group: .telegram, url: "https://web.telegram.org"),
    ]

    public static let localNetwork = CheckTarget(id: "baidu", group: .local, url: "https://www.baidu.com")

    public static let requestTimeout: TimeInterval = 5
    public static let concurrency = 6

    /// 200 and 204 count as up, and so do redirects.
    public static func isUp(status: Int) -> Bool {
        status == 200 || status == 204 || (300...399).contains(status)
    }
}

public struct SiteOutcome: Codable, Equatable {
    public var id: String
    public var group: SiteGroup
    public var up: Bool
    public var latencyMs: Int?
    public var status: Int?

    public init(id: String, group: SiteGroup, up: Bool, latencyMs: Int?, status: Int? = nil) {
        self.id = id
        self.group = group
        self.up = up
        self.latencyMs = latencyMs
        self.status = status
    }
}

public struct LineKey: Hashable, Codable, Equatable {
    public var clientID: String
    public var node: String?

    public init(clientID: String, node: String? = nil) {
        self.clientID = clientID
        self.node = node
    }

    public var storageID: String {
        if let node, !node.isEmpty { return clientID + "\u{1f}" + node }
        return clientID
    }
}

public struct Scorecard: Codable, Equatable {
    public var key: LineKey
    public var label: String
    public var clientLabel: String
    public var score: Int
    public var band: String
    public var averageLatencyMs: Int?
    public var googleUp: Bool
    public var youtubeUp: Bool
    public var githubUp: Int
    public var githubTotal: Int
    public var aiUp: Int
    public var aiTotal: Int
    public var sites: [SiteOutcome]
    public var at: Date

    public init(
        key: LineKey,
        label: String,
        clientLabel: String,
        score: Int,
        band: String,
        averageLatencyMs: Int?,
        googleUp: Bool,
        youtubeUp: Bool,
        githubUp: Int,
        githubTotal: Int,
        aiUp: Int,
        aiTotal: Int,
        sites: [SiteOutcome],
        at: Date
    ) {
        self.key = key
        self.label = label
        self.clientLabel = clientLabel
        self.score = score
        self.band = band
        self.averageLatencyMs = averageLatencyMs
        self.googleUp = googleUp
        self.youtubeUp = youtubeUp
        self.githubUp = githubUp
        self.githubTotal = githubTotal
        self.aiUp = aiUp
        self.aiTotal = aiTotal
        self.sites = sites
        self.at = at
    }
}

public enum ScoreRules {
    public static func band(for score: Int) -> String {
        if score >= 100 { return "通" }
        if score >= 60 { return "部分通" }
        return "断"
    }

    public static func card(key: LineKey, label: String, clientLabel: String, sites: [SiteOutcome], at: Date) -> Scorecard {
        let google = sites.filter { $0.group == .google }
        let youtube = sites.filter { $0.group == .youtube }
        let github = sites.filter { $0.group == .github }
        let ai = sites.filter { $0.group == .ai }
        let telegram = sites.filter { $0.group == .telegram }
        let googleUp = !google.isEmpty && google.allSatisfy(\.up)
        let youtubeUp = !youtube.isEmpty && youtube.allSatisfy(\.up)
        let githubUp = github.filter(\.up).count
        let aiUp = ai.filter(\.up).count
        let telegramUp = !telegram.isEmpty && telegram.allSatisfy(\.up)
        var score = 0.0
        // Telegram is half the score. The other four groups share the remaining half.
        // Telegram alone being down is 50, below the 60-point switch line.
        if telegramUp { score += 50 }
        if googleUp { score += 12.5 }
        if youtubeUp { score += 12.5 }
        if !github.isEmpty { score += 12.5 * Double(githubUp) / Double(github.count) }
        if !ai.isEmpty { score += 12.5 * Double(aiUp) / Double(ai.count) }
        let rounded = sites.isEmpty ? Int(score.rounded()) : TargetBoard.score(up: TargetBoard.upCount(sites))
        let latencies = sites.compactMap { $0.up ? $0.latencyMs : nil }
        let average = latencies.isEmpty ? nil : Int((Double(latencies.reduce(0, +)) / Double(latencies.count)).rounded())
        return Scorecard(
            key: key,
            label: label,
            clientLabel: clientLabel,
            score: min(100, max(0, rounded)),
            band: band(for: rounded),
            averageLatencyMs: average,
            googleUp: googleUp,
            youtubeUp: youtubeUp,
            githubUp: githubUp,
            githubTotal: github.count,
            aiUp: aiUp,
            aiTotal: ai.count,
            sites: sites,
            at: at
        )
    }

    /// Higher score wins. Same score uses lower average latency, then mihomo, 小火箭, 极连云.
    public static func better(_ lhs: Scorecard, _ rhs: Scorecard) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        let left = lhs.averageLatencyMs ?? Int.max
        let right = rhs.averageLatencyMs ?? Int.max
        if left != right { return left < right }
        return preference(lhs.key.clientID) < preference(rhs.key.clientID)
    }

    public static func preference(_ clientID: String) -> Int {
        switch clientID {
        case "clash": return 0
        case "shadowrocket": return 1
        case "jilianyun": return 2
        default: return 3
        }
    }

    public static func rank(_ cards: [Scorecard]) -> [Scorecard] {
        cards.sorted { better($0, $1) }
    }

    public static func improved(_ new: Scorecard, comparedTo previous: Scorecard) -> Bool {
        new.score > previous.score
    }
}

public struct HealthConfig: Equatable {
    public var strikeCount: Int
    public var downScore: Int
    public var gapPoints: Int
    public var gapSeconds: TimeInterval
    public var minSwitchGap: TimeInterval
    public var burstWindow: TimeInterval
    public var burstLimit: Int
    public var manualHold: TimeInterval
    public var currentInterval: TimeInterval
    public var backupInterval: TimeInterval
    public var slowInterval: TimeInterval
    public var allDownInterval: TimeInterval

    public static let standard = HealthConfig(
        strikeCount: 3,
        downScore: 60,
        gapPoints: 30,
        gapSeconds: 120,
        minSwitchGap: 180,
        burstWindow: 600,
        burstLimit: 3,
        manualHold: 1800,
        currentInterval: 30,
        backupInterval: 300,
        slowInterval: 120,
        allDownInterval: 60
    )
}

public enum HealthAction: Equatable {
    case hold(String)
    case notify(String)
    case retestSoon(String)
    case switchTo(LineKey, String)
}

public struct HealthInput: Equatable {
    public var now: Date
    public var autoEnabled: Bool
    public var localNetworkUp: Bool
    public var current: Scorecard?
    public var backups: [Scorecard]
    public var currentHistory: [Scorecard]
    public var lastAutoSwitchAt: Date?
    public var autoSwitchTimes: [Date]
    public var manualHoldUntil: Date?
    public var pinnedKey: LineKey?
    public var gapSince: Date?
    public var slowed: Bool
    public var mode: SwitchMode
    public var avoidClient: String?
    public var avoidUntil: Date?

    public init(
        now: Date,
        autoEnabled: Bool,
        localNetworkUp: Bool,
        current: Scorecard?,
        backups: [Scorecard],
        currentHistory: [Scorecard],
        lastAutoSwitchAt: Date?,
        autoSwitchTimes: [Date],
        manualHoldUntil: Date?,
        pinnedKey: LineKey?,
        gapSince: Date?,
        slowed: Bool,
        mode: SwitchMode = .standard,
        avoidClient: String? = nil,
        avoidUntil: Date? = nil
    ) {
        self.now = now
        self.autoEnabled = autoEnabled
        self.localNetworkUp = localNetworkUp
        self.current = current
        self.backups = backups
        self.currentHistory = currentHistory
        self.lastAutoSwitchAt = lastAutoSwitchAt
        self.autoSwitchTimes = autoSwitchTimes
        self.manualHoldUntil = manualHoldUntil
        self.pinnedKey = pinnedKey
        self.gapSince = gapSince
        self.slowed = slowed
        self.mode = mode
        self.avoidClient = avoidClient
        self.avoidUntil = avoidUntil
    }
}

public enum HealthPolicy {
    public static func decide(_ input: HealthInput, config: HealthConfig = .standard) -> HealthAction {
        guard input.autoEnabled else { return .hold("自动换线已关闭") }
        guard input.localNetworkUp else { return .notify("本地网络不通，暂停自动换线") }
        guard let current = input.current else { return .retestSoon("还没有当前线路的评分") }
        let ranked = ScoreRules.rank(input.backups.filter { $0.key != current.key })
        let best = ranked.first
        let plan = SwitchModePlan.plan(mode: input.mode, card: current)
        let recent = Array(input.currentHistory.suffix(plan.strikes))
        let downNow = TargetBoard.failed(current)
        let strikesReady = recent.count >= plan.strikes
        let scoreStrike = strikesReady && recent.allSatisfy { TargetBoard.failed($0) }
        let held = input.manualHoldUntil.map { input.now < $0 } ?? false
        let pinned = input.pinnedKey == current.key
        let protectedChoice = held || pinned
        var gapLongEnough = false
        if let best, let since = input.gapSince, current.score + config.gapPoints <= best.score {
            gapLongEnough = input.now.timeIntervalSince(since) >= config.gapSeconds
        }
        let allCandidates = [current] + input.backups
        let anyUsable = allCandidates.contains { !TargetBoard.failed($0) }
        if !anyUsable {
            return .retestSoon("线路都不通，本地网络正常，每分钟重测")
        }
        let usableBackups = ranked.filter { backup in
            guard !TargetBoard.failed(backup) else { return false }
            if input.mode == .smart, let avoid = input.avoidClient, let until = input.avoidUntil, input.now < until, backup.key.clientID == avoid {
                return ranked.contains { $0.key.clientID != avoid && !TargetBoard.failed($0) }
            }
            return true
        }
        let chosen = usableBackups.first
        let burst = input.autoSwitchTimes.filter { input.now.timeIntervalSince($0) <= config.burstWindow }.count
        if burst >= config.burstLimit {
            if let best = chosen, ScoreRules.better(best, current) {
                return .switchTo(best.key, "10 分钟内已自动切换 \(burst) 次，全量重测后改走目前分数最高的\(best.label)")
            }
            return .retestSoon("10 分钟内切换已达 \(burst) 次，检测间隔放慢到 2 分钟")
        }
        let smartCooling = input.mode == .smart && !TargetBoard.allDown(current)
        let gap = smartCooling ? max(config.minSwitchGap, 180) : config.minSwitchGap
        if let last = input.lastAutoSwitchAt, input.now.timeIntervalSince(last) < gap {
            if input.mode != .smart || input.now.timeIntervalSince(last) < 600 {
                return .hold("距离上次自动切换还不到 3 分钟")
            }
        }
        if scoreStrike {
            guard let best = chosen, clearlyBetter(best, than: current, smartPartial: input.mode == .smart && !TargetBoard.allDown(current)) else {
                return .retestSoon("当前线路不行，备用线路也没有明显更好，先不切")
            }
            if protectedChoice && !downNow {
                return .hold("手动选择尚未到期，当前线路还没到断开")
            }
            return .switchTo(best.key, "连续 \(plan.strikes) 次有至少 5 个目标不通，改走\(best.label)（\(best.score) 分）")
        }
        if gapLongEnough && !protectedChoice, let best = chosen, clearlyBetter(best, than: current, smartPartial: false) {
            return .switchTo(best.key, "当前线路比\(best.label)低了 \(best.score - current.score) 分，并已持续 2 分钟")
        }
        if protectedChoice && downNow {
            return .hold("当前线路分数偏低，再确认一次后才会自动换")
        }
        return .hold(current.band == "通" ? "当前线路评分 \(current.score)" : "当前线路评分 \(current.score)，继续观察")
    }

    public static func due(
        isCurrent: Bool,
        lastCheck: Date?,
        now: Date,
        force: Bool,
        slowed: Bool,
        allDown: Bool,
        config: HealthConfig = .standard,
        currentInterval: TimeInterval? = nil
    ) -> Bool {
        if force || lastCheck == nil { return true }
        let elapsed = now.timeIntervalSince(lastCheck ?? now)
        if allDown { return elapsed >= config.allDownInterval }
        if slowed { return elapsed >= config.slowInterval }
        let currentGap = currentInterval ?? config.currentInterval
        return elapsed >= (isCurrent ? currentGap : config.backupInterval)
    }

    private static func clearlyBetter(_ backup: Scorecard, than current: Scorecard, smartPartial: Bool) -> Bool {
        guard !TargetBoard.failed(backup) else { return false }
        let moreTargets = !backup.sites.isEmpty && !current.sites.isEmpty && TargetBoard.upCount(backup.sites) > TargetBoard.upCount(current.sites)
        let higher = backup.score > current.score
        if smartPartial {
            return moreTargets || backup.score >= current.score + 25
        }
        return higher || moreTargets
    }
}

public enum ParallelWork {
    /// Private pool so a caller already on the global queue can wait without starving these workers.
    private static let queue = DispatchQueue(label: "huanxian.parallel", attributes: .concurrent)

    /// Runs work with at most `limit` items at a time. Completion order is not sorted; callers key results themselves.
    public static func run<T, U>(items: [T], limit: Int, _ body: @escaping (T) -> U) -> [U] {
        let width = max(1, limit)
        if items.isEmpty { return [] }
        let bag = WorkBag<U>(count: items.count)
        let group = DispatchGroup()
        for _ in 0..<min(width, items.count) {
            group.enter()
            queue.async {
                defer { group.leave() }
                while true {
                    guard let current = bag.next(limit: items.count) else { return }
                    bag.append(body(items[current]))
                }
            }
        }
        group.wait()
        return bag.items
    }
}

private final class WorkBag<U> {
    private let lock = NSLock()
    private var index = 0
    private var storage: [U] = []

    init(count: Int) {}

    func next(limit: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        if index >= limit { return nil }
        let current = index
        index += 1
        return current
    }

    func append(_ value: U) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var items: [U] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
