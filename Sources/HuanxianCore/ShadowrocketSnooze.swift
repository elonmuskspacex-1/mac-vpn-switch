import Foundation

public struct ShadowrocketSnooze: Codable, Equatable {
    public var active: Bool
    public var resumeAt: Date?
    public var minutes: Int
    /// True when the user switched to another line while Shadowrocket was snoozed.
    public var switchedAway: Bool

    public init(active: Bool = false, resumeAt: Date? = nil, minutes: Int = 0, switchedAway: Bool = false) {
        self.active = active
        self.resumeAt = resumeAt
        self.minutes = minutes
        self.switchedAway = switchedAway
    }

    public static let idle = ShadowrocketSnooze()

    public func remainingSeconds(now: Date) -> Int {
        guard active, let resumeAt else { return 0 }
        return max(0, Int(resumeAt.timeIntervalSince(now).rounded(.up)))
    }
}

public enum SnoozePlan {
    public static let presets = [10, 30, 60]

    public static func minutes(_ raw: Int) -> Int? {
        guard (1...24 * 60).contains(raw) else { return nil }
        return raw
    }

    /// Start the VPN again only when the user did not move to another line during the snooze.
    public static func shouldStart(snooze: ShadowrocketSnooze, currentClient: String) -> Bool {
        guard snooze.active else { return false }
        if snooze.switchedAway { return false }
        if !currentClient.isEmpty && currentClient != "shadowrocket" { return false }
        return true
    }
}
