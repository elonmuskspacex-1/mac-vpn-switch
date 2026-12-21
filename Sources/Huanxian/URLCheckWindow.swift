import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class URLCheckPanel: NSObject {
    let window: NSWindow
    var onSave: (URLCheckBoard) -> Void = { _ in }
    var onRun: (URLCheckBoard, [String], URLCheckCancel, @escaping (URLCheckReport) -> Void) -> Void = { _, _, _, _ in }

    private let notice = NSTextField(wrappingLabelWithString: URLCheckCatalog.notice)
    private let presetStack = NSStackView()
    private let customStack = NSStackView()
    private let lineStack = NSStackView()
    private let field = NSTextField(string: "")
    private let result = NSTextView()
    private let status = NSTextField(labelWithString: "")
    private let startButton = NSButton(title: "开始检测", target: nil, action: nil)
    private var board = URLCheckBoard.standard
    private var lines: [URLCheckLine] = []
    private var updating = false
    private var cancel = URLCheckCancel()
    private var running = false

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "网址检测"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 420)
        super.init()
        build()
    }

    func show(board: URLCheckBoard, lines: [URLCheckLine], last: URLCheckReport?) {
        self.board = board
        self.lines = lines
        reload()
        result.string = last?.text ?? "还没有检测结果。"
        status.stringValue = ""
    }

    private func build() {
        let content = NSView()
        window.contentView = content
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        let document = TopDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])
        notice.preferredMaxLayoutWidth = 590
        notice.textColor = .secondaryLabelColor
        stack.addArrangedSubview(heading("固定网址"))
        stack.addArrangedSubview(notice)
        presetStack.orientation = .vertical
        presetStack.alignment = .leading
        presetStack.spacing = 4
        stack.addArrangedSubview(presetStack)
        stack.addArrangedSubview(heading("自定义网址"))
        field.placeholderString = "https://example.com"
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        let add = NSButton(title: "添加", target: self, action: #selector(addCustom))
        add.bezelStyle = .rounded
        let entry = NSStackView(views: [field, add])
        entry.orientation = .horizontal
        entry.spacing = 8
        stack.addArrangedSubview(entry)
        customStack.orientation = .vertical
        customStack.alignment = .leading
        customStack.spacing = 4
        stack.addArrangedSubview(customStack)
        stack.addArrangedSubview(heading("用哪些线路测"))
        lineStack.orientation = .vertical
        lineStack.alignment = .leading
        lineStack.spacing = 4
        stack.addArrangedSubview(lineStack)
        startButton.target = self
        startButton.action = #selector(start)
        startButton.bezelStyle = .rounded
        let stop = NSButton(title: "停止", target: self, action: #selector(stop))
        stop.bezelStyle = .rounded
        let buttons = NSStackView(views: [startButton, stop])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        stack.addArrangedSubview(buttons)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        stack.addArrangedSubview(status)
        stack.addArrangedSubview(heading("结果"))
        result.isEditable = false
        result.isSelectable = true
        result.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        result.drawsBackground = false
        let resultScroll = NSScrollView()
        resultScroll.hasVerticalScroller = true
        resultScroll.borderType = .bezelBorder
        resultScroll.translatesAutoresizingMaskIntoConstraints = false
        resultScroll.documentView = result
        resultScroll.heightAnchor.constraint(equalToConstant: 180).isActive = true
        resultScroll.widthAnchor.constraint(equalToConstant: 590).isActive = true
        stack.addArrangedSubview(resultScroll)
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    private func reload() {
        updating = true
        defer { updating = false }
        fill(presetStack, rows: URLCheckCatalog.presets.map { preset in
            checkbox(preset.title, on: board.presetOn[preset.id] == true, id: "preset:" + preset.id, action: #selector(togglePreset(_:)))
        })
        fill(customStack, rows: board.custom.map { item in
            let box = checkbox(item.url, on: item.on, id: "custom:" + item.id, action: #selector(toggleCustom(_:)))
            let remove = NSButton(title: "删除", target: self, action: #selector(removeCustom(_:)))
            remove.bezelStyle = .rounded
            remove.identifier = NSUserInterfaceItemIdentifier(item.id)
            let row = NSStackView(views: [box, remove])
            row.orientation = .horizontal
            row.spacing = 8
            return row
        })
        if lines.isEmpty {
            fill(lineStack, rows: [NSTextField(labelWithString: "还没有启用的线路")])
        } else {
            fill(lineStack, rows: lines.map { line in
                let port = line.port > 0 ? "端口 \(line.port)" : "还没发现端口"
                let state = line.listening ? port : "\(port)，当前没在监听"
                return checkbox("\(line.label) · \(state)", on: board.lineOn[line.id] != false, id: "line:" + line.id, action: #selector(toggleLine(_:)))
            })
        }
    }

    private func fill(_ stack: NSStackView, rows: [NSView]) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for row in rows { stack.addArrangedSubview(row) }
    }

    private func checkbox(_ title: String, on: Bool, id: String, action: Selector) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: self, action: action)
        box.identifier = NSUserInterfaceItemIdentifier(id)
        box.state = on ? .on : .off
        return box
    }

    @objc private func togglePreset(_ sender: NSButton) {
        guard !updating else { return }
        let id = String(sender.identifier?.rawValue.dropFirst("preset:".count) ?? "")
        board.presetOn[id] = sender.state == .on
        onSave(board)
    }

    @objc private func toggleCustom(_ sender: NSButton) {
        guard !updating else { return }
        let id = String(sender.identifier?.rawValue.dropFirst("custom:".count) ?? "")
        if let index = board.custom.firstIndex(where: { $0.id == id }) {
            board.custom[index].on = sender.state == .on
            onSave(board)
        }
    }

    @objc private func toggleLine(_ sender: NSButton) {
        guard !updating else { return }
        let id = String(sender.identifier?.rawValue.dropFirst("line:".count) ?? "")
        board.lineOn[id] = sender.state == .on
        onSave(board)
    }

    @objc private func addCustom() {
        let added = URLCheckAddress.add(field.stringValue, to: board)
        guard let next = added.board else {
            status.stringValue = added.message
            return
        }
        board = next
        field.stringValue = ""
        status.stringValue = ""
        onSave(board)
        reload()
    }

    @objc private func removeCustom(_ sender: NSButton) {
        let id = sender.identifier?.rawValue ?? ""
        board.custom.removeAll { $0.id == id }
        onSave(board)
        reload()
    }

    @objc private func start() {
        guard !running else { return }
        let ids = lines.map(\.id).filter { board.lineOn[$0] != false }
        let chosen = URLCheckCatalog.selectedItems(board)
        if ids.isEmpty || chosen.isEmpty {
            status.stringValue = "先勾选至少一个网址和一条线路"
            return
        }
        running = true
        startButton.isEnabled = false
        status.stringValue = "正在检测，只走本地代理…"
        let token = URLCheckCancel()
        cancel = token
        onRun(board, ids, token) { [weak self] report in
            guard let self else { return }
            self.running = false
            self.startButton.isEnabled = true
            self.result.string = report.text
            self.status.stringValue = report.cancelled ? "已停止" : "检测完成"
        }
    }

    @objc private func stop() {
        cancel.cancel()
        status.stringValue = "正在停止…"
    }
}
#endif
