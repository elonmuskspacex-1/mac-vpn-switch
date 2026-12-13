import Foundation
#if canImport(Security)
import Security
#endif

public enum SecretKind: String, Codable, Equatable {
    case subscription
    case username
    case password
}

public enum SecretAccount {
    public static let service = "com.huanxian.app"
    public static let clients = ["clash", "shadowrocket", "jilianyun"]

    public static func key(client: String, kind: SecretKind) -> String? {
        guard clients.contains(client) else { return nil }
        return "\(client).\(kind.rawValue)"
    }
}

public protocol SecretStoring: AnyObject {
    func save(account: String, value: String) throws
    func load(account: String) -> String?
    func delete(account: String)
    func contains(account: String) -> Bool
}

public enum SecretMask {
    /// Host only. Path, query, userinfo and fragments are omitted so a token in the link is not shown.
    public static func subscription(_ value: String) -> String {
        guard let parts = URL(string: value), let host = parts.host, !host.isEmpty, let scheme = parts.scheme, !scheme.isEmpty else {
            return "已保存"
        }
        if parts.user != nil || parts.password != nil { return "已保存" }
        return "\(scheme)://\(host)/…"
    }

    public static func username(_ value: String) -> String {
        guard let first = value.first else { return "已保存" }
        return String(first) + "•••"
    }

    public static func password(_ value: String) -> String {
        value.isEmpty ? "" : "••••••••"
    }
}

public struct SecretPresence: Codable, Equatable {
    public var client: String
    public var label: String
    public var subscriptionSaved: Bool
    public var usernameSaved: Bool
    public var passwordSaved: Bool

    public init(client: String, label: String, subscriptionSaved: Bool, usernameSaved: Bool, passwordSaved: Bool) {
        self.client = client
        self.label = label
        self.subscriptionSaved = subscriptionSaved
        self.usernameSaved = usernameSaved
        self.passwordSaved = passwordSaved
    }
}

public struct SecretDisplay: Equatable {
    public var client: String
    public var label: String
    public var subscriptionSaved: Bool
    public var subscriptionMask: String
    public var usernameSaved: Bool
    public var usernameMask: String
    public var passwordSaved: Bool
}

public enum SecretBook {
    public static func presence(store: SecretStoring) -> [SecretPresence] {
        SecretAccount.clients.map { client in
            SecretPresence(
                client: client,
                label: ClientCatalog.label(for: client, in: ClientCatalog.defaults(vpnCtlPath: "")),
                subscriptionSaved: saved(store, client, .subscription),
                usernameSaved: saved(store, client, .username),
                passwordSaved: saved(store, client, .password)
            )
        }
    }

    public static func display(store: SecretStoring) -> [SecretDisplay] {
        SecretAccount.clients.map { client in
            let subscription = value(store, client, .subscription)
            let username = value(store, client, .username)
            let password = value(store, client, .password)
            return SecretDisplay(
                client: client,
                label: ClientCatalog.label(for: client, in: ClientCatalog.defaults(vpnCtlPath: "")),
                subscriptionSaved: subscription != nil,
                subscriptionMask: subscription.map(SecretMask.subscription) ?? "",
                usernameSaved: username != nil,
                usernameMask: username.map(SecretMask.username) ?? "",
                passwordSaved: password != nil
            )
        }
    }

    public static func save(store: SecretStoring, client: String, kind: SecretKind, value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "内容是空的" }
        guard let account = SecretAccount.key(client: client, kind: kind) else { return "不认识这个客户端" }
        if kind == .subscription, URL(string: trimmed)?.host == nil {
            return "订阅需要是带主机名的链接"
        }
        do {
            try store.save(account: account, value: trimmed)
            return nil
        } catch {
            return "钥匙串写入失败"
        }
    }

    public static func delete(store: SecretStoring, client: String, kind: SecretKind) -> String? {
        guard let account = SecretAccount.key(client: client, kind: kind) else { return "不认识这个客户端" }
        store.delete(account: account)
        return nil
    }

    private static func saved(_ store: SecretStoring, _ client: String, _ kind: SecretKind) -> Bool {
        guard let account = SecretAccount.key(client: client, kind: kind) else { return false }
        return store.contains(account: account)
    }

    private static func value(_ store: SecretStoring, _ client: String, _ kind: SecretKind) -> String? {
        guard let account = SecretAccount.key(client: client, kind: kind) else { return nil }
        return store.load(account: account)
    }
}

public final class MemorySecretStore: SecretStoring {
    private var values: [String: String] = [:]

    public init() {}

    public func save(account: String, value: String) throws {
        values[account] = value
    }

    public func load(account: String) -> String? {
        values[account]
    }

