import Foundation

/// The three local clients. Names passed to `vpn_ctl.sh switch` are exactly these raw values.
public enum Line: String, Codable, CaseIterable, Equatable {
    case shadowrocket
    case clash
    case jilianyun

    public var label: String {
        switch self {
        case .shadowrocket: return "小火箭"
        case .clash: return "mihomo"
        case .jilianyun: return "极连云"
        }
    }

    /// Local proxy port. Speed tests connect here and nowhere else.
    public var proxyPort: Int {
        switch self {
        case .shadowrocket: return 1082
        case .clash: return 7890
        case .jilianyun: return 7892
        }
    }

    /// Informational only. The app does not call this port (it may require a secret).
    public var apiPort: Int? {
        switch self {
        case .clash: return 9090
        default: return nil
        }
    }

    public static func label(for id: String) -> String {
        if let line = Line(rawValue: id) { return line.label }
        return id.isEmpty ? "未知" : id
    }

    /// Only these three ids may be passed to `vpn_ctl.sh switch`.
    public static func switchArgs(for client: String) -> [String]? {
        guard let line = Line(rawValue: client) else { return nil }
        return ["switch", line.rawValue]
    }

    public static func next(after id: String) -> Line {
        let all = allCases
        guard let idx = all.firstIndex(where: { $0.rawValue == id }) else { return .shadowrocket }
        return all[(idx + 1) % all.count]
    }
}

public enum SwitchOrigin: String, Codable, Equatable {
    case menu
    case window
    case hotkey
    case cli
    case api
    case auto

    /// Menu, window, and the global hotkey skip cooldown. CLI, API, and auto do not.
    public var respectsGuards: Bool {
        switch self {
        case .cli, .api, .auto: return true
        case .menu, .window, .hotkey: return false
        }
    }

    public var label: String {
        switch self {
        case .menu: return "手动·菜单"
        case .window: return "手动·窗口"
        case .hotkey: return "手动·快捷键"
        case .cli: return "外部·命令行"
        case .api: return "外部·接口"
        case .auto: return "自动"
        }
    }
}

public enum HotkeySpec {
    public static let display = "⌃⌥⌘S"
    public static let summary = "全局快捷键 \(display) 按小火箭 → mihomo → 极连云的顺序切到下一条，记为手动切换。"
}
