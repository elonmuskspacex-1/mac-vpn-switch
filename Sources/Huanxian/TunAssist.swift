import Foundation
import HuanxianCore

#if canImport(AppKit) && canImport(ApplicationServices)
import AppKit
import ApplicationServices
#endif

/// Sends TUN changes. mihomo uses the controller. SwiftGate uses the accessibility checkbox.
final class AppTunActor: TunActing {
    let clash: ClashAPIController

    init(clash: ClashAPIController) {
        self.clash = clash
    }

    func patch(endpoint: MihomoEndpoint, enabled: Bool) -> String {
        let result = clash.setTun(
            port: endpoint.controllerPort,
            unixPath: endpoint.controllerSocket,
            secret: endpoint.secret.isEmpty ? nil : endpoint.secret,
            enabled: enabled
        )
        if result.code == 126 { return "禁止切换" }
        if result.code == 0 { return enabled ? "已打开 TUN" : "已关闭 TUN" }
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? "TUN 开关失败" : detail
    }

    func toggleAccessibility(clientID: String, enabled: Bool) -> String {
        AccessibilityTunToggle.set(clientID: clientID, enabled: enabled)
    }
}

enum AccessibilityTunToggle {
    static func set(clientID: String, enabled: Bool) -> String {
        #if canImport(AppKit) && canImport(ApplicationServices)
        if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let options = [key: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return "系统会弹出辅助功能授权，请点同意。同意后再试一次。"
        }
        let wanted = clientID == "swiftgate" ? "com.shuttle.client" : clientID
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            let bundle = app.bundleIdentifier ?? ""
            let name = app.localizedName ?? ""
            return bundle.hasPrefix(wanted) || name == "SwiftGate"
        }
        guard let pid = apps.first?.processIdentifier else {
            return "没找到 SwiftGate 窗口，请手动开 TUN 模式。"
        }
        let app = AXUIElementCreateApplication(pid)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement] else {
            return "读不到 SwiftGate 窗口，请手动开 TUN 模式。"
        }
        for window in list {
            if let box = findCheckBox(titled: "TUN", in: window) {
                if setChecked(box, enabled) { return enabled ? "已打开 TUN" : "已关闭 TUN" }
            }
        }
        return "没能点到 SwiftGate 的「TUN 模式」，请手动开。"
        #else
        _ = (clientID, enabled)
        return "请在 SwiftGate 里手动开 TUN 模式"
        #endif
    }

    #if canImport(AppKit) && canImport(ApplicationServices)
    private static func setChecked(_ element: AXUIElement, _ enabled: Bool) -> Bool {
        let value = enabled as CFBoolean
        if AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value) == .success {
            return true
        }
        var current: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &current)
        let now = (current as? Bool) ?? false
        if now == enabled { return true }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private static func findCheckBox(titled needle: String, in element: AXUIElement) -> AXUIElement? {
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        var description: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &description)
        let text = ((title as? String) ?? "") + " " + ((description as? String) ?? "")
        if (role as? String) == (kAXCheckBoxRole as String), text.contains(needle) {
            return element
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return nil }
        for child in list {
            if let found = findCheckBox(titled: needle, in: child) { return found }
        }
        return nil
    }
    #endif
}
