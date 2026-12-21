import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit

final class NodePick: NSObject {
    let clientID: String
    let group: String
    let name: String
    init(clientID: String, group: String, name: String) {
        self.clientID = clientID
        self.group = group
        self.name = name
    }
}

final class MainWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onSpeedtest: () -> Void = {}
    var onHistory: (HistoryFilter, String?) -> [HistoryEvent] = { _, _ in [] }
    var onRefresh: () -> Void = {}
    var onSwitch: (String) -> Void = { _ in }
    var onUnpause: (String) -> Void = { _ in }
    var onPickLine: () -> Void = {}
    var onSelectNode: (String, String, String) -> Void = { _, _, _ in }
    var onAuto: (Bool) -> Void = { _ in }
    var onAutoTun: (Bool) -> Void = { _ in }
    var onAutoManage: (Bool) -> Void = { _ in }
    var onMode: (SwitchMode) -> Void = { _ in }
    var onSnooze: (Int) -> String = { _ in "" }
    var onCancelSnooze: () -> String = { "" }
    var snoozeMinutes = 30
    var snoozeActive = false
    var snoozeRemaining = 0
    var modeTitle = "标准"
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
    var onURLCheckPrepare: () -> (URLCheckBoard, [URLCheckLine], URLCheckReport?) = { (.standard, [], nil) }
    var onURLCheckSave: (URLCheckBoard) -> Void = { _ in }
    var onURLCheckRun: (URLCheckBoard, [String], URLCheckCancel, @escaping (URLCheckReport) -> Void) -> Void = { _, _, _, _ in }
    var clientNote = ""
    var hotkeyMessage = HotkeySpec.summary
    var launchMessage = "开机自启默认关闭"

    private let detailWindow: NSWindow
    private let lineDetailWindow: NSWindow
    private let settingsWindow: NSWindow
    private let urlPanel = URLCheckPanel()
    private let historyWindow: NSWindow
    private let historyKind = NSPopUpButton()
    private let historyLine = NSPopUpButton()
    private let historyView = NSTextView()
    private let modePicker = NSPopUpButton()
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
    private let recommendationLabel = NSTextField(wrappingLabelWithString: "")
    private let logView = NSTextView()
    private let clientHint = NSTextField(wrappingLabelWithString: "原生模式由换线自己看系统代理和本机端口，并用 networksetup 切到这条线路的端口，不再调用 vpn_ctl.sh。适配脚本执行 activate；vpn_ctl 兼容模式仍执行 switch <id>。取消勾选“启用”会在设置里禁用这个客户端。连续 3 次断或不可达会暂停，自动换线不再选它。")
    private let ruleLabel = NSTextField(wrappingLabelWithString: AutoRule.summary)
    private let clientNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let apiLabel = NSTextField(wrappingLabelWithString: "")
    private let launchLabel = NSTextField(wrappingLabelWithString: "")
    private let hotkeyLabel = NSTextField(wrappingLabelWithString: "")
    private let externalLabel = NSTextField(wrappingLabelWithString: "")
    private let versionLabel = NSTextField(labelWithString: AppVersion.display)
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
    private var selectedLineID: String?
    private var lastSnapshot: AppSnapshot?
    private var lastReport = AnalysisReport(
        generatedAt: Date(timeIntervalSince1970: 0),
        source: "rules",
        lines: [],
        bestByHour: [],
        jittery: [],
        recommended: nil,
        recommendedLabel: nil,
        reasons: [],
        anomalies: [],
        switchCount: 0
    )

    override init() {
        let width = CGFloat(HomeColumn.windowWidth)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "换线"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        detailWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        detailWindow.title = "详细分析"
        detailWindow.isReleasedWhenClosed = false
        lineDetailWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        lineDetailWindow.title = "详细信息"
        lineDetailWindow.isReleasedWhenClosed = false
        historyWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        historyWindow.title = "历史记录"
        historyWindow.isReleasedWhenClosed = false
        settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.title = "设置"
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.minSize = NSSize(width: 640, height: 480)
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
        for box in [autoBox, autoTunBox, autoManageBox, launchBox, hotkeyBox, apiBox, externalBox] {
            box.sendAction(on: [.leftMouseUp])
        }
        buildHome()
        buildDetail()
        buildSettings()
        buildHistory()
        applyMainWindowLimits()
    }

    func show() {
        // Menu-bar apps stay .accessory. Stage Manager then keeps the window as a sidebar thumbnail
        // unless the app becomes regular and active before the window is ordered front.
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        window.hidesOnDeactivate = false
        window.collectionBehavior.formUnion([.moveToActiveSpace])
        if window.isMiniaturized { window.deminiaturize(nil) }
        activateForForeground()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activateForForeground()
            self.window.makeKeyAndOrderFront(nil)
            self.enforceMainWindowFrame()
        }
    }

    private func activateForForeground() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        detailWindow.orderOut(nil)
        lineDetailWindow.orderOut(nil)
        settingsWindow.orderOut(nil)
        historyWindow.orderOut(nil)
        urlPanel.window.orderOut(nil)
        sender.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    func render(_ snap: AppSnapshot, report: AnalysisReport, logs: String, tokenPath: String, monitorSummary: String) {
        updating = true
        defer { updating = false }
        lastSnapshot = snap
        lastReport = report
        busy = snap.busy
        if selectedLineID == nil || !snap.lines.contains(where: { $0.id == selectedLineID }) {
            selectedLineID = snap.lines.first { $0.active }?.id
        }
        let page = HomeBoard.page(snapshot: snap, report: report, selectedID: selectedLineID, snoozeActive: snoozeActive, snoozeRemaining: snoozeRemaining)
        _ = monitorSummary
        if let index = SwitchMode.allCases.firstIndex(where: { $0.title == modeTitle }) {
            modePicker.selectItem(at: index)
        }
        showToggle(autoBox, on: snap.autoSwitch)
        showToggle(autoTunBox, on: snap.autoTun)
        showToggle(autoManageBox, on: snap.autoManage)
        showToggle(launchBox, on: snap.launchAtLogin)
        showToggle(hotkeyBox, on: snap.hotkeyEnabled)
        showToggle(apiBox, on: snap.apiEnabled)
        showToggle(externalBox, on: snap.externalAIEnabled)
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
        logView.string = logs
        if historyWindow.isVisible { reloadHistory() }
        clientNoteLabel.stringValue = clientNote
        rebuildLines(page)
        if detailWindow.isVisible {
            fillDetail(HomeBoard.detail(snapshot: snap, report: report))
        }
        if lineDetailWindow.isVisible, let id = selectedLineID, let sheet = HomeBoard.lineSheet(snapshot: snap, id: id) {
            fillLineSheet(sheet)
        }
        if !editorDirty { loadDrafts(snap) }
    }

    private func applyMainWindowLimits() {
        let width = CGFloat(HomeWindow.contentWidth)
        window.contentMinSize = NSSize(width: width, height: CGFloat(HomeWindow.minContentHeight))
        window.contentMaxSize = NSSize(width: width, height: CGFloat(HomeWindow.maxContentHeight))
        let minFrame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: CGFloat(HomeWindow.minContentHeight)))
        let maxFrame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: CGFloat(HomeWindow.maxContentHeight)))
        window.minSize = minFrame.size
        window.maxSize = maxFrame.size
        window.setContentSize(NSSize(width: width, height: CGFloat(HomeWindow.contentHeight)))
    }

    private func enforceMainWindowFrame() {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let content = window.contentRect(forFrameRect: window.frame)
        guard let placed = HomeWindow.place(
            current: HomeFrame(
                x: Int(content.origin.x.rounded()),
                y: Int(content.origin.y.rounded()),
                width: Int(content.width.rounded()),
                height: Int(content.height.rounded())
            ),
            visible: HomeFrame(
                x: Int(visible.origin.x.rounded()),
                y: Int(visible.origin.y.rounded()),
                width: Int(visible.width.rounded()),
                height: Int(visible.height.rounded())
            ),
            appIsActive: NSApp.isActive
        ) else { return }
        let rect = NSRect(x: CGFloat(placed.x), y: CGFloat(placed.y), width: CGFloat(placed.width), height: CGFloat(placed.height))
        window.setFrame(window.frameRect(forContentRect: rect), display: false)
    }

    private func buildHome() {
        let width = CGFloat(HomeWindow.contentWidth)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(HomeWindow.contentHeight)))
        content.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = content
        content.widthAnchor.constraint(equalToConstant: width).isActive = true
        content.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(HomeWindow.minContentHeight)).isActive = true
        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.spacing = CGFloat(HomeColumn.gap)
        actions.distribution = .fillEqually
        actions.translatesAutoresizingMaskIntoConstraints = false
        for title in HomeColumn.homeActions {
            let button = NSButton(title: title, target: self, action: #selector(homeAction(_:)))
            button.bezelStyle = .rounded
            if HomeColumn.accentActions.contains(title) {
                button.bezelColor = .controlAccentColor
                button.contentTintColor = .controlAccentColor
            }
            actions.addArrangedSubview(button)
        }
        let header = columnRow(titles: true, buttons: [])
        let listBox = NSBox()
        listBox.boxType = .custom
        listBox.cornerRadius = 8
        listBox.borderWidth = 1
        listBox.borderColor = .separatorColor
        listBox.fillColor = listSurfaceColor()
        listBox.contentViewMargins = NSSize(width: 0, height: 0)
        listBox.translatesAutoresizingMaskIntoConstraints = false
        let scroller = NSScrollView()
        scroller.translatesAutoresizingMaskIntoConstraints = false
        scroller.hasVerticalScroller = true
        scroller.drawsBackground = true
        scroller.backgroundColor = listSurfaceColor()
        scroller.borderType = .noBorder
        let document = TopDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        lineStack.orientation = .vertical
        lineStack.alignment = .leading
        lineStack.distribution = .fill
        lineStack.spacing = CGFloat(HomeColumn.gap)
        lineStack.translatesAutoresizingMaskIntoConstraints = false
        lineStack.setContentHuggingPriority(.required, for: .vertical)
        document.addSubview(lineStack)
        scroller.documentView = document
        listBox.contentView?.addSubview(scroller)
        let toggles = NSStackView(views: [autoBox, autoTunBox, autoManageBox])
        toggles.orientation = .horizontal
        toggles.spacing = 18
        toggles.distribution = .fillEqually
        toggles.translatesAutoresizingMaskIntoConstraints = false
        let settingsButton = NSButton(title: HomeColumn.settingsTitle, target: self, action: #selector(openSettings))
        settingsButton.bezelStyle = .rounded
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.widthAnchor.constraint(equalToConstant: 84).isActive = true
        let footer = NSStackView(views: [toggles, settingsButton])
        footer.orientation = .horizontal
        footer.spacing = 12
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false
        versionLabel.font = .systemFont(ofSize: 11)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        for view in [actions, header, listBox, footer, versionLabel] {
            content.addSubview(view)
        }
        let inset = CGFloat(HomeColumn.inset)
        NSLayoutConstraint.activate([
            actions.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
            actions.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
            actions.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
            header.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            header.trailingAnchor.constraint(lessThanOrEqualTo: actions.trailingAnchor),
            header.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 12),
            listBox.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            listBox.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            listBox.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            scroller.leadingAnchor.constraint(equalTo: listBox.leadingAnchor, constant: CGFloat(HomeColumn.listPad)),
            scroller.trailingAnchor.constraint(equalTo: listBox.trailingAnchor, constant: -CGFloat(HomeColumn.listPad)),
            scroller.topAnchor.constraint(equalTo: listBox.topAnchor, constant: CGFloat(HomeColumn.listPad)),
            scroller.bottomAnchor.constraint(equalTo: listBox.bottomAnchor, constant: -CGFloat(HomeColumn.listPad)),
            footer.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            footer.topAnchor.constraint(equalTo: listBox.bottomAnchor, constant: 12),
            versionLabel.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            versionLabel.topAnchor.constraint(equalTo: footer.bottomAnchor, constant: 6),
            versionLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset),
            document.leadingAnchor.constraint(equalTo: scroller.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroller.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroller.contentView.topAnchor),
            lineStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: CGFloat(HomeColumn.rowPad)),
            lineStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -CGFloat(HomeColumn.rowPad)),
            lineStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 6),
            lineStack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -6),
            lineStack.widthAnchor.constraint(equalTo: scroller.widthAnchor, constant: -CGFloat(HomeColumn.rowPad * 2)),
            toggles.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
        ])
        let documentFitsContent = document.bottomAnchor.constraint(equalTo: lineStack.bottomAnchor, constant: 6)
        documentFitsContent.priority = .defaultHigh
        documentFitsContent.isActive = true
        let documentFillsViewport = document.heightAnchor.constraint(greaterThanOrEqualTo: scroller.contentView.heightAnchor)
        documentFillsViewport.priority = .defaultLow
        documentFillsViewport.isActive = true
    }

    private func buildDetail() {
        let content = NSView()
        detailWindow.contentView = content
        recommendationLabel.font = NSFont.systemFont(ofSize: 13)
        recommendationLabel.maximumNumberOfLines = 3
        let scroll = textScroll(analysisView, height: 280)
        let refresh = NSButton(title: "刷新分析", target: self, action: #selector(analyzeNow))
        refresh.bezelStyle = .rounded
        let copy = NSButton(title: "复制分析", target: self, action: #selector(copyAnalysis))
        copy.bezelStyle = .rounded
        let buttons = NSStackView(views: [refresh, copy])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let stack = NSStackView(views: [recommendationLabel, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        recommendationLabel.preferredMaxLayoutWidth = 520
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32),
        ])
    }

    private func buildSettings() {
        let content = NSView()
        settingsWindow.contentView = content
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
        let document = TopDocumentView()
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
        stack.addArrangedSubview(section("线路"))
        widen(clientHint, width: 590)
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
        widen(clientNoteLabel, width: 590)
        stack.addArrangedSubview(clientNoteLabel)
        stack.addArrangedSubview(section("版本"))
        stack.addArrangedSubview(NSTextField(labelWithString: AppVersion.display))
        stack.addArrangedSubview(section("本机"))
        stack.addArrangedSubview(launchBox)
        widen(launchLabel, width: 590)
        stack.addArrangedSubview(launchLabel)
        stack.addArrangedSubview(hotkeyBox)
        widen(hotkeyLabel, width: 590)
        stack.addArrangedSubview(hotkeyLabel)
        stack.addArrangedSubview(section("切换模式"))
        modePicker.removeAllItems()
        modePicker.addItems(withTitles: SwitchMode.allCases.map(\.title))
        modePicker.target = self
        modePicker.action = #selector(modeChanged)
        stack.addArrangedSubview(modePicker)
        stack.addArrangedSubview(section("自动换线规则"))
        widen(ruleLabel, width: 590)
        stack.addArrangedSubview(ruleLabel)
        stack.addArrangedSubview(section("外部控制"))
        stack.addArrangedSubview(apiBox)
        widen(apiLabel, width: 590)
        stack.addArrangedSubview(apiLabel)
        stack.addArrangedSubview(row(labeled("端口", portField), button("应用端口", #selector(applyPort)), button("复制令牌", #selector(copyToken))))
        stack.addArrangedSubview(section("外部分析"))
        stack.addArrangedSubview(externalBox)
        stack.addArrangedSubview(row(labeled("地址", endpointField), labeled("模型", modelField)))
        widen(externalLabel, width: 590)
        stack.addArrangedSubview(externalLabel)
        stack.addArrangedSubview(section("切换记录"))
        stack.addArrangedSubview(textScroll(logView, height: 160))
        stack.addArrangedSubview(row(button("复制切换记录", #selector(copyLogs)), button("复制上次输出", #selector(copyOutput))))
    }

    private func rebuildLines(_ page: HomePage) {
        for view in lineStack.arrangedSubviews {
            lineStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let frame = HomeBoard.listFrame(rowCount: page.rows.count)
        if page.rows.isEmpty {
            let empty = NSTextField(labelWithString: frame.emptyText)
            empty.textColor = .secondaryLabelColor
            empty.font = .systemFont(ofSize: 13)
            lineStack.addArrangedSubview(empty)
            return
        }
        for line in page.rows {
            lineStack.addArrangedSubview(lineRow(line))
        }
    }

    private func lineRow(_ line: HomeLineRow) -> NSView {
        let source = rowLabel(line.source, width: HomeColumn.source, bold: true, id: line.id)
        let name = rowLabel(line.name, width: HomeColumn.name, bold: false, id: line.id)
        let latency = rowLabel(line.latency, width: HomeColumn.latency, bold: false, id: line.id)
        latency.textColor = toneColor(line.tone)
        let speed = rowLabel(line.speed, width: HomeColumn.speed, bold: false, id: line.id)
        let detail = NSButton(title: line.detailTitle, target: self, action: #selector(openLineDetail(_:)))
        detail.bezelStyle = .rounded
        detail.controlSize = .small
        detail.font = .systemFont(ofSize: 12)
        detail.identifier = NSUserInterfaceItemIdentifier("detail:\(line.id)")
        detail.translatesAutoresizingMaskIntoConstraints = false
        detail.widthAnchor.constraint(equalToConstant: CGFloat(HomeColumn.detail)).isActive = true
        var controls: [NSView] = [source, name, latency, speed, detail]
        if line.showsLifeControls {
            let power = NSButton(title: line.powerTitle, target: self, action: #selector(lifePressed(_:)))
            power.bezelStyle = .rounded
            power.controlSize = .small
            power.font = .systemFont(ofSize: 12)
            let powerAction = line.powerTitle == "退出" ? "quit" : "start"
            power.identifier = NSUserInterfaceItemIdentifier("\(powerAction):\(line.id)")
            power.isEnabled = line.powerEnabled
            power.translatesAutoresizingMaskIntoConstraints = false
            power.widthAnchor.constraint(equalToConstant: CGFloat(HomeColumn.power)).isActive = true
            let tun = NSButton(checkboxWithTitle: "TUN", target: nil, action: nil)
            tun.identifier = NSUserInterfaceItemIdentifier(line.id)
            tun.state = line.tunOn ? .on : .off
            tun.target = self
            tun.action = #selector(tunToggle(_:))
            tun.isEnabled = line.powerEnabled
            controls.append(contentsOf: [power, tun])
            if !line.snoozeTitle.isEmpty {
                let snooze = NSButton(title: line.snoozeTitle, target: self, action: #selector(snoozePressed(_:)))
                snooze.bezelStyle = .rounded
                snooze.controlSize = .small
                snooze.font = .systemFont(ofSize: 12)
                snooze.identifier = NSUserInterfaceItemIdentifier(line.id)
                snooze.translatesAutoresizingMaskIntoConstraints = false
                snooze.widthAnchor.constraint(equalToConstant: CGFloat(HomeColumn.snooze)).isActive = true
                controls.append(snooze)
            }
        }
        let stack = NSStackView(views: controls)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = CGFloat(HomeColumn.gap)
        guard line.highlighted else { return stack }
        let highlight = NSBox()
        highlight.boxType = .custom
        highlight.cornerRadius = 6
        highlight.borderWidth = 0
        highlight.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.16)
        highlight.contentViewMargins = NSSize(width: 4, height: 2)
        highlight.translatesAutoresizingMaskIntoConstraints = false
        if let content = highlight.contentView {
            stack.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ])
        }
        return highlight
    }

    private func rowLabel(_ text: String, width: Int, bold: Bool, id: String) -> NSTextField {
        let field = fixedField(text, width: width, bold: bold)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        let click = NSClickGestureRecognizer(target: self, action: #selector(rowClicked(_:)))
        field.addGestureRecognizer(click)
        return field
    }

    private func columnRow(titles: Bool, buttons: [HomeButton]) -> NSStackView {
        _ = buttons
        let titlesText = HomeColumn.columnTitles
        let widths = [HomeColumn.source, HomeColumn.name, HomeColumn.latency, HomeColumn.speed]
        var controls: [NSView] = []
        for index in 0..<titlesText.count {
            let field = fixedField(titles ? titlesText[index] : "", width: widths[index], bold: false)
            field.textColor = .secondaryLabelColor
            controls.append(field)
        }
        let stack = NSStackView(views: controls)
        stack.orientation = .horizontal
        stack.spacing = CGFloat(HomeColumn.gap)
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func fillLineSheet(_ sheet: HomeLineSheet) {
        let content = NSView()
        lineDetailWindow.contentView = content
        lineDetailWindow.title = sheet.title
        let body = NSTextField(wrappingLabelWithString: sheet.body)
        body.font = .systemFont(ofSize: 13)
        body.preferredMaxLayoutWidth = 520
        var controls: [NSView] = [body]
        if !sheet.nodes.isEmpty {
            let popup = NSPopUpButton()
            popup.addItem(withTitle: "节点")
            for node in sheet.nodes {
                let item = NSMenuItem(title: "\(node.name) · \(node.group)", action: nil, keyEquivalent: "")
                item.representedObject = NodePick(clientID: sheet.id, group: node.group, name: node.name)
                popup.menu?.addItem(item)
            }
            popup.target = self
            popup.action = #selector(pickNode(_:))
            controls.append(popup)
        }
        for title in sheet.actions {
            let button = NSButton(title: title, target: self, action: #selector(sheetAction(_:)))
            button.bezelStyle = .rounded
            button.identifier = NSUserInterfaceItemIdentifier("\(title):\(sheet.id)")
            controls.append(button)
        }
        let analysis = NSButton(title: "详细分析", target: self, action: #selector(openDetail))
        analysis.bezelStyle = .rounded
        controls.append(analysis)
        let stack = NSStackView(views: controls)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
        ])
    }

    private func fillDetail(_ detail: HomeDetail) {
        detailWindow.title = detail.title
        recommendationLabel.stringValue = detail.recommendation
        analysisView.string = detail.body
    }

    private func loadDrafts(_ snap: AppSnapshot) {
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

    private func fixedField(_ text: String, width: Int, bold: Bool) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 12)
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: CGFloat(width)).isActive = true
        return field
    }

    private func showToggle(_ button: NSButton, on: Bool) {
        let next: NSControl.StateValue = on ? .on : .off
        guard button.state != next else { return }
        let target = button.target
        let action = button.action
        button.target = nil
        button.action = nil
        button.state = next
        button.target = target
        button.action = action
    }

    /// `quaternarySystemFill` is macOS 14. On 13 this stays a dynamic light/dark wash.
    private func listSurfaceColor() -> NSColor {
        if #available(macOS 14, *) {
            return .quaternarySystemFill
        }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
        }
    }

    private func toneColor(_ tone: HomeTone) -> NSColor {
        switch tone {
        case .green: return .systemGreen
        case .yellow: return .systemOrange
        case .red: return .systemRed
        case .paused: return .systemOrange
        case .muted: return .secondaryLabelColor
        }
    }

    private func action(for title: String) -> Selector {
        switch title {
        case HomeButtonKind.switchLine.rawValue: return #selector(switchPressed(_:))
        case HomeButtonKind.start.rawValue, HomeButtonKind.quit.rawValue, HomeButtonKind.restart.rawValue:
            return #selector(lifePressed(_:))
        case HomeButtonKind.tunOn.rawValue: return #selector(tunOnPressed(_:))
        case HomeButtonKind.tunOff.rawValue: return #selector(tunOffPressed(_:))
        default: return #selector(unpauseLine(_:))
        }
    }

    private func section(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 15)
        return label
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
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 180).isActive = true
        return row(NSTextField(labelWithString: title), field)
    }

    private func textScroll(_ text: NSTextView, height: CGFloat) -> NSScrollView {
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
        scroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 560).isActive = true
        return scroll
    }

    private func widen(_ label: NSTextField, width: CGFloat) {
        label.preferredMaxLayoutWidth = width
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

    @objc private func pickNode(_ sender: NSPopUpButton) {
        guard let pick = sender.selectedItem?.representedObject as? NodePick else { return }
        onSelectNode(pick.clientID, pick.group, pick.name)
        sender.selectItem(at: 0)
    }

    @objc private func homeAction(_ sender: NSButton) {
        switch sender.title {
        case "测速": onSpeedtest()
        case "刷新": onRefresh()
        case "网址检测": openURLCheck()
        case "历史记录": showHistory()
        default: break
        }
    }

    @objc private func rowClicked(_ sender: NSClickGestureRecognizer) {
        guard !busy, let id = sender.view?.identifier?.rawValue, !id.isEmpty else { return }
        selectedLineID = id
        onSwitch(id)
    }

    @objc private func openLineDetail(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue ?? ""
        let id = String(raw.dropFirst("detail:".count))
        guard let snap = lastSnapshot, let sheet = HomeBoard.lineSheet(snapshot: snap, id: id) else { return }
        selectedLineID = id
        fillLineSheet(sheet)
        lineDetailWindow.center()
        orderFront(lineDetailWindow)
        rebuildFromLast()
    }

    @objc private func sheetAction(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue ?? ""
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "取消暂停" {
            onUnpause(parts[1])
        } else if parts[0] == "重启" {
            onLife("restart", parts[1])
        }
    }

    @objc private func modeChanged() {
        guard !updating else { return }
        let index = modePicker.indexOfSelectedItem
        guard SwitchMode.allCases.indices.contains(index) else { return }
        onMode(SwitchMode.allCases[index])
    }

    @objc private func snoozePressed(_ sender: NSButton) {
        let message = snoozeActive ? onCancelSnooze() : onSnooze(snoozeMinutes)
        clientNote = message
        clientNoteLabel.stringValue = message
    }

    @objc private func tunToggle(_ sender: NSButton) {
        guard !updating else { return }
        onTun(sender.identifier?.rawValue ?? "", sender.state == .on)
    }

    private func rebuildFromLast() {
        guard let snap = lastSnapshot else { return }
        rebuildLines(HomeBoard.page(snapshot: snap, report: lastReport, selectedID: selectedLineID, snoozeActive: snoozeActive, snoozeRemaining: snoozeRemaining))
    }

    @objc private func openDetail() {
        guard let snap = lastSnapshot else { return }
        fillDetail(HomeBoard.detail(snapshot: snap, report: lastReport))
        detailWindow.center()
        orderFront(detailWindow)
    }

    func showHistory() {
        reloadHistoryLines()
        reloadHistory()
        historyWindow.center()
        orderFront(historyWindow)
    }

    private func buildHistory() {
        let content = NSView()
        historyWindow.contentView = content
        historyKind.removeAllItems()
        historyKind.addItems(withTitles: HistoryFilter.allCases.map(\.title))
        historyKind.target = self
        historyKind.action = #selector(historyFilterChanged)
        historyLine.target = self
        historyLine.action = #selector(historyFilterChanged)
        let copy = NSButton(title: "复制摘要", target: self, action: #selector(copyHistory))
        copy.bezelStyle = .rounded
        let filters = NSStackView(views: [historyKind, historyLine, copy])
        filters.orientation = .horizontal
        filters.spacing = 8
        let scroll = textScroll(historyView, height: 380)
        historyView.isEditable = false
        let stack = NSStackView(views: [filters, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32),
        ])
    }

    private func reloadHistoryLines() {
        let selected = historyLine.selectedItem?.representedObject as? String
        historyLine.removeAllItems()
        historyLine.addItem(withTitle: "全部线路")
        historyLine.lastItem?.representedObject = ""
        for line in lastSnapshot?.lines ?? [] {
            historyLine.addItem(withTitle: line.label)
            historyLine.lastItem?.representedObject = line.id
        }
        if let selected, let index = historyLine.itemArray.firstIndex(where: { ($0.representedObject as? String) == selected }) {
            historyLine.selectItem(at: index)
        }
    }

    private func selectedHistoryFilter() -> (HistoryFilter, String?) {
        let index = max(0, historyKind.indexOfSelectedItem)
        let kind = HistoryFilter.allCases.indices.contains(index) ? HistoryFilter.allCases[index] : .all
        let client = historyLine.selectedItem?.representedObject as? String
        return (kind, (client?.isEmpty == false) ? client : nil)
    }

    private func reloadHistory() {
        let chosen = selectedHistoryFilter()
        let text = HistoryTimeline.summary(onHistory(chosen.0, chosen.1))
        historyView.string = text.isEmpty ? "还没有记录" : text
    }

    @objc private func historyFilterChanged() {
        reloadHistory()
    }

    @objc private func copyHistory() {
        let chosen = selectedHistoryFilter()
        let text = HistoryTimeline.summary(onHistory(chosen.0, chosen.1))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func openURLCheck() {
        let loaded = onURLCheckPrepare()
        urlPanel.onSave = onURLCheckSave
        urlPanel.onRun = onURLCheckRun
        urlPanel.show(board: loaded.0, lines: loaded.1, last: loaded.2)
        orderFront(urlPanel.window)
    }

    @objc private func openSettings() {
        if let snap = lastSnapshot, !editorDirty { loadDrafts(snap) }
        settingsWindow.center()
        orderFront(settingsWindow)
    }

    private func orderFront(_ target: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        activateForForeground()
        target.makeKeyAndOrderFront(nil)
    }

    @objc private func unpauseLine(_ sender: NSButton) {
        onUnpause(sender.identifier?.rawValue ?? "")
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
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.autoSwitch ?? false, next: next, userInitiated: !updating) else { return }
        onAuto(next)
    }

    @objc private func autoTunChanged(_ sender: NSButton) {
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.autoTun ?? false, next: next, userInitiated: !updating) else { return }
        onAutoTun(next)
    }

    @objc private func autoManageChanged(_ sender: NSButton) {
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.autoManage ?? false, next: next, userInitiated: !updating) else { return }
        onAutoManage(next)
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
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.launchAtLogin ?? false, next: next, userInitiated: !updating) else { return }
        onLaunch(next)
    }

    @objc private func hotkeyChanged(_ sender: NSButton) {
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.hotkeyEnabled ?? false, next: next, userInitiated: !updating) else { return }
        onHotkey(next)
    }

    @objc private func apiChanged(_ sender: NSButton) {
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.apiEnabled ?? false, next: next, userInitiated: !updating) else { return }
        onAPI(next)
    }

    @objc private func externalChanged(_ sender: NSButton) {
        let next = sender.state == .on
        guard ToggleGuard.shouldWrite(saved: lastSnapshot?.externalAIEnabled ?? false, next: next, userInitiated: !updating) else { return }
        onExternal(next, endpointField.stringValue, modelField.stringValue)
    }
}

final class TopDocumentView: NSView {
    override var isFlipped: Bool { true }
}

#endif
