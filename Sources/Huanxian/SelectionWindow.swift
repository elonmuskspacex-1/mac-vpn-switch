import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class SelectionPanel: NSWindow {
    var onEscape: () -> Void = {}

    override func cancelOperation(_ sender: Any?) {
        onEscape()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape()
            return
        }
        super.keyDown(with: event)
    }
}

final class PickerCell: NSTableCellView {
    let mark = NSTextField(labelWithString: "")
    let titleField = NSTextField(labelWithString: "")
    let reasonField = NSTextField(labelWithString: "")
    let delayField = NSTextField(labelWithString: "")
    let restore = NSButton(title: "恢复", target: nil, action: nil)
    let tunOnButton = NSButton(title: "TUN 开", target: nil, action: nil)
    let tunOffButton = NSButton(title: "TUN 关", target: nil, action: nil)
    private let header: Bool

    init(header: Bool) {
        self.header = header
        super.init(frame: .zero)
        mark.font = .systemFont(ofSize: 12)
        titleField.font = header ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 13)
        titleField.lineBreakMode = .byTruncatingTail
        reasonField.font = .systemFont(ofSize: 10)
        reasonField.textColor = .secondaryLabelColor
        delayField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        delayField.alignment = .right
        restore.bezelStyle = .inline
        restore.controlSize = .small
        restore.font = .systemFont(ofSize: 11)
        restore.isHidden = !header
        for button in [tunOnButton, tunOffButton] {
            button.bezelStyle = .inline
            button.controlSize = .mini
            button.font = .systemFont(ofSize: 10)
            button.isHidden = !header
        }
        let fields: [NSView] = header ? [mark, titleField, reasonField, delayField, tunOnButton, tunOffButton, restore] : [mark, titleField, reasonField, delayField]
        for item in fields {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        mark.setContentHuggingPriority(.required, for: .horizontal)
        delayField.setContentHuggingPriority(.required, for: .horizontal)
        let delayTrailing = header ? tunOnButton.leadingAnchor : trailingAnchor
        let delayGap: CGFloat = header ? -6 : -10
        NSLayoutConstraint.activate([
            mark.leadingAnchor.constraint(equalTo: leadingAnchor, constant: header ? 8 : 14),
            mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            mark.widthAnchor.constraint(equalToConstant: header ? 0 : 16),
            titleField.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: header ? 0 : 4),
            titleField.topAnchor.constraint(equalTo: topAnchor, constant: header ? 5 : 3),
            reasonField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            reasonField.topAnchor.constraint(equalTo: titleField.bottomAnchor),
            reasonField.trailingAnchor.constraint(lessThanOrEqualTo: delayField.leadingAnchor, constant: -6),
            delayField.trailingAnchor.constraint(equalTo: delayTrailing, constant: delayGap),
            delayField.centerYAnchor.constraint(equalTo: centerYAnchor),
            delayField.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: delayField.leadingAnchor, constant: -6),
        ])
        if header {
            restore.setContentHuggingPriority(.required, for: .horizontal)
            tunOnButton.setContentHuggingPriority(.required, for: .horizontal)
            tunOffButton.setContentHuggingPriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                tunOnButton.trailingAnchor.constraint(equalTo: tunOffButton.leadingAnchor, constant: -4),
                tunOnButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                tunOffButton.trailingAnchor.constraint(equalTo: restore.leadingAnchor, constant: -4),
                tunOffButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                restore.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                restore.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func apply(_ row: PickerRow, target: AnyObject?) {
        titleField.stringValue = row.title
        toolTip = row.tooltip.isEmpty ? nil : row.tooltip
        if header {
            mark.stringValue = ""
            delayField.stringValue = ""
            reasonField.stringValue = ""
            restore.isHidden = !row.paused
            restore.identifier = NSUserInterfaceItemIdentifier(row.clientID)
            restore.target = target
            restore.action = #selector(SelectionWindowController.restore(_:))
            tunOnButton.isHidden = false
            tunOffButton.isHidden = false
            tunOnButton.identifier = NSUserInterfaceItemIdentifier(row.clientID)
            tunOffButton.identifier = NSUserInterfaceItemIdentifier(row.clientID)
            tunOnButton.target = target
            tunOffButton.target = target
            tunOnButton.action = #selector(SelectionWindowController.turnTunOn(_:))
            tunOffButton.action = #selector(SelectionWindowController.turnTunOff(_:))
            titleField.textColor = .labelColor
            return
        }
        restore.isHidden = true
        mark.stringValue = row.current ? "✓" : "·"
        mark.textColor = row.current ? .labelColor : .tertiaryLabelColor
        titleField.textColor = row.switchable ? .labelColor : .disabledControlTextColor
        reasonField.stringValue = row.reason
        delayField.stringValue = row.delayText
        delayField.textColor = PickerCell.color(row.tone)
    }

    private static func color(_ tone: DelayTone) -> NSColor {
        switch tone {
        case .unset: return .tertiaryLabelColor
        case .green: return .systemGreen
        case .yellow: return .systemYellow
        case .red, .timeout: return .systemRed
        }
    }
}

