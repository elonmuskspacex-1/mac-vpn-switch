import Foundation
import HuanxianCore

#if canImport(AppKit)
import AppKit
import Network

@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if !args.isEmpty {
            let result = CLIMain.run(args)
            FileHandle.standardOutput.write(Data(result.body.utf8))
            exit(result.code)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var notificationGranted: Bool?
    private let menu = NSMenu()
    private let engine: Engine
    private let windowController: MainWindowController
    private let selectionController = SelectionWindowController()
    private let accountController = AccountWindowController()
    private let hotkeys = HotkeyCenter()
    private var server: LocalAPIServer?
    private var timer: Timer?
    private var pathMonitor: NWPathMonitor?
    private var delayGeneration = 0

    override init() {
        let runtimeEnv = AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        let runner = ProcessScriptRunner(env: runtimeEnv)
        let config = AppConfig.load(from: AppPaths.resolve().config)
        let prober = HTTPProxyProber(
            targetHost: config.probeTargetHost,
            targetPort: config.probeTargetPort,
            path: config.probePath
        )
        let clash = ClashAPIController(env: runtimeEnv)
        engine = Engine(
            scripts: runner,
            prober: prober,
            paths: AppPaths.resolve(),
            env: runtimeEnv,
            sites: ProxySiteChecker(),
            secrets: KeychainSecretStore(),
            subscription: ClashSubscriptionWorker(),
            login: AccessibilityLoginFiller(),
            native: DarwinNativeControl(env: runtimeEnv),
            fetcher: DirectSubscriptionFetcher(),
            links: WorkspaceLinkOpener(),
            clashPictures: clash,
            portClassifier: LoopbackPortClassifier(),
            tunActor: AppTunActor(clash: clash),
            appControl: DarwinAppControl(env: runtimeEnv),
            download: ProxyDownloadMeasurer()
        )
        windowController = MainWindowController()
        super.init()
        wireWindow()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MacNotifications.prepare { [weak self] granted in
            DispatchQueue.main.async {
                self?.notificationGranted = granted
                self?.engine.setNotificationGrant(granted)
            }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "换线·…"
        menu.delegate = self
        statusItem.menu = menu
        hotkeys.onFire = { [weak self] in self?.cycle() }
        applyHotkey(engine.snapshot().hotkeyEnabled)
        if engine.snapshot().apiEnabled { restartServer() }
        selectionController.onActivate = { [weak self] row in self?.activatePicker(row) }
        selectionController.onUnpause = { [weak self] id in
            self?.engine.unpause(clientID: id)
            self?.paintPicker(measuring: false, done: 0, total: 0)
        }
        selectionController.onMeasure = { [weak self] in self?.measureDelays() }
        selectionController.onClose = { [weak self] in self?.stopDelaySweep() }
        windowController.onPickLine = { [weak self] in self?.showWindow() }
        windowController.onSelectNode = { [weak self] id, group, name in
            _ = self?.engine.selectMihomoNode(clientID: id, group: group, node: name)
            self?.render()
        }
        showWindow()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.engine.noteWake()
        }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.engine.noteNetworkChange()
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        tick()
        let interval = engine.snapshot().detectIntervalSeconds
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        hotkeys.setEnabled(false)
        server?.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        fill(menu)
    }

    private func wireWindow() {
        windowController.onURLCheckPrepare = { [weak self] in
            guard let self else { return (.standard, [], nil) }
            return (self.engine.urlCheckBoard(), self.engine.urlCheckLines(), self.engine.lastURLCheck())
        }
        windowController.onURLCheckSave = { [weak self] board in
            self?.engine.saveURLCheckBoard(board)
        }
        windowController.onURLCheckRun = { [weak self] board, ids, cancel, done in
            guard let self else { return }
            let fetch = ProxyURLFetcher()
            DispatchQueue.global(qos: .userInitiated).async {
                let report = self.engine.runURLCheck(lineIDs: ids, board: board, fetch: fetch, cancel: cancel)
                DispatchQueue.main.async { done(report) }
            }
        }
        windowController.onSpeedtest = { [weak self] in self?.speedtest() }
        windowController.onHistory = { [weak self] filter, clientID in
            self?.engine.history(filter: filter, clientID: clientID) ?? []
        }
        windowController.onRefresh = { [weak self] in self?.refresh() }
        windowController.onSwitch = { [weak self] id in self?.switchLine(id, source: .window) }
        windowController.onUnpause = { [weak self] id in
            self?.engine.unpause(clientID: id)
            self?.render()
        }
        windowController.onAuto = { [weak self] on in
            guard let self else { return }
            _ = self.engine.setAuto(on)
            self.render()
        }
        windowController.onAutoTun = { [weak self] on in
            guard let self else { return }
            _ = self.engine.setAutoTun(on)
            self.render()
        }
        windowController.onMode = { [weak self] mode in
            guard let self else { return }
            _ = self.engine.setSwitchMode(mode)
            self.render()
        }
        windowController.onSnooze = { [weak self] minutes in
            self?.engine.startSnooze(minutes: minutes) ?? ""
        }
        windowController.onCancelSnooze = { [weak self] in
            self?.engine.cancelSnooze() ?? ""
        }
        windowController.onAutoManage = { [weak self] on in
            guard let self else { return }
            self.windowController.clientNote = self.engine.setAutoManage(on)
            self.render()
        }
        windowController.onLife = { [weak self] action, id in
            guard let self else { return }
            let message: String
            switch action {
            case "start": message = self.engine.startClient(id)
            case "quit": message = self.engine.quitClient(id)
            default: message = self.engine.restartClient(id)
            }
            self.windowController.clientNote = message
            self.render()
        }
        windowController.onTun = { [weak self] id, enabled in
            guard let self else { return }
            _ = self.engine.setTun(clientID: id, enabled: enabled)
            self.render()
        }
        selectionController.onTun = { [weak self] id, enabled in
            guard let self else { return }
            _ = self.engine.setTun(clientID: id, enabled: enabled)
            self.render()
            if self.selectionController.window.isVisible {
                self.paintPicker(measuring: false, done: 0, total: 0)
            }
        }
        windowController.onLaunch = { [weak self] on in self?.setLaunch(on) }
        windowController.onHotkey = { [weak self] on in
            guard let self else { return }
            _ = self.engine.setHotkey(on)
            self.applyHotkey(on)
            self.render()
        }
        windowController.onAPI = { [weak self] on in
            guard let self else { return }
            _ = self.engine.setAPIEnabled(on)
            self.restartServer()
            self.render()
        }
        windowController.onPort = { [weak self] port in
            guard let self else { return }
            if let error = self.engine.setAPIPort(port) {
                self.engine.setAPIMessage(error)
            } else if self.engine.snapshot().apiEnabled {
                self.restartServer()
            }
            self.render()
        }
        windowController.onExternal = { [weak self] enabled, endpoint, model in
            guard let self else { return }
            if let error = self.engine.setExternalAI(enabled: enabled, endpoint: endpoint, model: model) {
                self.engine.setAPIMessage(error)
            }
            self.render()
        }
        windowController.onAnalyze = { [weak self] in self?.analyze() }
        windowController.onCopyLogs = { [weak self] in self?.copy(self?.engine.logsText() ?? "") }
        windowController.onCopyAnalysis = { [weak self] in
            guard let self else { return }
            self.copy(AnalysisText.render(self.engine.ruleReport()))
        }
        windowController.onCopyOutput = { [weak self] in self?.copy(self?.engine.snapshot().lastOutput ?? "") }
        windowController.onCopyToken = { [weak self] in self?.copy(self?.engine.apiToken() ?? "") }
        windowController.onSaveClients = { [weak self] specs in
            guard let self else { return "窗口已关闭" }
            let error = self.engine.replaceClients(specs)
            self.render()
            return error
        }
        windowController.onTestDetect = { [weak self] id in
            guard let self else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                _ = self.engine.testDetect(id)
                let snap = self.engine.snapshot()
                DispatchQueue.main.async {
                    self.applyTitle(snap)
                    self.render(snap)
                }
            }
        }
        windowController.onOpen = { [weak self] in self?.showWindow() }
        accountController.loadDisplay = { [weak self] in self?.engine.secretDisplay() ?? [] }
        accountController.onSave = { [weak self] client, kind, value in
            self?.engine.saveSecret(client: client, kind: kind, value: value)
        }
        accountController.onDelete = { [weak self] client, kind in
            self?.engine.deleteSecret(client: client, kind: kind)
        }
        accountController.onDiscover = { [weak self] in
            self?.engine.proposeMihomoSubscriptions(home: NSHomeDirectory()) ?? []
        }
        accountController.onConfirm = { [weak self] id in
            self?.engine.confirmProposal(id)
        }
        accountController.onRefresh = { [weak self] in
            self?.engine.refreshSavedSubscriptions() ?? ""
        }
        accountController.onRelogin = { [weak self] in
            self?.engine.relogin("jilianyun") ?? ""
        }
        accountController.loadShared = { [weak self] in self?.engine.sharedSubscriptions() ?? [] }
        accountController.onSaveShared = { [weak self] id, label, url, clients in
            self?.engine.saveSharedSubscription(id: id, label: label, url: url, clients: clients)
        }
        accountController.onDeleteShared = { [weak self] id in
            self?.engine.deleteSharedSubscription(id: id)
        }
        accountController.onInspect = { [weak self] id in
            self?.engine.inspectSharedSubscription(id: id) ?? ""
        }
        accountController.onPreview = { [weak self] id in
            self?.engine.previewSharedImport(id: id)
        }
        accountController.onConfirmImport = { [weak self] id in
            self?.engine.confirmSharedImport(id: id, home: NSHomeDirectory()) ?? ""
        }
    }

    final class WorkspaceLinkOpener: LinkOpening {
        func open(url: String) -> String? {
            guard let link = URL(string: url) else { return "链接无效" }
            return NSWorkspace.shared.open(link) ? nil : "没能打开小火箭"
        }
    }

    private func fill(_ menu: NSMenu) {
        let snap = engine.snapshot()
        menu.removeAllItems()
        let open = NSMenuItem(title: "打开主窗口", action: #selector(showWindow), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)
        let accounts = NSMenuItem(title: "账号与订阅", action: #selector(showAccounts), keyEquivalent: "")
        accounts.target = self
        menu.addItem(accounts)
        menu.addItem(.separator())
        let head = NSMenuItem(title: statusLine(snap), action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        menu.addItem(.separator())
        for line in snap.lines where line.enabled {
            let item = NSMenuItem(title: line.label, action: #selector(menuSwitch(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = line.id
            item.state = line.active ? .on : .off
            item.isEnabled = !snap.busy
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let speed = NSMenuItem(title: "测速", action: #selector(menuSpeed), keyEquivalent: "")
        speed.target = self
        speed.isEnabled = !snap.busy
        menu.addItem(speed)
        let refreshItem = NSMenuItem(title: "刷新", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        refreshItem.isEnabled = !snap.busy
        menu.addItem(refreshItem)
        let modeMenu = NSMenuItem(title: "切换模式", action: nil, keyEquivalent: "")
        let modeItems = NSMenu()
        for mode in SwitchMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(menuMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = engine.switchMode() == mode ? .on : .off
            modeItems.addItem(item)
        }
        modeMenu.submenu = modeItems
        menu.addItem(modeMenu)
        let auto = NSMenuItem(title: "自动换线", action: #selector(menuAuto), keyEquivalent: "")
        auto.target = self
        auto.state = snap.autoSwitch ? .on : .off
        menu.addItem(auto)
        menu.addItem(.separator())
        let copyOutput = NSMenuItem(title: "复制上次输出", action: #selector(menuCopyOutput), keyEquivalent: "")
        copyOutput.target = self
        copyOutput.isEnabled = !snap.lastOutput.isEmpty
        menu.addItem(copyOutput)
        let historyItem = NSMenuItem(title: "历史记录", action: #selector(menuHistory), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)
        let copyLogs = NSMenuItem(title: "复制切换记录", action: #selector(menuCopyLogs), keyEquivalent: "")
        copyLogs.target = self
        menu.addItem(copyLogs)
        menu.addItem(.separator())
        let install = NSMenuItem(title: "覆盖安装", action: #selector(overwriteInstall), keyEquivalent: "")
        install.target = self
        menu.addItem(install)
        menu.addItem(.separator())
        let version = NSMenuItem(title: AppVersion.display, action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func statusLine(_ snap: AppSnapshot) -> String {
        StatusText.menu(activeLabel: snap.activeLabel, proxy: snap.proxy)
    }

    private func tick() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let (snap, events) = self.engine.tick()
            DispatchQueue.main.async {
                self.notify(events)
                self.applyTitle(snap)
                self.render(snap)
            }
        }
    }

    private func refresh() {
        statusItem.button?.title = "换线·…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let (snap, events) = self.engine.refresh()
            DispatchQueue.main.async {
                self.notify(events)
                self.applyTitle(snap)
                self.render(snap)
            }
        }
    }

    private func speedtest() {
        statusItem.button?.title = "换线·测"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let (snap, _) = self.engine.speedtest()
            DispatchQueue.main.async {
                self.applyTitle(snap)
                self.render(snap)
            }
        }
    }

    private func analyze() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let report = self.engine.analyze()
            let snap = self.engine.snapshot()
            DispatchQueue.main.async {
                self.render(snap, report: report)
            }
        }
    }

    private func switchLine(_ id: String, source: SwitchOrigin) {
        statusItem.button?.title = "换线·切"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let attempt = self.engine.switchLine(id, source: source, reason: nil)
            DispatchQueue.main.async {
                if source == .hotkey || source == .cli || source == .api || source == .auto, attempt.ok {
                    self.notify([
                        AppEvent(title: "换线", body: attempt.message, key: "switched"),
                    ])
                }
                self.applyTitle(attempt.status)
                self.render(attempt.status)
            }
        }
    }

    private func cycle() {
        statusItem.button?.title = "换线·切"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let attempt = self.engine.cycle(source: .hotkey)
            DispatchQueue.main.async {
                if attempt.ok {
                    self.notify([AppEvent(title: "换线", body: attempt.message, key: "switched")])
                }
                self.applyTitle(attempt.status)
                self.render(attempt.status)
            }
        }
    }

    private func render(_ snap: AppSnapshot? = nil, report: AnalysisReport? = nil) {
        let snap = snap ?? engine.snapshot()
        applyTitle(snap)
        let shown = report ?? engine.ruleReport()
        let snooze = engine.snoozeStatus()
        windowController.snoozeActive = snooze.active
        windowController.snoozeRemaining = snooze.remainingSeconds(now: Date())
        windowController.modeTitle = engine.switchMode().title
        windowController.render(snap, report: shown, logs: engine.logsText(), tokenPath: engine.paths.token.path, monitorSummary: engine.monitorStatus().summary)
    }

    private func notify(_ events: [AppEvent]) {
        MacNotifications.deliver(events, authorized: notificationGranted)
    }

    private func applyTitle(_ snap: AppSnapshot) {
        statusItem.button?.title = snap.title
    }

    private func applyHotkey(_ enabled: Bool) {
        hotkeys.setEnabled(enabled)
        windowController.hotkeyMessage = enabled ? (hotkeys.lastError ?? HotkeySpec.summary) : "全局快捷键已关闭"
    }

    private func restartServer() {
        server?.stop()
        server = nil
        let snap = engine.snapshot()
        guard snap.apiEnabled else { return }
        let token = engine.apiToken()
        let owned = engine
        let api = LocalAPIServer { [weak self] request in
            let response = APIRouter.response(to: request, engine: owned, token: token)
            DispatchQueue.main.async { self?.render() }
            return response
        }
        do {
            let bound = try api.start(port: snap.apiPort)
            server = api
            engine.setAPIMessage("外部控制监听 127.0.0.1:\(bound.port)，令牌不在界面上明文显示")
        } catch {
            engine.setAPIMessage("外部控制启动失败：\(error)")
        }
    }

    private func setLaunch(_ on: Bool) {
        let binary = Bundle.main.executablePath ?? ""
        let message = MacLoginItem.apply(enabled: on, binary: binary)
        _ = engine.setLaunchAtLogin(on)
        windowController.launchMessage = message
        render()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func showAccounts() {
        accountController.show()
    }

    @objc private func showSelection() {
        showWindow()
    }

    private func stopDelaySweep() {
        delayGeneration += 1
    }

    private func measureDelays() {
        let rows = pickerRows()
        let jobs = DelayPlan.jobs(rows: rows)
        delayGeneration += 1
        let generation = delayGeneration
        paintPicker(measuring: !jobs.isEmpty, done: 0, total: jobs.count)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            for (index, job) in jobs.enumerated() {
                if generation != self.delayGeneration { return }
                _ = self.engine.measurePickerDelay(clientID: job.clientID, node: job.node, port: job.port)
                DispatchQueue.main.async {
                    guard generation == self.delayGeneration else { return }
                    self.paintPicker(measuring: true, done: index + 1, total: jobs.count)
                }
            }
            DispatchQueue.main.async {
                guard generation == self.delayGeneration else { return }
                self.paintPicker(measuring: false, done: jobs.count, total: jobs.count)
            }
        }
    }

    private func pickerRows() -> [PickerRow] {
        let snap = engine.snapshot()
        var nodesByClient: [String: [ClashNode]] = [:]
        for view in engine.controllerViews() {
            nodesByClient[view.clientID] = view.nodes
        }
        return NodePicker.rows(lines: snap.lines, nodesByClient: nodesByClient, delays: engine.storedDelays())
    }

    private func paintPicker(measuring: Bool, done: Int, total: Int) {
        selectionController.render(rows: pickerRows(), done: done, total: total, measuring: measuring)
    }

    private func activatePicker(_ row: PickerRow) {
        guard row.switchable else { return }
        statusItem.button?.title = "换线·切"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            if row.port > 0 {
                let attempt = self.engine.switchListener(clientID: row.clientID, port: row.port, source: .window)
                DispatchQueue.main.async {
                    self.applyTitle(attempt.status)
                    self.render(attempt.status)
                    if self.selectionController.window.isVisible {
                        self.paintPicker(measuring: false, done: 0, total: 0)
                    }
                }
                return
            }
            if row.kind == .node {
                _ = self.engine.selectMihomoNode(clientID: row.clientID, group: row.group, node: row.node)
            }
            let sameLine = self.engine.snapshot().active == row.clientID
            if row.kind == .client || !sameLine {
                let attempt = self.engine.switchLine(row.clientID, source: .window, reason: nil)
                DispatchQueue.main.async {
                    self.applyTitle(attempt.status)
                    self.render(attempt.status)
                    if self.selectionController.window.isVisible {
                        self.paintPicker(measuring: false, done: 0, total: 0)
                    }
                }
            } else {
                let snap = self.engine.snapshot()
                DispatchQueue.main.async {
                    self.applyTitle(snap)
                    self.render(snap)
                    if self.selectionController.window.isVisible {
                        self.paintPicker(measuring: false, done: 0, total: 0)
                    }
                }
            }
        }
    }

    @objc private func overwriteInstall() {
        let home = NSHomeDirectory()
        let outcome = AppInstall.replace(
            source: Bundle.main.bundleURL,
            destination: AppInstall.destination(home: home),
            supportDirectory: AppPaths.production(home: home).root
        )
        statusItem.button?.title = outcome.ok ? "换线·已装" : "换线·装失败"
        guard let relaunch = outcome.relaunch else { return }
        NSWorkspace.shared.open(relaunch)
        NSApp.terminate(nil)
    }

    @objc private func showWindow() {
        // The status-item menu is still tracking. Ordering the window inside that loop
        // leaves a menu-bar app in the background, and Stage Manager shows only a thumbnail.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.render()
            self.windowController.show()
        }
    }

    @objc private func menuSwitch(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switchLine(id, source: .menu)
    }

    @objc private func menuSpeed() { speedtest() }
    @objc private func menuRefresh() { refresh() }
    @objc private func menuMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = SwitchMode(rawValue: raw) else { return }
        _ = engine.setSwitchMode(mode)
        render()
    }

    @objc private func menuAuto() {
        let on = !engine.snapshot().autoSwitch
        _ = engine.setAuto(on)
        render()
    }
    @objc private func menuCopyOutput() { copy(engine.snapshot().lastOutput) }
    @objc private func menuCopyLogs() { copy(engine.logsText()) }
    @objc private func menuHistory() { windowController.showHistory() }
    @objc private func quit() { NSApp.terminate(nil) }
}

#else

@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let result = CLIMain.run(args)
        FileHandle.standardOutput.write(Data(result.body.utf8))
        exit(result.code)
    }
}

#endif
