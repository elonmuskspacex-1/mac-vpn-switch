import Foundation

/// Nine independent targets. GitHub, Telegram, and Cursor each count once, and only when every address in that target is up.
public enum TargetBoard {
    public static let count = 9
    public static let failAt = 5

    public static func upCount(_ sites: [SiteOutcome]) -> Int {
        var up = 0
        if groupUp(sites, .google) { up += 1 }
        if groupUp(sites, .youtube) { up += 1 }
        if pairUp(sites, "github", "github-api") { up += 1 }
        if pairUp(sites, "telegram-api", "telegram-web") { up += 1 }
        if idUp(sites, "chatgpt") { up += 1 }
        if idUp(sites, "claude") { up += 1 }
        if idUp(sites, "grok") { up += 1 }
        if idUp(sites, "gemini") { up += 1 }
        if pairUp(sites, "cursor", "cursor-api") { up += 1 }
        return up
    }

    public static func downCount(_ sites: [SiteOutcome]) -> Int {
        guard !sites.isEmpty else { return 0 }
        return count - upCount(sites)
    }

    /// A card with no site rows is an older saved score. Fall back to the stored score.
    public static func failed(_ card: Scorecard) -> Bool {
        if card.sites.isEmpty { return card.score < 60 }
        return downCount(card.sites) >= failAt
    }

    public static func allDown(_ card: Scorecard) -> Bool {
        if card.sites.isEmpty { return card.score <= 0 }
        return upCount(card.sites) == 0
    }

    /// Fewer than 5 targets down stays at or above 68. Five or more drops below 60.
    public static func score(up: Int) -> Int {
        let down = max(0, count - up)
        if down <= 4 { return 100 - down * 8 }
        return max(0, Int((55.0 * Double(count - down) / 4.0).rounded()))
    }

    private static func groupUp(_ sites: [SiteOutcome], _ group: SiteGroup) -> Bool {
        let rows = sites.filter { $0.group == group }
        return !rows.isEmpty && rows.allSatisfy(\.up)
    }

    private static func idUp(_ sites: [SiteOutcome], _ id: String) -> Bool {
        sites.contains { $0.id == id && $0.up }
    }

    private static func pairUp(_ sites: [SiteOutcome], _ left: String, _ right: String) -> Bool {
        idUp(sites, left) && idUp(sites, right)
    }
}

public enum SwitchMode: String, Codable, Equatable, CaseIterable {
    case steady
    case standard
    case fast
    case smart

    public var title: String {
        switch self {
        case .steady: return "稳健"
        case .standard: return "标准"
        case .fast: return "极速"
        case .smart: return "智能"
        }
    }

    public static func parse(_ raw: String?) -> SwitchMode {
        SwitchMode(rawValue: raw ?? "") ?? .standard
    }
}

public struct ModePlan: Equatable {
    public var strikes: Int
    public var interval: TimeInterval

    public init(strikes: Int, interval: TimeInterval) {
        self.strikes = strikes
        self.interval = interval
    }
}

public enum SwitchModePlan {
    public static func plan(mode: SwitchMode, card: Scorecard?) -> ModePlan {
        switch mode {
        case .fast: return ModePlan(strikes: 2, interval: 5)
        case .standard: return ModePlan(strikes: 3, interval: 20)
        case .steady: return ModePlan(strikes: 5, interval: 45)
        case .smart:
            if let card, TargetBoard.allDown(card) {
                return ModePlan(strikes: 3, interval: 20)
            }
            return ModePlan(strikes: 5, interval: 45)
        }
    }
}
