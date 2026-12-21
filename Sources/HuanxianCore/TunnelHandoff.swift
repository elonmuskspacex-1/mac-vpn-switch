import Foundation

public struct VPNService: Equatable {
    public var id: String
    public var connected: Bool
    public var shadowrocket: Bool

    public init(id: String, connected: Bool, shadowrocket: Bool) {
        self.id = id
        self.connected = connected
        self.shadowrocket = shadowrocket
    }
}

public enum VPNControl {
    public static func listArguments() -> [String] { ["--nc", "list"] }
    public static func stopArguments(_ service: String) -> [String] { ["--nc", "stop", service] }
    public static func startArguments(_ service: String) -> [String] { ["--nc", "start", service] }

    public static func isSafe(_ service: String) -> Bool {
        let trimmed = service.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.count > 180 { return false }
        if trimmed.hasPrefix("-") { return false }
        if trimmed.contains("\n") || trimmed.contains("\0") { return false }
        return true
    }
}

public enum ShadowrocketVPN {
    /// Best-effort fallback when `scutil --nc` cannot see the service. It does not quit the app.
    public static let disconnectURL = "shadowrocket://disconnect"
}

public enum VPNServiceList {
    /// Parses `scutil --nc list`. The service id is the quoted name when present, otherwise the UUID.
    public static func parse(_ text: String) -> [VPNService] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw)
            let connected = line.contains("(Connected)")
            let disconnected = line.contains("(Disconnected)")
            guard connected || disconnected else { return nil }
            let id = quoted(line) ?? uuid(line) ?? ""
            guard VPNControl.isSafe(id) else { return nil }
            let lower = line.lowercased()
            let rocket = lower.contains("shadowrocket") || lower.contains("macpackettunnel")
            return VPNService(id: id, connected: connected, shadowrocket: rocket)
        }
    }

    private static func quoted(_ line: String) -> String? {
        guard let open = line.firstIndex(of: "\""),
              let close = line[line.index(after: open)...].firstIndex(of: "\"") else { return nil }
        let name = String(line[line.index(after: open)..<close])
        return name.isEmpty ? nil : name
    }

    private static func uuid(_ line: String) -> String? {
        let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
        return parts.first { part in
            let pieces = part.split(separator: "-")
            return pieces.count == 5 && pieces.allSatisfy { $0.allSatisfy { $0.isHexDigit } }
        }
    }
}

public enum TunnelHandoff {
    public enum Action: Equatable {
        case none
        case systemVPN(String)
        case urlScheme
        case controller
        case accessibility
        case needController
        case needAccessibility
        case unknown
    }

    public static func isUp(clientID: String, system: SystemView, services: [VPNService]) -> Bool {
        switch clientID {
        case "shadowrocket":
            if services.contains(where: { $0.shadowrocket && $0.connected }) { return true }
            if TunSighting.owner(system: system)?.clientID == "shadowrocket" { return true }
            let packet = system.processes.contains { $0.lowercased().contains("macpacket") }
                || system.records.contains { $0.command.contains("MacPacketTunnel") || $0.name.contains("MacPacket") }
            return packet && system.defaultInterface.lowercased().hasPrefix("utun")
        case "clash", "jilianyun", "swiftgate":
            return TunSighting.owner(system: system)?.clientID == clientID
        default:
            return false
        }
    }

    /// How to turn the current tunnel off. `.none` means it is already off.
    /// autoTun stays out of this: the target is not turned on here.
    public static func plan(clientID: String, system: SystemView, services: [VPNService], canPatch: Bool, canAccessibility: Bool) -> Action {
        guard isUp(clientID: clientID, system: system, services: services) else { return .none }
        switch clientID {
        case "shadowrocket":
            if let service = services.first(where: { $0.shadowrocket && $0.connected && VPNControl.isSafe($0.id) }) {
                return .systemVPN(service.id)
            }
            return .urlScheme
        case "clash", "jilianyun":
            return canPatch ? .controller : .needController
        case "swiftgate":
            return canAccessibility ? .accessibility : .needAccessibility
        default:
            return .unknown
        }
    }

    public static func originalProxy(_ system: SystemView) -> (port: Int, kind: ProxyProtocol)? {
        if system.socksEnabled, system.socksPort > 0 { return (system.socksPort, .socks) }
        if system.httpEnabled, system.httpPort > 0 { return (system.httpPort, .http) }
        if system.httpsEnabled, system.httpsPort > 0 { return (system.httpsPort, .http) }
        return nil
    }
}
