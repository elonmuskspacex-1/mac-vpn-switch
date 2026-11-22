import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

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
    private var cards: [Scorecard] = []
    private var pauses: [String: String] = [:]
    private var currentID = ""
    private var selectedID = ""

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
        window.center()
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func render(cards: [Scorecard], done: Int, total: Int, currentID: String, pauses: [String: String] = [:]) {
        self.cards = cards
        self.pauses = pauses
        self.currentID = currentID
        let safeTotal = max(total, 1)
        let remaining = max(0, safeTotal - done)
        let eta = Int((Double(remaining) * CheckCatalog.requestTimeout / Double(CheckCatalog.concurrency)).rounded())
        progressLabel.stringValue = total == 0
            ? "检测完成"
            : "正在检测 \(done)/\(total)，约剩 \(eta) 秒"
        bar.doubleValue = total == 0 ? 1 : Double(done) / Double(safeTotal)
        if clientFilter.numberOfItems == 0 {
            clientFilter.addItem(withTitle: "全部客户端")
            for name in Set(cards.map(\.clientLabel)).sorted() {
                clientFilter.addItem(withTitle: name)
            }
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
        stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "mihomo 能从本机 9090 读到节点时，会逐个节点检测；切换节点会改 mihomo 的当前选择。小火箭和极连云没有可用的节点接口时，按整个客户端检测。悬停色块可看延迟。"))
        stack.addArrangedSubview(row(clientFilter, onlyUp))
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 4
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 360).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 780).isActive = true
        scroll.documentView = rows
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
        var shown = ScoreRules.rank(cards)
        if filter != "全部客户端" && !filter.isEmpty {
            shown = shown.filter { $0.clientLabel == filter }
        }
        if onlyUp.state == .on {
            shown = shown.filter { $0.score >= 60 }
        }
        if shown.isEmpty {
            rows.addArrangedSubview(NSTextField(labelWithString: "还没有检测结果"))
            return
        }
        for (index, card) in shown.enumerated() {
            let recommended = index == 0 ? "推荐  " : ""
            let current = card.key.clientID == currentID && card.key.node == nil ? "当前  " : ""
            let delay = card.averageLatencyMs.map { "\($0) ms" } ?? "—"
            let paused = pauses[card.key.clientID].map { "  \($0)" } ?? ""
            let title = NSTextField(labelWithString: "\(index + 1)  \(recommended)\(current)\(card.clientLabel)  \(card.label)  \(card.score) 分 \(card.band)  \(delay)\(paused)")
            let dots = siteDots(card.sites)
            let line = row(title, dots)
            line.identifier = NSUserInterfaceItemIdentifier(card.key.clientID)
            let click = NSClickGestureRecognizer(target: self, action: #selector(openRow(_:)))
            click.numberOfClicksRequired = 2
            line.addGestureRecognizer(click)
            rows.addArrangedSubview(line)
        }
    }

    private func siteDots(_ sites: [SiteOutcome]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 3
        for site in sites {
            let box = NSTextField(labelWithString: site.up ? "通" : "断")
            box.textColor = site.up ? .systemGreen : .systemRed
            box.toolTip = "\(site.id) \(site.up ? "通" : "断") \(site.latencyMs.map { "\($0) ms" } ?? "")"
            stack.addArrangedSubview(box)
        }
        return stack
    }

    private func row(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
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
        guard !selectedID.isEmpty else { return }
        onSwitch(selectedID)
    }
    @objc private func openRow(_ sender: NSClickGestureRecognizer) {
        guard let id = sender.view?.identifier?.rawValue else { return }
        selectedID = id
        onSwitch(id)
    }
}
#endif
