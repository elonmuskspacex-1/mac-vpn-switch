import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class MainWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onSpeedtest: () -> Void = {}
    var onRefresh: () -> Void = {}
    var onSwitch: (String) -> Void = { _ in }
    var onUnpause: (String) -> Void = { _ in }
    var onPickLine: () -> Void = {}
    var onAuto: (Bool) -> Void = { _ in }
    var onAutoTun: (Bool) -> Void = { _ in }
    var onAutoManage: (Bool) -> Void = { _ in }
    var onTun: (String, Bool) -> Void = { _, _ in }
    var onLife: (String, String) -> Void = { _, _ in }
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
    var onSaveClients: ([ClientSpec]) -> String? = { _ in nil }
    var onTestDetect: (String) -> Void = { _ in }
    var clientNote = ""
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
    private let autoTunBox = NSButton(checkboxWithTitle: "自动 TUN", target: nil, action: nil)
    private let autoManageBox = NSButton(checkboxWithTitle: "自动管理客户端", target: nil, action: nil)
    private let launchBox = NSButton(checkboxWithTitle: "开机自启", target: nil, action: nil)
    private let hotkeyBox = NSButton(checkboxWithTitle: "全局快捷键", target: nil, action: nil)
    private let apiBox = NSButton(checkboxWithTitle: "外部控制", target: nil, action: nil)
    private let externalBox = NSButton(checkboxWithTitle: "外部分析", target: nil, action: nil)
    private let portField = NSTextField(string: "")
    private let endpointField = NSTextField(string: "")
    private let modelField = NSTextField(string: "")
    private let analysisView = NSTextView()
    private let logView = NSTextView()
    private let clientHint = NSTextField(wrappingLabelWithString: "原生模式由换线自己看系统代理和本机端口，并用 networksetup 切到这条线路的端口，不再调用 vpn_ctl.sh。适配脚本执行 activate；vpn_ctl 兼容模式仍执行 switch <id>。取消勾选“启用”会在设置里禁用这个客户端。连续 3 次断或不可达会暂停，自动换线不再选它。")
    private let clientNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let linePicker = NSPopUpButton()
    private let editID = NSTextField(string: "")
    private let editName = NSTextField(string: "")
    private let editPort = NSTextField(string: "")
    private let editAPI = NSTextField(string: "")
    private let editScript = NSTextField(string: "")
    private let editProtocol = NSPopUpButton()
    private let editMode = NSPopUpButton()
    private let editEnabled = NSButton(checkboxWithTitle: "启用这条线路", target: nil, action: nil)
    private var drafts: [ClientSpec] = []
    private var editorDirty = false
    private var selectedIndex = 0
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
        autoTunBox.target = self
        autoTunBox.action = #selector(autoTunChanged(_:))
        autoManageBox.target = self
        autoManageBox.action = #selector(autoManageChanged(_:))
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
        editProtocol.addItems(withTitles: ["http", "socks"])
        editMode.addItems(withTitles: ["适配脚本", "vpn_ctl 兼容", "原生"])
        editScript.placeholderString = "~/Library/Application Support/换线/adapters/my.sh"
        editID.placeholderString = "线路 id"
        linePicker.target = self
        linePicker.action = #selector(pickLine(_:))
        editEnabled.target = self
        editEnabled.action = #selector(markDirty(_:))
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

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    func render(_ snap: AppSnapshot, analysis: String, logs: String, tokenPath: String) {
        updating = true
        defer { updating = false }
        busy = snap.busy
        var status = "\(snap.title)    当前 \(snap.activeLabel)    \(snap.healthy ? "通" : "断")    \(snap.proxy)"
        if snap.lastOutput.contains("失败") || snap.lastOutput.contains("脚本") {
            status += "\n" + snap.lastOutput
        }
        statusLabel.stringValue = status
        explainLabel.stringValue = snap.autoExplanation
        autoBox.state = snap.autoSwitch ? .on : .off
        autoTunBox.state = snap.autoTun ? .on : .off
        autoManageBox.state = snap.autoManage ? .on : .off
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
        clientNoteLabel.stringValue = clientNote
        rebuildLines(snap)
        if !editorDirty {
            drafts = snap.lines.map { line in
                ClientSpec(
                    id: line.id,
                    label: line.label,
                    proxyPort: line.port,
                    proxyProtocol: line.proxyProtocol == "socks" ? .socks : .http,
                    apiPort: line.apiPort,
                    enabled: line.enabled,
                    order: line.order,
                    mode: LineEditor.mode(stored: line.mode),
                    scriptPath: line.scriptPath
                )
            }
            reloadPicker()
            if !drafts.isEmpty {
                selectedIndex = min(selectedIndex, drafts.count - 1)
                fillEditor(drafts[selectedIndex])
            }
        }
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
        stack.addArrangedSubview(button("选择线路", #selector(openSelection)))
        widen(statusLabel)
        widen(explainLabel)
        widen(ruleLabel)
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(explainLabel)
        lineStack.orientation = .vertical
        lineStack.alignment = .leading
        lineStack.spacing = 6
        stack.addArrangedSubview(lineStack)
        widen(clientHint)
        stack.addArrangedSubview(clientHint)
        stack.addArrangedSubview(linePicker)
        stack.addArrangedSubview(row(labeled("id", editID), labeled("显示名", editName), labeled("端口", editPort)))
        stack.addArrangedSubview(row(labeled("API", editAPI), editProtocol, editMode, editEnabled))
        editScript.translatesAutoresizingMaskIntoConstraints = false
        editScript.widthAnchor.constraint(equalToConstant: 420).isActive = true
        stack.addArrangedSubview(row(NSTextField(labelWithString: "脚本"), editScript))
        stack.addArrangedSubview(row(
            button("保存线路", #selector(saveClients)),
            button("添加线路", #selector(addClient)),
            button("删除", #selector(deleteClient)),
            button("上移", #selector(moveUp)),
            button("下移", #selector(moveDown)),
            button("试一下 detect", #selector(testDetect))
        ))
        widen(clientNoteLabel)
        stack.addArrangedSubview(clientNoteLabel)
        stack.addArrangedSubview(row(button("测速", #selector(speed)), button("刷新", #selector(refreshNow)), button("刷新分析", #selector(analyzeNow))))
        stack.addArrangedSubview(autoBox)
        stack.addArrangedSubview(autoTunBox)
        stack.addArrangedSubview(autoManageBox)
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
            var title = line.active ? "\(line.label) · 当前" : line.label
            if !line.enabled { title += " · 已停用" }
            if line.paused { title += " · \(line.pauseReason)" }
            if !line.scriptError.isEmpty { title += "  \(line.scriptError)" }
            let name = NSTextField(wrappingLabelWithString: title)
            name.font = NSFont.boldSystemFont(ofSize: 13)
            name.preferredMaxLayoutWidth = 460
            name.maximumNumberOfLines = 4
            let port = LineEditor.portCaption(port: line.port, apiPort: line.apiPort, mode: line.mode)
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
            let run = NSTextField(labelWithString: line.runState)
            let start = NSButton(title: "启动", target: self, action: #selector(lifePressed(_:)))
            start.identifier = NSUserInterfaceItemIdentifier("start:" + line.id)
            start.bezelStyle = .rounded
            start.controlSize = .small
            start.isEnabled = !busy
            let stop = NSButton(title: "退出", target: self, action: #selector(lifePressed(_:)))
            stop.identifier = NSUserInterfaceItemIdentifier("quit:" + line.id)
            stop.bezelStyle = .rounded
            stop.controlSize = .small
            stop.isEnabled = !busy
            let restart = NSButton(title: "重启", target: self, action: #selector(lifePressed(_:)))
            restart.identifier = NSUserInterfaceItemIdentifier("restart:" + line.id)
            restart.bezelStyle = .rounded
            restart.controlSize = .small
            restart.isEnabled = !busy
            let tunState = NSTextField(labelWithString: line.tunOn ? "TUN 开" : "TUN 关")
            let tunOn = NSButton(title: "开 TUN", target: self, action: #selector(tunOnPressed(_:)))
            tunOn.identifier = NSUserInterfaceItemIdentifier(line.id)
            tunOn.bezelStyle = .rounded
            tunOn.controlSize = .small
            let tunOff = NSButton(title: "关 TUN", target: self, action: #selector(tunOffPressed(_:)))
            tunOff.identifier = NSUserInterfaceItemIdentifier(line.id)
            tunOff.bezelStyle = .rounded
            tunOff.controlSize = .small
            if !line.tunDetail.isEmpty {
                name.toolTip = line.tunDetail
            }
            let switchButton = NSButton(title: line.active ? "当前" : "切换", target: self, action: #selector(switchPressed(_:)))
            switchButton.identifier = NSUserInterfaceItemIdentifier(line.id)
            switchButton.bezelStyle = .rounded
            switchButton.isEnabled = line.enabled && !line.active && !busy
            let clearButton = NSButton(title: "取消暂停", target: self, action: #selector(unpauseLine(_:)))
            clearButton.identifier = NSUserInterfaceItemIdentifier(line.id)
            clearButton.bezelStyle = .rounded
            clearButton.isHidden = !line.paused
            let rowView = row(
                name,
                NSTextField(labelWithString: port),
                NSTextField(labelWithString: delay),
                NSTextField(labelWithString: state),
                run,
                start,
                stop,
                restart,
                tunState,
                tunOn,
                tunOff,
                clearButton,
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

    private func reloadPicker() {
        linePicker.removeAllItems()
        for line in drafts {
            linePicker.addItem(withTitle: line.label.isEmpty ? line.id : "\(line.label)（\(line.id)）")
        }
        if !drafts.isEmpty {
            linePicker.selectItem(at: min(selectedIndex, drafts.count - 1))
        }
    }

    private func fillEditor(_ line: ClientSpec) {
        updating = true
        editID.stringValue = line.id
        editName.stringValue = line.label
        editPort.stringValue = String(line.proxyPort)
        editAPI.stringValue = line.apiPort.map(String.init) ?? ""
        editScript.stringValue = line.scriptPath
        editProtocol.selectItem(at: line.proxyProtocol == .socks ? 1 : 0)
        editMode.selectItem(at: line.mode.editorIndex)
        editEnabled.state = line.enabled ? .on : .off
        updating = false
    }

    private func captureEditor() {
        guard drafts.indices.contains(selectedIndex) else { return }
        let api = Int(editAPI.stringValue)
        drafts[selectedIndex] = ClientSpec(
            id: editID.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            label: editName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            proxyPort: Int(editPort.stringValue) ?? 0,
            proxyProtocol: editProtocol.indexOfSelectedItem == 1 ? .socks : .http,
            apiPort: api == 0 ? nil : api,
            enabled: editEnabled.state == .on,
            order: selectedIndex,
            mode: AdapterMode.fromEditorIndex(editMode.indexOfSelectedItem),
            scriptPath: editScript.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    @objc private func unpauseLine(_ sender: NSButton) {
        onUnpause(sender.identifier?.rawValue ?? "")
    }

    @objc private func openSelection() {
        onPickLine()
    }

    @objc private func pickLine(_ sender: NSPopUpButton) {
        guard !updating else { return }
        captureEditor()
        selectedIndex = sender.indexOfSelectedItem
        if drafts.indices.contains(selectedIndex) { fillEditor(drafts[selectedIndex]) }
    }

    @objc private func markDirty(_ sender: NSButton) {
        guard !updating else { return }
        editorDirty = true
    }

    @objc private func saveClients() {
        captureEditor()
        for index in drafts.indices { drafts[index].order = index }
        if let error = onSaveClients(drafts) {
            clientNote = error
            clientNoteLabel.stringValue = error
            editorDirty = true
            return
        }
        editorDirty = false
        clientNote = "线路已保存。切换仍只调用对应脚本，不会由换线自己改系统代理。"
        clientNoteLabel.stringValue = clientNote
    }

    @objc private func addClient() {
        captureEditor()
        drafts.append(ClientSpec(
            id: "newline",
            label: "新线路",
            proxyPort: 1080,
            proxyProtocol: .http,
            apiPort: nil,
            enabled: true,
            order: drafts.count,
            mode: .adapter,
            scriptPath: ""
        ))
        selectedIndex = drafts.count - 1
        editorDirty = true
        reloadPicker()
        fillEditor(drafts[selectedIndex])
        clientNote = "先把 adapters/template.sh 复制出来写好 detect 和 activate，再填脚本路径。脚本不认识这个 id 时，切换会失败并显示脚本输出。"
        clientNoteLabel.stringValue = clientNote
    }

    @objc private func deleteClient() {
        guard drafts.indices.contains(selectedIndex) else { return }
        drafts.remove(at: selectedIndex)
        selectedIndex = max(0, selectedIndex - 1)
        editorDirty = true
        reloadPicker()
        if drafts.indices.contains(selectedIndex) { fillEditor(drafts[selectedIndex]) }
    }

    @objc private func moveUp() {
        captureEditor()
        guard selectedIndex > 0 else { return }
        drafts.swapAt(selectedIndex, selectedIndex - 1)
        selectedIndex -= 1
        editorDirty = true
        reloadPicker()
    }

    @objc private func moveDown() {
        captureEditor()
        guard selectedIndex + 1 < drafts.count else { return }
        drafts.swapAt(selectedIndex, selectedIndex + 1)
        selectedIndex += 1
        editorDirty = true
        reloadPicker()
    }

    @objc private func testDetect() {
        captureEditor()
        guard drafts.indices.contains(selectedIndex) else { return }
        onTestDetect(drafts[selectedIndex].id)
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

    @objc private func autoTunChanged(_ sender: NSButton) {
        guard !updating else { return }
        onAutoTun(sender.state == .on)
    }

    @objc private func autoManageChanged(_ sender: NSButton) {
        guard !updating else { return }
        onAutoManage(sender.state == .on)
    }

    @objc private func lifePressed(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let split = raw.firstIndex(of: ":") else { return }
        let action = String(raw[..<split])
        let id = String(raw[raw.index(after: split)...])
        onLife(action, id)
    }

    @objc private func tunOnPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onTun(id, true)
    }

    @objc private func tunOffPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onTun(id, false)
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