    public func delete(account: String) {
        values.removeValue(forKey: account)
    }

    public func contains(account: String) -> Bool {
        values[account] != nil
    }
}

#if canImport(Security)
public final class KeychainSecretStore: SecretStoring {
    public init() {}

    public func save(account: String, value: String) throws {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SecretAccount.service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess { throw KeychainError(status: status) }
    }

    public func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SecretAccount.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SecretAccount.service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func contains(account: String) -> Bool {
        load(account: account) != nil
    }
}

private struct KeychainError: Error {
    var status: OSStatus
}
#endif

public enum ProviderURLScan {
    /// Pulls `url:` values that sit under a `proxy-providers` block. Other links are ignored.
    public static func subscriptionURLs(in text: String) -> [String] {
        var urls: [String] = []
        var inProviders = false
        var providerIndent = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxy-providers:" || trimmed.hasPrefix("proxy-providers:") {
                inProviders = true
                providerIndent = indent
                continue
            }
            if inProviders && indent <= providerIndent && trimmed.hasSuffix(":") && !trimmed.hasPrefix("url:") {
                inProviders = false
            }
            guard inProviders, trimmed.hasPrefix("url:") else { continue }
            var value = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") || value.hasPrefix("'") {
                let quote = value.removeFirst()
                if let end = value.firstIndex(of: quote) {
                    value = String(value[..<end])
                }
            } else if let comment = value.firstIndex(of: "#") {
                value = String(value[..<comment]).trimmingCharacters(in: .whitespaces)
            }
            let url = value
            if URL(string: url)?.host != nil { urls.append(url) }
        }
        var seen: [String] = []
        for url in urls where !seen.contains(url) { seen.append(url) }
        return seen
    }
}

public enum MihomoConfigLocations {
    public static func candidates(home: String) -> [String] {
        let root = URL(fileURLWithPath: home, isDirectory: true)
        return [
            root.appendingPathComponent(".config/mihomo/config.yaml").path,
            root.appendingPathComponent("Library/Application Support/mihomo/config.yaml").path,
            root.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml").path,
        ]
    }
}

public struct SubscriptionProposal: Equatable {
    public var id: Int
    public var mask: String
}

public enum RecoveryPolicy {
    public static let cooldown: TimeInterval = 600

    public static func shouldAttempt(allDown: Bool, localUp: Bool, authExpired: Bool, lastAttempt: Date?, now: Date) -> Bool {
        guard localUp else { return false }
        guard allDown || authExpired else { return false }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < cooldown { return false }
        return true
    }
}

public protocol SubscriptionApplying: AnyObject {
    func refreshClashProvider(port: Int, provider: String) -> String?
    func backupAndWriteProviderURL(configPath: String, provider: String, url: String) -> String?
}

public protocol LoginFilling: AnyObject {
    func isTrusted() -> Bool
    func fill(client: String, username: String, password: String) -> String?
}

public struct LoginFormSpec: Codable, Equatable {
    public var windowTitle: String
    public var usernameLabel: String
    public var passwordLabel: String
    public var submitLabel: String

    public init(windowTitle: String, usernameLabel: String, passwordLabel: String, submitLabel: String) {
        self.windowTitle = windowTitle
        self.usernameLabel = usernameLabel
        self.passwordLabel = passwordLabel
        self.submitLabel = submitLabel
    }

    public static let jilianyunPlaceholder = LoginFormSpec(
        windowTitle: "极连云",
        usernameLabel: "账号",
        passwordLabel: "密码",
        submitLabel: "登录"
    )
}

public enum MihomoConfigEdit {
    public static func replacingProviderURL(yaml: String, provider: String, url: String) -> String? {
        let lines = yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var inProviders = false
        var providerIndent = 0
        var inNamed = false
        var namedIndent = 0
        var replaced = false
        var output: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed == "proxy-providers:" {
                inProviders = true
                providerIndent = indent
                inNamed = false
                output.append(line)
                continue
            }
            if inProviders && !trimmed.isEmpty && indent <= providerIndent && trimmed.hasSuffix(":") {
                inProviders = false
                inNamed = false
            }
            if inProviders && trimmed == "\(provider):" {
                inNamed = true
                namedIndent = indent
                output.append(line)
                continue
            }
            if inNamed && !trimmed.isEmpty && indent <= namedIndent {
                inNamed = false
            }
            if inNamed && trimmed.hasPrefix("url:") {
                let prefix = String(line.prefix { $0 == " " })
                output.append("\(prefix)url: \"\(url)\"")
                replaced = true
                continue
            }
            output.append(line)
        }
        return replaced ? output.joined(separator: "\n") : nil
    }
}
