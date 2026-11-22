import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class TopDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class SelectionWindowController: NSObject {
    let window: NSWindow
    var onSwitch: (String) -> Void = { _ in }
    var onUnpause: (String) -> Void = { _ in }
    var onRecheck: () -> Void = {}
    var onClose: () -> Void = {}
    private let progressLabel = NSTextField(wrappingLabelWithString: "正在准备检测")
    private let bar = NSProgressIndicator()
    private let rows = NSStackView()
    private let onlyUp = NSButton(checkboxWithTitle: "只看可用", target: nil, action: nil)
    private let clientFilter = NSPopUpButton()
    private var entries: [SelectionEntry] = []
    private var selectedKey = ""

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "选择线路"
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
        onlyUp.target = self
        onlyUp.action = #selector(rebuild)
        clientFilter.target = self
        clientFilter.action = #selector(rebuild)
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = false
        build()
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func render(entries: [SelectionEntry], done: Int, total: Int, checking: Bool) {
        self.entries = entries
        let safeTotal = max(total, 1)
        let remaining = max(0, safeTotal - done)
        let eta = Int((Double(remaining) * CheckCatalog.requestTimeout / Double(CheckCatalog.concurrency)).rounded())
        if checking && total == 0 {
            progressLabel.stringValue = "正在准备检测"
            bar.doubleValue = 0
        } else if total == 0 || done >= total {
            progressLabel.stringValue = checking ? "正在检测" : "检测完成"
            bar.doubleValue = checking ? 0.05 : 1
        } else {
            progressLabel.stringValue = "正在检测 \(done)/\(total)，约剩 \(eta) 秒"
            bar.doubleValue = Double(done) / Double(safeTotal)
        }
        let names = Set(entries.filter { $0.node == nil }.map(\.label))
        if clientFilter.numberOfItems == 0 || clientFilter.numberOfItems == 1 && !names.isEmpty {
            let selected = clientFilter.titleOfSelectedItem
            clientFilter.removeAllItems()
            clientFilter.addItem(withTitle: "全部客户端")
            for name in names.sorted() {
                clientFilter.addItem(withTitle: name)
            }
            if let selected { clientFilter.selectItem(withTitle: selected) }
        }
        rebuildList()
    }

    private func build() {
        let content = NSView()
        window.contentView = content
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        progressLabel.preferredMaxLayoutWidth = 760
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.widthAnchor.constraint(equalToConstant: 760).isActive = true
        stack.addArrangedSubview(progressLabel)
        stack.addArrangedSubview(bar)
        let hint = NSTextField(wrappingLabelWithString: "单击选中，双击或「切换到选中」才切换。mihomo 能读到节点时会列在客户端下面。暂停的线路可以按恢复。")
        hint.preferredMaxLayoutWidth = 760
        stack.addArrangedSubview(hint)
        stack.addArrangedSubview(row(clientFilter, onlyUp))
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 4
        rows.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 360).isActive = true
        let document = TopDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 4),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -4),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
        ])
        stack.addArrangedSubview(scroll)
        stack.addArrangedSubview(row(
            button("重新检测", #selector(recheck)),
            button("切换到选中", #selector(switchSelected)),
            button("取消", #selector(cancel))
        ))
    }

    @objc private func rebuild() { rebuildList() }

    private func rebuildList() {
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let filter = clientFilter.titleOfSelectedItem ?? "全部客户端"
        var shown = entries
        if filter != "全部客户端" && !filter.isEmpty {
            let clientIDs = Set(entries.filter { $0.node == nil && $0.label == filter }.map(\.clientID))
            shown = shown.filter { clientIDs.contains($0.clientID) || ($0.node == nil && $0.label == filter) }
        }
        if onlyUp.state == .on {
            shown = shown.filter { entry in
                if entry.node != nil { return true }
                if entry.paused { return true }
                if entry.scoreText == "未测" { return true }
                let digits = entry.scoreText.prefix { $0.isNumber }
                return (Int(digits) ?? 0) >= 60
            }
        }
        if shown.isEmpty {
            rows.addArrangedSubview(NSTextField(labelWithString: "没有可显示的线路"))
            return
        }
        for entry in shown {
            let mark = entry.current ? "当前  " : ""
            let title = NSTextField(wrappingLabelWithString: "\(mark)\(entry.label)  \(entry.scoreText)  \(entry.detail)")
            title.preferredMaxLayoutWidth = 620
            title.maximumNumberOfLines = 3
            let line = row(title)
            line.identifier = NSUserInterfaceItemIdentifier(storageKey(entry))
            line.wantsLayer = true
            line.layer?.cornerRadius = 4
            if storageKey(entry) == selectedKey {
                line.layer?.backgroundColor = NSColor.selectedControlColor.cgColor
            }
            let select = NSClickGestureRecognizer(target: self, action: #selector(selectRow(_:)))
            select.numberOfClicksRequired = 1
            line.addGestureRecognizer(select)
            let open = NSClickGestureRecognizer(target: self, action: #selector(openRow(_:)))
            open.numberOfClicksRequired = 2
            line.addGestureRecognizer(open)
            if entry.paused && entry.node == nil {
                let restore = button("恢复", #selector(restoreRow(_:)))
                restore.identifier = NSUserInterfaceItemIdentifier(entry.clientID)
                line.addArrangedSubview(restore)
            }
            rows.addArrangedSubview(line)
        }
    }

    private func storageKey(_ entry: SelectionEntry) -> String {
        if let node = entry.node, !node.isEmpty { return entry.clientID + "\u{1f}" + node }
        return entry.clientID
    }

    private func clientID(from key: String) -> String {
        key.split(separator: "\u{1f}").first.map(String.init) ?? key
    }

    private func row(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        return stack
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    @objc private func recheck() { onRecheck() }
    @objc private func cancel() {
        window.orderOut(nil)
        onClose()
    }
    @objc private func switchSelected() {
        guard !selectedKey.isEmpty else { return }
        onSwitch(clientID(from: selectedKey))
    }
    @objc private func selectRow(_ sender: NSClickGestureRecognizer) {
        guard let key = sender.view?.identifier?.rawValue else { return }
        selectedKey = key
        rebuildList()
    }
    @objc private func openRow(_ sender: NSClickGestureRecognizer) {
        guard let key = sender.view?.identifier?.rawValue else { return }
        selectedKey = key
        onSwitch(clientID(from: key))
    }
    @objc private func restoreRow(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onUnpause(id)
    }
}

extension SelectionWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}
#endif
