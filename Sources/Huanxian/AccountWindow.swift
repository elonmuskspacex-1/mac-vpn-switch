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
    var loadShared: () -> [SharedSubscriptionPublic] = { [] }
    var onSaveShared: (String?, String, String, [String]) -> String? = { _, _, _, _ in nil }
    var onDeleteShared: (String) -> String? = { _ in nil }
    var onInspect: (String) -> String = { _ in "" }
    var onPreview: (String) -> ImportPreview? = { _ in nil }
    var onConfirmImport: (String) -> String = { _ in "" }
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
        rows.addArrangedSubview(sharedSection())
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

    private func sharedSection() -> NSView {
        let title = NSTextField(labelWithString: "通用订阅")
        title.font = NSFont.boldSystemFont(ofSize: 14)
        let hint = NSTextField(wrappingLabelWithString: "一条订阅可以同时给 mihomo 和小火箭。拉取时不走系统代理。导入前会先确认。mihomo 会先备份配置，并把订阅下载设为直连。")
        hint.preferredMaxLayoutWidth = 580
        let name = NSTextField(string: "")
        name.placeholderString = "名称"
        name.identifier = NSUserInterfaceItemIdentifier("shared-new-name")
        let url = NSTextField(string: "")
        url.placeholderString = "订阅链接"
        url.identifier = NSUserInterfaceItemIdentifier("shared-new-url")
        let clash = NSButton(checkboxWithTitle: "mihomo", target: nil, action: nil)
        clash.identifier = NSUserInterfaceItemIdentifier("shared-new-clash")
        clash.state = .on
        let rocket = NSButton(checkboxWithTitle: "小火箭", target: nil, action: nil)
        rocket.identifier = NSUserInterfaceItemIdentifier("shared-new-rocket")
        rocket.state = .on
        let save = NSButton(title: "保存通用订阅", target: self, action: #selector(saveSharedNew))
        save.bezelStyle = .rounded
        let box = NSStackView()
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 4
        box.addArrangedSubview(title)
        box.addArrangedSubview(hint)
        box.addArrangedSubview(row(name, url, save))
        box.addArrangedSubview(row(clash, rocket))
        for item in loadShared() {
            box.addArrangedSubview(sharedRow(item))
        }
        return box
    }

    private func sharedRow(_ item: SharedSubscriptionPublic) -> NSView {
        let notice = item.notice.isEmpty ? "" : "  \(item.notice)"
        let title = NSTextField(labelWithString: "\(item.label)  \(item.mask)  \(item.nodes) 个节点  \(item.remaining)  \(item.expire)\(notice)")
        let clash = NSButton(checkboxWithTitle: "mihomo", target: nil, action: nil)
        clash.identifier = NSUserInterfaceItemIdentifier("shared-\(item.id)-clash")
        clash.state = item.clients.contains("clash") ? .on : .off
        let rocket = NSButton(checkboxWithTitle: "小火箭", target: nil, action: nil)
        rocket.identifier = NSUserInterfaceItemIdentifier("shared-\(item.id)-rocket")
        rocket.state = item.clients.contains("shadowrocket") ? .on : .off
        let url = NSTextField(string: "")
        url.placeholderString = "留空则不更换链接"
        url.identifier = NSUserInterfaceItemIdentifier("shared-\(item.id)-url")
        let save = NSButton(title: "保存分配", target: self, action: #selector(saveSharedExisting(_:)))
        save.identifier = NSUserInterfaceItemIdentifier(item.id)
        save.bezelStyle = .rounded
        let inspect = NSButton(title: "查看流量", target: self, action: #selector(inspectShared(_:)))
        inspect.identifier = NSUserInterfaceItemIdentifier(item.id)
        inspect.bezelStyle = .rounded
        let bring = NSButton(title: "导入", target: self, action: #selector(importShared(_:)))
        bring.identifier = NSUserInterfaceItemIdentifier(item.id)
        bring.bezelStyle = .rounded
        let remove = NSButton(title: "删除", target: self, action: #selector(deleteShared(_:)))
        remove.identifier = NSUserInterfaceItemIdentifier(item.id)
        remove.bezelStyle = .rounded
        let box = NSStackView(views: [title, row(clash, rocket, url), row(save, inspect, bring, remove)])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 4
        return box
    }

    private func selectedClients(prefix: String) -> [String] {
        var chosen: [String] = []
        if checkboxOn("\(prefix)-clash") { chosen.append("clash") }
        if checkboxOn("\(prefix)-rocket") { chosen.append("shadowrocket") }
        return chosen
    }

    private func checkboxOn(_ identifier: String) -> Bool {
        guard let button = findButton(identifier, in: rows) else { return false }
        return button.state == .on
    }

    private func findButton(_ identifier: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == identifier { return button }
        for child in view.subviews {
            if let found = findButton(identifier, in: child) { return found }
        }
        return nil
    }

    @objc private func saveSharedNew() {
        guard let name = field("shared-new-name"), let url = field("shared-new-url") else { return }
        note.stringValue = onSaveShared(nil, name.stringValue, url.stringValue, selectedClients(prefix: "shared-new")) ?? "通用订阅已写入钥匙串"
        reload()
    }

    @objc private func saveSharedExisting(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let name = loadShared().first(where: { $0.id == id })?.label,
              let url = field("shared-\(id)-url") else { return }
        note.stringValue = onSaveShared(id, name, url.stringValue, selectedClients(prefix: "shared-\(id)")) ?? "分配已更新"
        reload()
    }

    @objc private func inspectShared(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        note.stringValue = onInspect(id)
        reload()
    }

    @objc private func deleteShared(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        note.stringValue = onDeleteShared(id) ?? "已从钥匙串删除"
        reload()
    }

    @objc private func importShared(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let preview = onPreview(id) else {
            note.stringValue = "没有这条订阅"
            return
        }
        let alert = NSAlert()
        alert.messageText = "导入「\(preview.label)」？"
        alert.informativeText = preview.lines.joined(separator: "\n")
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            note.stringValue = onConfirmImport(id)
            reload()
        }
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
