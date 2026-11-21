import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class AccountWindowController: NSObject {
    let window: NSWindow
    var onSave: (String, SecretKind, String) -> String? = { _, _, _ in nil }
    var onDelete: (String, SecretKind) -> String? = { _, _ in nil }
    var onDiscover: () -> [SubscriptionProposal] = { [] }
    var onConfirm: (Int) -> String? = { _ in nil }
    var onRefresh: () -> String = { "" }
    var onRelogin: () -> String = { "" }
    var loadDisplay: () -> [SecretDisplay] = { [] }
    private let rows = NSStackView()
    private let note = NSTextField(wrappingLabelWithString: "")
    private var proposals: [SubscriptionProposal] = []

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "账号与订阅"
        window.isReleasedWhenClosed = false
        super.init()
        let content = NSView()
        window.contentView = content
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8
        rows.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        rows.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rows.topAnchor.constraint(equalTo: content.topAnchor),
        ])
        note.preferredMaxLayoutWidth = 580
        note.maximumNumberOfLines = 0
    }

    func show() {
        reload()
        window.center()
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    func reload() {
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rows.addArrangedSubview(NSTextField(wrappingLabelWithString: "订阅和密码只写入系统钥匙串（com.huanxian.app）。这里只显示是否已保存和遮罩，不会把全文放进配置、日志或本机接口。"))
        for item in loadDisplay() {
            rows.addArrangedSubview(block(item))
        }
        let discover = NSButton(title: "查找本机 mihomo 订阅", target: self, action: #selector(discover))
        discover.bezelStyle = .rounded
        let refresh = NSButton(title: "更新已保存的订阅", target: self, action: #selector(refreshNow))
        refresh.bezelStyle = .rounded
        let relogin = NSButton(title: "重新登录极连云", target: self, action: #selector(relogin))
        relogin.bezelStyle = .rounded
        rows.addArrangedSubview(row(discover, refresh, relogin))
        rows.addArrangedSubview(note)
    }

    private func block(_ item: SecretDisplay) -> NSView {
        let title = NSTextField(labelWithString: item.label)
        title.font = NSFont.boldSystemFont(ofSize: 14)
        let subscription = NSTextField(string: "")
        subscription.placeholderString = item.subscriptionSaved ? item.subscriptionMask : "订阅链接"
        let username = NSTextField(string: "")
        username.placeholderString = item.usernameSaved ? item.usernameMask : "账号"
        let password = NSSecureTextField(string: "")
        password.placeholderString = item.passwordSaved ? "密码已保存" : "密码"
        let saveSub = NSButton(title: "保存订阅", target: self, action: #selector(saveSubscription(_:)))
        saveSub.identifier = NSUserInterfaceItemIdentifier(item.client)
        saveSub.tag = 1
        saveSub.bezelStyle = .rounded
        let saveAccount = NSButton(title: "保存账号密码", target: self, action: #selector(saveAccount(_:)))
        saveAccount.identifier = NSUserInterfaceItemIdentifier(item.client)
        saveAccount.bezelStyle = .rounded
        let remove = NSButton(title: "删除已存内容", target: self, action: #selector(removeSaved(_:)))
        remove.identifier = NSUserInterfaceItemIdentifier(item.client)
        remove.bezelStyle = .rounded
        subscription.identifier = NSUserInterfaceItemIdentifier(item.client + ".subscription")
        username.identifier = NSUserInterfaceItemIdentifier(item.client + ".username")
        password.identifier = NSUserInterfaceItemIdentifier(item.client + ".password")
        let box = NSStackView(views: [
            title,
            row(subscription, saveSub),
            row(username, password, saveAccount, remove),
        ])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 4
        return box
    }

    private func row(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 6
        return stack
    }

    @objc private func saveSubscription(_ sender: NSButton) {
        guard let client = sender.identifier?.rawValue,
              let field = field(client + ".subscription") else { return }
        note.stringValue = onSave(client, .subscription, field.stringValue) ?? "订阅已写入钥匙串"
        field.stringValue = ""
        reload()
    }

    @objc private func saveAccount(_ sender: NSButton) {
        guard let client = sender.identifier?.rawValue,
              let name = field(client + ".username"),
              let password = field(client + ".password") else { return }
        var messages: [String] = []
        if !name.stringValue.isEmpty, let error = onSave(client, .username, name.stringValue) { messages.append(error) }
        if !password.stringValue.isEmpty, let error = onSave(client, .password, password.stringValue) { messages.append(error) }
        note.stringValue = messages.isEmpty ? "账号密码已写入钥匙串" : messages.joined(separator: " ")
        name.stringValue = ""
        password.stringValue = ""
        reload()
    }

    @objc private func removeSaved(_ sender: NSButton) {
        guard let client = sender.identifier?.rawValue else { return }
        _ = onDelete(client, .subscription)
        _ = onDelete(client, .username)
        _ = onDelete(client, .password)
        note.stringValue = "已从钥匙串删除"
        reload()
    }

    @objc private func discover() {
        proposals = onDiscover()
        if proposals.isEmpty {
            note.stringValue = "没有从本机 mihomo 配置里找到 proxy-providers 订阅。小火箭和极连云没有公开、可靠的读取方式，请手动粘贴。"
            return
        }
        let alert = NSAlert()
        alert.messageText = "保存这些订阅到钥匙串？"
        alert.informativeText = proposals.map(\.mask).joined(separator: "\n") + "\n\n只显示主机名。确认后才写入钥匙串。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            var errors: [String] = []
            for proposal in proposals {
                if let error = onConfirm(proposal.id) { errors.append(error) }
            }
            note.stringValue = errors.isEmpty ? "已按你的确认写入钥匙串" : errors.joined(separator: " ")
            reload()
        }
    }

    @objc private func refreshNow() { note.stringValue = onRefresh() }
    @objc private func relogin() { note.stringValue = onRelogin() }

    private func field(_ identifier: String) -> NSTextField? {
        find(identifier, in: rows)
    }

    private func find(_ identifier: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.identifier?.rawValue == identifier { return field }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        return nil
    }
}
#endif
