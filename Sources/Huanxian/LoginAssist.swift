import Foundation
import HuanxianCore

#if canImport(AppKit) && canImport(ApplicationServices)
import AppKit
import ApplicationServices

/// Fills a login window from values already loaded out of the keychain.
/// The element names come from login-forms.json. The real 极连云 window has not been verified on this build.
final class AccessibilityLoginFiller: LoginFilling {
    func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func promptForTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func fill(client: String, username: String, password: String) -> String? {
        guard isTrusted() else {
            promptForTrust()
            return "还没有辅助功能权限"
        }
        let spec = LoginFormStore.spec(for: client)
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.localizedName?.contains(spec.windowTitle) == true || $0.localizedName == spec.windowTitle
        }
        guard let pid = apps.first?.processIdentifier else {
            return "没有找到标题包含「\(spec.windowTitle)」的窗口。元素名称可以改 login-forms.json，这一步仍待在 Mac 上验证。"
        }
        let app = AXUIElementCreateApplication(pid)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement] else {
            return "读不到登录窗口。待验证。"
        }
        for window in list {
            if setValue(username, label: spec.usernameLabel, in: window),
               setValue(password, label: spec.passwordLabel, in: window) {
                _ = press(label: spec.submitLabel, in: window)
                return nil
            }
        }
        return "没有按配置找到账号或密码框。待验证。"
    }

    private func setValue(_ value: String, label: String, in element: AXUIElement) -> Bool {
        guard let field = find(role: kAXTextFieldRole as String, label: label, in: element)
            ?? find(role: kAXTextAreaRole as String, label: label, in: element) else { return false }
        return AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, value as CFString) == .success
    }

    private func press(label: String, in element: AXUIElement) -> Bool {
        guard let button = find(role: kAXButtonRole as String, label: label, in: element) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    private func find(role: String, label: String, in element: AXUIElement) -> AXUIElement? {
        var roleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
        var description: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &description)
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        let text = (description as? String) ?? (title as? String) ?? ""
        if (roleValue as? String) == role && text.contains(label) {
            return element
        }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return nil }
        for child in list {
            if let found = find(role: role, label: label, in: child) { return found }
        }
        return nil
    }
}

enum LoginFormStore {
    static func spec(for client: String) -> LoginFormSpec {
        let url = AppPaths.resolve().root.appendingPathComponent("login-forms.json")
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: LoginFormSpec].self, from: data),
              let spec = map[client] else {
            return LoginFormSpec.jilianyunPlaceholder
        }
        return spec
    }
}
#endif