final class SelectionWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let window: NSWindow
    var onActivate: (PickerRow) -> Void = { _ in }
    var onUnpause: (String) -> Void = { _ in }
    var onTun: (String, Bool) -> Void = { _, _ in }
    var onMeasure: () -> Void = {}
    var onClose: () -> Void = {}
    private let table = NSTableView()
    private let bar = NSProgressIndicator()
    private var rows: [PickerRow] = []
    private var escapeMonitor: Any?

    override init() {
        let panel = SelectionPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 520),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "选择线路"
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 300, height: 360)
        window = panel
        super.init()
        panel.onEscape = { [weak self] in self?.dismiss() }
        panel.delegate = self
        build()
    }

    func show(near anchor: NSView?) {
        place(near: anchor)
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        installEscape()
    }

    func render(rows: [PickerRow], done: Int, total: Int, measuring: Bool) {
        self.rows = rows
        if measuring && total > 0 {
            bar.doubleValue = Double(done) / Double(total)
        } else {
            bar.doubleValue = 0
        }
        table.reloadData()
    }

    private func build() {
        let content = NSView()
        window.contentView = content
        let measure = NSButton(title: "测速", target: self, action: #selector(measure))
        measure.bezelStyle = .rounded
        measure.controlSize = .small
        measure.translatesAutoresizingMaskIntoConstraints = false
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.controlSize = .small
        bar.translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("line"))
        column.width = 340
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.rowSizeStyle = .custom
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clickRow)
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 1)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = table
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(measure)
        content.addSubview(bar)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            measure.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            measure.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            bar.topAnchor.constraint(equalTo: measure.bottomAnchor, constant: 6),
            bar.heightAnchor.constraint(equalToConstant: 4),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func place(near anchor: NSView?) {
        guard let anchor, let host = anchor.window else {
            window.center()
            return
        }
        let rect = host.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        var origin = NSPoint(x: rect.minX, y: rect.minY - window.frame.height - 6)
        if let screen = host.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            if origin.x + window.frame.width > visible.maxX {
                origin.x = visible.maxX - window.frame.width - 8
            }
            if origin.x < visible.minX { origin.x = visible.minX + 8 }
            if origin.y < visible.minY { origin.y = rect.maxY + 6 }
        }
        window.setFrameOrigin(origin)
    }

    private func installEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window == self.window, event.keyCode == 53 else { return event }
            self.dismiss()
            return nil
        }
    }

    private func dismiss() {
        removeEscape()
        window.orderOut(nil)
        onClose()
    }

    private func removeEscape() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let item = rows[row]
        if item.kind == .header { return 26 }
        return item.reason.isEmpty ? 28 : 40
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let name = item.kind == .header ? "header" : "node"
        let cell = (tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(name), owner: self) as? PickerCell)
            ?? PickerCell(header: item.kind == .header)
        cell.identifier = NSUserInterfaceItemIdentifier(name)
        cell.apply(item, target: self)
        return cell
    }

    @objc private func measure() { onMeasure() }

    @objc private func clickRow() {
        let index = table.clickedRow
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        guard row.switchable else { return }
        onActivate(row)
    }

    @objc func restore(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, !id.isEmpty else { return }
        onUnpause(id)
    }

    @objc func turnTunOn(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, !id.isEmpty else { return }
        onTun(id, true)
    }

    @objc func turnTunOff(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, !id.isEmpty else { return }
        onTun(id, false)
    }
}

extension SelectionWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        removeEscape()
        onClose()
    }
}
#endif
