import Foundation

public struct NetworkServiceOrder: Equatable {
    public var name: String
    public var hardware: String
    public var device: String
    public var disabled: Bool

    public init(name: String, hardware: String, device: String, disabled: Bool) {
        self.name = name
        self.hardware = hardware
        self.device = device
        self.disabled = disabled
    }
}

public struct PrimaryNetwork: Equatable {
    public var interfaceName: String
    public var serviceID: String

    public init(interfaceName: String, serviceID: String) {
        self.interfaceName = interfaceName
        self.serviceID = serviceID
    }
}

public enum NetworkServicePick {
    /// `scutil` dictionary text from `State:/Network/Global/IPv4`.
    public static func primary(from text: String) -> PrimaryNetwork {
        PrimaryNetwork(interfaceName: value("PrimaryInterface", text), serviceID: value("PrimaryService", text))
    }

    /// `networksetup -listnetworkserviceorder`.
    public static func order(from text: String) -> [NetworkServiceOrder] {
        var rows: [NetworkServiceOrder] = []
        var pendingName = ""
        var pendingDisabled = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("(Hardware Port:") {
                guard !pendingName.isEmpty else { continue }
                let hardware = slice(line, key: "Hardware Port:")
                let device = slice(line, key: "Device:")
                rows.append(NetworkServiceOrder(name: pendingName, hardware: hardware, device: device, disabled: pendingDisabled))
                pendingName = ""
                continue
            }
            if line.hasPrefix("("), let close = line.firstIndex(of: ")") {
                var name = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                var disabled = false
                if name.hasPrefix("*") {
                    disabled = true
                    name = String(name.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                pendingName = name
                pendingDisabled = disabled
                continue
            }
        }
        return rows
    }

    /// Devices that currently have an IPv4 address.
    public static func ipv4Devices(from ifconfig: String) -> Set<String> {
        var devices: Set<String> = []
        var current = ""
        for raw in ifconfig.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if !line.hasPrefix("\t") && !line.hasPrefix(" ") {
                current = line.split(separator: ":").first.map(String.init) ?? ""
                continue
            }
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "inet", !current.isEmpty {
                devices.insert(current)
            }
        }
        return devices
    }

    /// Prefer the primary physical interface. A `utun` primary falls back to a physical service that has IPv4.
    public static func choose(primary: PrimaryNetwork, order: [NetworkServiceOrder], ipv4Devices: Set<String>) -> String? {
        let physicalPrimary = !primary.interfaceName.isEmpty && !primary.interfaceName.lowercased().hasPrefix("utun")
        if physicalPrimary, let match = order.first(where: { !$0.disabled && $0.device == primary.interfaceName && !isVirtual($0) }) {
            return match.name
        }
        let candidates = order.filter { !$0.disabled && !isVirtual($0) && !$0.device.isEmpty }
        if let routed = candidates.first(where: { ipv4Devices.contains($0.device) }) {
            return routed.name
        }
        return candidates.first?.name
    }

    public static func readbackFailure(live: SystemView?, port: Int, service: String) -> String {
        let shown = live.map(StatusText.systemProxy) ?? ""
        if shown.isEmpty {
            return "系统代理未开启（空），写入的网络服务是 \(service)，不是 127.0.0.1:\(port)。"
        }
        return "scutil 读回是 \(shown)，不是 127.0.0.1:\(port)。写入的网络服务是 \(service)。"
    }

    private static func isVirtual(_ service: NetworkServiceOrder) -> Bool {
        let blob = (service.name + " " + service.hardware + " " + service.device).lowercased()
        if blob.contains("thunderbolt bridge") || service.device.lowercased().hasPrefix("bridge") { return true }
        if blob.contains("shadowrocket") || blob.contains("macpacket") { return true }
        if service.device.lowercased().hasPrefix("utun") { return true }
        return false
    }

    private static func value(_ key: String, _ text: String) -> String {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == key { return parts[1] }
        }
        return ""
    }

    private static func slice(_ line: String, key: String) -> String {
        guard let range = line.range(of: key) else { return "" }
        var rest = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if let comma = rest.firstIndex(of: ",") {
            rest = String(rest[..<comma])
        }
        if rest.hasSuffix(")") { rest.removeLast() }
        return rest.trimmingCharacters(in: .whitespaces)
    }
}
