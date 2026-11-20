import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit
import UserNotifications
#if canImport(ServiceManagement)
import ServiceManagement
#endif

enum MacNotifications {
    static func prepare() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func deliver(_ events: [AppEvent]) {
        guard !events.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for event in events {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            center.add(UNNotificationRequest(identifier: event.key, content: content, trigger: nil))
        }
    }
}

enum MacLoginItem {
    static func apply(enabled: Bool, binary: String) -> String {
        if #available(macOS 13.0, *) {
            if let message = serviceManagement(enabled: enabled) {
                return message
            }
        }
        return launchAgent(enabled: enabled, binary: binary)
    }

    @available(macOS 13.0, *)
    private static func serviceManagement(enabled: Bool) -> String? {
        #if canImport(ServiceManagement)
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            return nil
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return "已用系统登录项"
        case .requiresApproval:
            return "请在系统设置 → 通用 → 登录项里允许换线"
        case .notRegistered, .notFound:
            return enabled ? nil : "已关闭开机自启"
        default:
            return enabled ? nil : "已关闭开机自启"
        }
        #else
        return nil
        #endif
    }

    private static func launchAgent(enabled: Bool, binary: String) -> String {
        let url = LaunchAgentSpec.plistURL(home: NSHomeDirectory())
        if !enabled {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = runLaunchctl(["bootout", "gui/\(getuid())", url.path])
                try? FileManager.default.removeItem(at: url)
            }
            return "已关闭开机自启"
        }
        guard !binary.isEmpty else { return "找不到可执行文件，无法设置开机自启" }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try LaunchAgentSpec.plist(binaryPath: binary).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return "写入登录项失败"
        }
        let domain = "gui/\(getuid())"
        _ = runLaunchctl(["bootout", domain, url.path])
        if runLaunchctl(["bootstrap", domain, url.path]) == 0 {
            return "已用 LaunchAgent 开机自启"
        }
        if runLaunchctl(["load", url.path]) == 0 {
            return "已用 LaunchAgent 开机自启"
        }
        return "登录项未能加载"
    }

    private static func runLaunchctl(_ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return 1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}

#endif
