import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class MainWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onSpeedtest: () -> Void = {}
    var onRefresh: () -> Void = {}
    var onSwitch: (String) -> Void = { _ in }
    var onAuto: (Bool) -> Void = { _ in }
    var onLaunch: (Bool) -> Void = { _ in }
    var onHotkey: (Bool) -> Void = { _ in }
    var onAPI: (Bool) -> Void = { _ in }
    var onPort: (Int) -> Void = { _ in }
    var onExternal: (Bool, String, String) -> Void = { _, _, _ in }
    var onAnalyze: () -> Void = {}
    var onCopyLogs: () -> Void = {}
    var onCopyAnalysis: () -> Void = {}
    var onCopyOutput: () -> Void = {}
    var onCopyToken: () -> Void = {}
    var onOpen: () -> Void = {}
    var hotkeyMessage = HotkeySpec.summary
    var launchMessage = "开机自启默认关闭"

    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let explainLabel = NSTextField(wrappingLabelWithString: "")
    private let ruleLabel = NSTextField(wrappingLabelWithString: AutoRule.summary)
    private let apiLabel = NSTextField(wrappingLabelWithString: "")
    private let launchLabel = NSTextField(wrappingLabelWithString: "")
    private let hotkeyLabel = NSTextField(wrappingLabelWithString: "")
    private let externalLabel = NSTextField(wrappingLabelWithString: "")
    private let lineStack = NSStackView()
    private let autoBox = NSButton(checkboxWithTitle: "自动换线", target: nil, action: nil)
    private let launchBox = NSButton(checkboxWithTitle: "开机自启", target: nil, action: nil)
    private let hotkeyBox = NSButton(checkboxWithTitle: "全局快捷键", target: nil, action: nil)
    private let apiBox = NSButton(checkboxWithTitle: "外部控制", target: nil, action: nil)
    private let externalBox = NSButton(checkboxWithTitle: "外部分析", target: nil, action: nil)
    private let portField = NSTextField(string: "")
    private let endpointField = NSTextField(string: "")
    private let modelField = NSTextField(string: "")
    private let analysisView = NSTextView()
    private let logView = NSTextView()
    private var updating = false
    private var busy = false

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "换线"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 640)
        super.init()
        window.delegate = self
        autoBox.target = self
        autoBox.action = #selector(autoChanged(_:))
        launchBox.target = self
        launchBox.action = #selector(launchChanged(_:))
        hotkeyBox.target = self
        hotkeyBox.action = #selector(hotkeyChanged(_:))
        apiBox.target = self
        apiBox.action = #selector(apiChanged(_:))
        externalBox.target = self
        externalBox.action = #selector(externalChanged(_:))
        portField.placeholderString = "12721"
        endpointField.placeholderString = "https://example.com/v1/chat/completions"
        modelField.placeholderString = "模型名，可留空"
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

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func render(_ snap: AppSnapshot, analysis: String, logs: String, tokenPath: String) {
        updating = true
        defer { updating = false }
        busy = snap.busy
        statusLabel.stringValue = "\(snap.title)    当前 \(snap.activeLabel)    \(snap.healthy ? "通" : "断")    \(snap.proxy)"
        explainLabel.stringValue = snap.autoExplanation
        autoBox.state = snap.autoSwitch ? .on : .off
        launchBox.state = snap.launchAtLogin ? .on : .off
        hotkeyBox.state = snap.hotkeyEnabled ? .on : .off
        apiBox.state = snap.apiEnabled ? .on : .off
        externalBox.state = snap.externalAIEnabled ? .on : .off
        apiLabel.stringValue = "\(snap.apiMessage)\n只监听 127.0.0.1。令牌文件：\(tokenPath)"
        launchLabel.stringValue = launchMessage
        hotkeyLabel.stringValue = hotkeyMessage
        externalLabel.stringValue = snap.externalAIEnabled ? "外部分析已打开。密钥只从环境变量或 ai.key 读取。" : "外部分析默认关闭。关闭时自动换线和主窗口只用本机规则。"
        if portField.currentEditor() == nil {
            portField.stringValue = String(snap.apiPort)
        }
        if endpointField.currentEditor() == nil && endpointField.stringValue.isEmpty {
            endpointField.stringValue = snap.externalAIEndpoint
        }
        analysisView.string = analysis
        logView.string = logs
        rebuildLines(snap)
    }

    private func build() {
        let content = NSView()
        window.contentView = content
        let scroller = NSScrollView()
        scroller.translatesAutoresizingMaskIntoConstraints = false
        scroller.hasVerticalScroller = true
        scroller.drawsBackground = false
        content.addSubview(scroller)
        NSLayoutConstraint.activate([
            scroller.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroller.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroller.topAnchor.constraint(equalTo: content.topAnchor),
            scroller.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroller.documentView = document
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroller.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroller.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroller.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroller.widthAnchor),
        ])
        let title = NSTextField(labelWithString: "换线")
        title.font = NSFont.boldSystemFont(ofSize: 20)
        stack.addArrangedSubview(title)
        widen(statusLabel)
        widen(explainLabel)
        widen(ruleLabel)
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(explainLabel)
        lineStack.orientation = .vertical
        lineStack.alignment = .leading
        lineStack.spacing = 6
        stack.addArrangedSubview(lineStack)
        stack.addArrangedSubview(row(button("测速", #selector(speed)), button("刷新", #selector(refreshNow)), button("刷新分析", #selector(analyzeNow))))
        stack.addArrangedSubview(autoBox)
        stack.addArrangedSubview(ruleLabel)
        stack.addArrangedSubview(launchBox)
        widen(launchLabel)
        stack.addArrangedSubview(launchLabel)
        stack.addArrangedSubview(hotkeyBox)
        widen(hotkeyLabel)
        stack.addArrangedSubview(hotkeyLabel)
        stack.addArrangedSubview(apiBox)
        widen(apiLabel)
        stack.addArrangedSubview(apiLabel)
        stack.addArrangedSubview(row(labeled("端口", portField), button("应用端口", #selector(applyPort)), button("复制令牌", #selector(copyToken))))
        stack.addArrangedSubview(externalBox)
        stack.addArrangedSubview(row(labeled("地址", endpointField), labeled("模型", modelField)))
        widen(externalLabel)
        stack.addArrangedSubview(externalLabel)
        stack.addArrangedSubview(NSTextField(labelWithString: "分析"))
        stack.addArrangedSubview(scroll(analysisView, height: 140))
        stack.addArrangedSubview(row(button("复制分析", #selector(copyAnalysis)), button("复制上次输出", #selector(copyOutput))))
        stack.addArrangedSubview(NSTextField(labelWithString: "切换记录"))
        stack.addArrangedSubview(scroll(logView, height: 160))
        stack.addArrangedSubview(button("复制切换记录", #selector(copyLogs)))
    }

    private func rebuildLines(_ snap: AppSnapshot) {
        for view in lineStack.arrangedSubviews {
            lineStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for line in snap.lines {
            let name = NSTextField(labelWithString: line.active ? "\(line.label) · 当前" : line.label)
            name.font = NSFont.boldSystemFont(ofSize: 13)
            let port = line.apiPort.map { "127.0.0.1:\(line.port)（API \($0) 不调用）" } ?? "127.0.0.1:\(line.port)"
            let delay: String
            if let ms = line.latencyMs {
                delay = "\(ms) ms"
            } else if line.reachable == false {
                delay = "不可达"
            } else {
                delay = "未测"
            }
            let state: String
            if line.active {
                state = snap.healthy ? "通" : "断"
            } else if let reachable = line.reachable {
                state = reachable ? "可达" : "不可达"
            } else {
                state = "未测"
            }
            let switchButton = NSButton(title: line.active ? "当前" : "切换", target: self, action: #selector(switchPressed(_:)))
            switchButton.identifier = NSUserInterfaceItemIdentifier(line.id)
            switchButton.bezelStyle = .rounded
            switchButton.isEnabled = !line.active && !busy
            let rowView = row(
                name,
                NSTextField(labelWithString: port),
                NSTextField(labelWithString: delay),
                NSTextField(labelWithString: state),
                switchButton
            )
            lineStack.addArrangedSubview(rowView)
        }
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

    private func labeled(_ title: String, _ field: NSTextField) -> NSStackView {
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.widthAnchor.constraint(equalToConstant: 220).isActive = true
        return row(NSTextField(labelWithString: title), field)
    }

    private func scroll(_ text: NSTextView, height: CGFloat) -> NSScrollView {
        text.isEditable = false
        text.isSelectable = true
        text.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        text.isRichText = false
        text.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        scroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 680).isActive = true
        return scroll
    }

    private func widen(_ label: NSTextField) {
        label.preferredMaxLayoutWidth = 700
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
    }

    @objc private func speed() { onSpeedtest() }
    @objc private func refreshNow() { onRefresh() }
    @objc private func analyzeNow() { onAnalyze() }
    @objc private func copyLogs() { onCopyLogs() }
    @objc private func copyAnalysis() { onCopyAnalysis() }
    @objc private func copyOutput() { onCopyOutput() }
    @objc private func copyToken() { onCopyToken() }
    @objc private func applyPort() { onPort(Int(portField.stringValue) ?? 0) }

    @objc private func switchPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onSwitch(id)
    }

    @objc private func autoChanged(_ sender: NSButton) {
        guard !updating else { return }
        onAuto(sender.state == .on)
    }

    @objc private func launchChanged(_ sender: NSButton) {
        guard !updating else { return }
        onLaunch(sender.state == .on)
    }

    @objc private func hotkeyChanged(_ sender: NSButton) {
        guard !updating else { return }
        onHotkey(sender.state == .on)
    }

    @objc private func apiChanged(_ sender: NSButton) {
        guard !updating else { return }
        onAPI(sender.state == .on)
    }

    @objc private func externalChanged(_ sender: NSButton) {
        guard !updating else { return }
        onExternal(sender.state == .on, endpointField.stringValue, modelField.stringValue)
    }
}

#endif
