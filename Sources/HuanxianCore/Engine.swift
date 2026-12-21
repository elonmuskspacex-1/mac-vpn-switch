import Foundation

public final class Engine {
    public let paths: AppPaths
    private let scripts: ScriptRunning
    private let prober: LatencyProbing
    private let clock: () -> Date
    private let env: [String: String]
    private let transport: InsightTransport
    private let sites: SiteChecking?
    private let secrets: SecretStoring
    private let subscription: SubscriptionApplying?
    private let login: LoginFilling?
    private let native: NativeControlling
    private let fetcher: SubscriptionFetching?
    private let links: LinkOpening?
    private let clashPictures: ClashPicturing?
    private let portClassifier: PortClassifying?
    private let tunActor: TunActing?
    private let appControl: AppControlling?
    private let download: DownloadMeasuring?
    private let linger: (TimeInterval) -> Void
    private let lock = NSLock()
    private let op = NSLock()
    private let systemReadLock = NSLock()
    private var systemReadBusy = false

    private var config: AppConfig
    private var clients: [ClientSpec]
    private var observations: [String: LineObservation] = [:]
    private var probes: [String: ProbeSample] = [:]
    private var consecutiveDown = 0
    private var lastSwitchAt: Date?
    private var busy = false
    private var lastOutput = ""
    private var wasHealthy: Bool?
    private var manualPending = 0
    private var apiMessage = "外部控制默认关闭"
    private var probeLog: [ProbeSample] = []
    private var detectLog: [DetectRecord] = []
    private var switchLog: [SwitchLogEntry] = []
    private var notified: [String: Date] = [:]
    private var cachedExternal: (at: Date, report: AnalysisReport)?
    private var scoreHistory: [String: [Scorecard]] = [:]
    private var lastSiteCheck: [String: Date] = [:]
    private var gapSince: Date?
    private var autoSwitchTimes: [Date] = []
    private var manualHoldUntil: Date?
    private var pinnedKey: LineKey?
    private var localNetworkUp = true
    private var forceSiteCheck = false
    private var checkCompleted = 0
    private var checkTotal = 0
    private var lastRecoveryAt: Date?
    private var recovering = false
    private var proposals: [Int: String] = [:]
    private var clashProviderName = "default"
    private var pauses: [String: LinePause] = [:]
    private var monitorLog: [MonitorRecord] = []
    private var notificationGrant = "unknown"
    private var monitorHits: [Date] = []
    private var probePausedAnyway = false
    private var lastClashPictureValue: ClashPicture?
    private var endpoints: [MihomoEndpoint] = []
    private var controllerPictures: [String: ClashPicture] = [:]
    private var delayMemory: [String: StoredDelay] = [:]
    private var lastTunOwner: TunOwner?
    private var tunNotes: [String: String] = [:]
    private var watchDown: [String: Bool] = [:]
    private var lastSystem = SystemView()
    private var lifeCancel = false
    private var downloadSpeeds: [String: Double] = [:]
    private var historyNotes: [HistoryNote] = []
    private var snooze = ShadowrocketSnooze.idle
    private var shadowrocketLeftAt: Date?
    private var lastRescueAt: Date?
    private var avoidClient: String?
    private var avoidUntil: Date?

    public init(
        scripts: ScriptRunning,
        prober: LatencyProbing,
        paths: AppPaths,
        clock: @escaping () -> Date = Date.init,
        env: [String: String]? = nil,
        transport: InsightTransport? = nil,
        vpnCtlPath: String? = nil,
        sites: SiteChecking? = nil,
        secrets: SecretStoring? = nil,
        subscription: SubscriptionApplying? = nil,
        login: LoginFilling? = nil,
        native: NativeControlling? = nil,
        fetcher: SubscriptionFetching? = nil,
        links: LinkOpening? = nil,
        clashPictures: ClashPicturing? = nil,
        portClassifier: PortClassifying? = nil,
        tunActor: TunActing? = nil,
        appControl: AppControlling? = nil,
        download: DownloadMeasuring? = nil,
        linger: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.scripts = scripts
        self.prober = prober
        self.paths = paths
        self.clock = clock
        self.env = env ?? AppEnvironment.runtime(ProcessInfo.processInfo.environment)
        self.transport = transport ?? URLSessionInsightTransport()
        self.sites = sites
        self.secrets = secrets ?? MemorySecretStore()
        self.subscription = subscription
        self.login = login
        self.native = native ?? EmptyNative()
        self.fetcher = fetcher
        self.links = links
        self.clashPictures = clashPictures
        self.portClassifier = portClassifier
        self.tunActor = tunActor
        self.appControl = appControl
        self.download = download
        self.linger = linger
        FileStore.ensureDirectory(paths.root)
        let scriptPath = vpnCtlPath ?? CtlPath.resolve(env: self.env, home: NSHomeDirectory())
        self.clients = ClientCatalog.loadOrCreate(at: paths.clients, vpnCtlPath: scriptPath)
        self.config = AppConfig.load(from: paths.config)
        self.probeLog = JSONLFile.load(ProbeSample.self, from: paths.probes)
        self.detectLog = JSONLFile.load(DetectRecord.self, from: paths.detects)
        self.switchLog = JSONLFile.load(SwitchLogEntry.self, from: paths.logs)
        let state = RuntimeState.load(from: paths.state)
        self.lastSwitchAt = state.lastSwitchAt
        self.notified = state.notified
        self.pauses = state.pauses
        self.monitorLog = MonitorBoard.trim(JSONLFile.load(MonitorRecord.self, from: paths.monitor), now: clock())
        if let data = try? Data(contentsOf: paths.scores),
           let cards = try? JSONCoders.decoder().decode([Scorecard].self, from: data) {
            for card in cards {
                scoreHistory[card.key.storageID, default: []].append(card)
            }
        }
        for sample in probeLog {
            probes[sample.client] = sample
        }
        historyNotes = JSONLFile.load(HistoryNote.self, from: paths.history)
        if let data = try? Data(contentsOf: paths.snooze),
           let saved = try? JSONCoders.decoder().decode(ShadowrocketSnooze.self, from: data) {
            snooze = saved
        }
        if let data = try? Data(contentsOf: paths.speeds),
           let saved = try? JSONCoders.decoder().decode([String: Double].self, from: data) {
            downloadSpeeds = saved
        }
        _ = TokenStore.loadOrCreate(at: paths.token)
        if !config.apiEnabled {
            apiMessage = "外部控制已关闭。打开后只监听 127.0.0.1。"
        }
    }

    public func apiToken() -> String {
        TokenStore.loadOrCreate(at: paths.token)
    }

    public func currentClients() -> [ClientSpec] {
        withLock { clients }
    }

    public func replaceClients(_ next: [ClientSpec]) -> String? {
        if let error = ClientCatalog.validationError(next) { return error }
        let clean = ClientCatalog.normalize(next)
        withLock {
            clients = clean
            let ids = Set(clean.map(\.id))
            observations = observations.filter { ids.contains($0.key) }
            ClientCatalog.save(clean, to: paths.clients)
        }
        return nil
    }

    public func testDetect(_ id: String) -> LineObservation? {
        op.lock()
        defer { op.unlock() }
        guard let spec = withLock({ clients.first { $0.id == id } }) else { return nil }
        let timeout = withLock { config.scriptTimeoutSeconds }
        let found: [LineObservation]
        if spec.mode == .vpnCtl {
            let group = withLock { clients.filter { $0.mode == .vpnCtl && $0.scriptPath == spec.scriptPath && $0.enabled } }
            found = CatalogDetector.detect(clients: group.isEmpty ? [spec] : group, scripts: scripts, timeout: timeout)
        } else {
            let result = scripts.run(scriptPath: spec.scriptPath, args: ["detect"], timeout: timeout)
            found = [DetectMerge.adapter(result, client: spec)]
        }
        return withLock {
            _ = applyObservations(found)
            return observations[id]
        }
    }

    public func snapshot() -> AppSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshotUnlocked()
    }

    public func explainAuto() -> String {
        lock.lock()
        defer { lock.unlock() }
        return explain(decisionUnlocked())
    }

    public func refresh() -> (AppSnapshot, [AppEvent]) {
        op.lock()
        defer { op.unlock() }
        return refreshHoldingOp(auto: false)
    }

    public func tick() -> (AppSnapshot, [AppEvent]) {
        guard op.try() else {
            return (snapshot(), [])
        }
        defer { op.unlock() }
        return refreshHoldingOp(auto: true)
    }

    public func speedtest() -> (AppSnapshot, [AppEvent]) {
        op.lock()
        defer { op.unlock() }
        speedtestHoldingOp()
        let snap = withLock { snapshotUnlocked() }
        return (snap, [])
    }

    @discardableResult
    public func setAuto(_ enabled: Bool) -> AppSnapshot {
        withLock {
            config.autoSwitchEnabled = enabled
            saveConfigUnlocked()
            return snapshotUnlocked()
        }
    }

    @discardableResult
    public func setAutoTun(_ enabled: Bool) -> String {
        withLock {
            config.autoTunEnabled = enabled
            saveConfigUnlocked()
        }
        if enabled {
            return applyAutoTun()
        }
        return "自动 TUN 已关闭，切换线路时不改 TUN"
    }

    @discardableResult
    public func setAutoManage(_ enabled: Bool) -> String {
        withLock {
            config.autoManageClients = enabled
            saveConfigUnlocked()
        }
        return enabled ? "自动管理客户端已打开。切换时会退出其它已配置的客户端。" : "自动管理客户端已关闭。切换不会退出任何客户端。"
    }

    public func cancelClientWork() {
        lifeCancel = true
    }

    public func startClient(_ id: String) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        guard op.try() else { return "正在处理，请稍后再试" }
        defer { op.unlock() }
        lifeCancel = false
        withLock { busy = true }
        defer { withLock { busy = false } }
        return launchHolding(id)
    }

    public func quitClient(_ id: String) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        guard op.try() else { return "正在处理，请稍后再试" }
        defer { op.unlock() }
        lifeCancel = false
        withLock { busy = true }
        defer { withLock { busy = false } }
        return quitHolding(id)
    }

    public func restartClient(_ id: String) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        guard op.try() else { return "正在处理，请稍后再试" }
        defer { op.unlock() }
        lifeCancel = false
        withLock { busy = true }
        defer { withLock { busy = false } }
        let stopped = quitHolding(id)
        if stopped.contains("超时") || stopped.contains("仍在") || stopped.contains("没有强行") || stopped.contains("禁止切换") {
            return stopped + "。没有再次启动。"
        }
        if lifeCancel { return "已取消。没有再次启动。" }
        return launchHolding(id)
    }

    private func launchHolding(_ id: String) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        if let refusal = ClientManage.launchRefusal(id) { return refusal }
        guard let appControl else { return "当前环境不能启动客户端" }
        if lifeCancel { return "已取消" }
        let result = appControl.launch(clientID: id)
        if result.code == 126 { return "禁止切换" }
        if result.code != 0 {
            return "启动失败：\(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
        if waitUntil(id, running: true, timeout: 6) { return "已启动\(label(id))" }
        return "已发出启动，进程尚未起来。已停止重试。"
    }

    private func quitHolding(_ id: String) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        let system = native.readSystem()
        if let refusal = ClientManage.quitRefusal(clientID: id, system: system) { return refusal }
        guard let appControl else { return "当前环境不能退出客户端" }
        let result = appControl.requestQuit(clientID: id, pids: ClientManage.pids(clientID: id, system: system))
        if result.code == 126 { return "禁止切换" }
        if lifeCancel { return "已取消" }
        if !waitUntil(id, running: false, timeout: 6) {
            return "退出超时，进程仍在，没有强行结束。"
        }
        let presence = ClientManage.presence(clientID: id, system: native.readSystem())
        if presence.tunnelLeft {
            return "主进程已退出，隧道仍在，没有强行结束，已停止后续操作。"
        }
        return "已退出\(label(id))"
    }

    private func waitUntil(_ id: String, running: Bool, timeout: TimeInterval) -> Bool {
        let start = clock()
        while clock().timeIntervalSince(start) < timeout {
            if lifeCancel { return false }
            let presence = ClientManage.presence(clientID: id, system: native.readSystem())
            if presence.appRunning == running { return true }
            linger(0.2)
        }
        let presence = ClientManage.presence(clientID: id, system: native.readSystem())
        return presence.appRunning == running
    }

    private struct TunnelCloseResult {
        var action: TunnelHandoff.Action
        var error: String?
    }

    /// The client that currently owns the system proxy. Empty when the proxy is off or matches nobody.
    private func proxyClientID(system: SystemView) -> String {
        let port = TunnelHandoff.originalProxy(system)?.port ?? 0
        guard port > 0 else { return "" }
        let rows = withLock { clients }
        let ends = withLock { endpoints }
        for client in rows where client.enabled {
            let discovered = ends.first { $0.clientID == client.id }?.mixedPort ?? 0
            let known = discovered > 0 ? discovered : client.proxyPort
            if known == port { return client.id }
        }
        return ""
    }

    /// Turns the current tunnel off and waits until its utun is no longer the default route.
    /// Does not quit the process, and does not enable TUN on the target.
    private func closeCurrentTunnel(clientID: String, targetID: String) -> TunnelCloseResult {
        if clientID.isEmpty || clientID == targetID {
            return TunnelCloseResult(action: .none, error: nil)
        }
        let system = native.readSystem()
        let services = native.vpnServices()
        let action = TunnelHandoff.plan(
            clientID: clientID,
            system: system,
            services: services,
            canPatch: canPatch(clientID),
            canAccessibility: canUseAccessibility(clientID)
        )
        switch action {
        case .none:
            return TunnelCloseResult(action: .none, error: nil)
        case .needController:
            return TunnelCloseResult(action: .none, error: "\(label(clientID)) 的 TUN 还开着，但没有可用的控制器，没有切换。系统代理未改。")
        case .needAccessibility:
            return TunnelCloseResult(action: .none, error: "SwiftGate 的 TUN 还开着，换线关不掉，没有切换。请先在 SwiftGate 里关掉 TUN。系统代理未改。")
        case .unknown:
            return TunnelCloseResult(action: .none, error: "当前线路的隧道还开着，换线不知道怎么关，没有切换。系统代理未改。")
        case .systemVPN(let service):
            _ = native.stopVPN(service)
            if !tunnelIsDown(clientID) {
                _ = native.openURL(ShadowrocketVPN.disconnectURL)
            }
            if !tunnelIsDown(clientID) {
                if !serviceStillConnected(service) {
                    _ = native.startVPN(service)
                }
                return TunnelCloseResult(action: .none, error: "没能确认小火箭的系统 VPN 已断开，默认路由仍走它的隧道。系统代理未改。")
            }
            return TunnelCloseResult(action: .systemVPN(service), error: nil)
        case .urlScheme:
            _ = native.openURL(ShadowrocketVPN.disconnectURL)
            if !tunnelIsDown(clientID) {
                return TunnelCloseResult(action: .none, error: "没找到小火箭的系统 VPN 服务，地址唤起也没有断开隧道。系统代理未改。")
            }
            let service = native.vpnServices().first { $0.shadowrocket }?.id ?? ""
            return TunnelCloseResult(action: service.isEmpty ? .urlScheme : .systemVPN(service), error: nil)
        case .controller:
            let message = applyTunStep(clientID: clientID, enabled: false)
            if tunnelIsDown(clientID) {
                return TunnelCloseResult(action: .controller, error: nil)
            }
            _ = applyTunStep(clientID: clientID, enabled: true)
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return TunnelCloseResult(action: .none, error: "没能关掉\(label(clientID))的 TUN。\(detail) 系统代理未改。")
        case .accessibility:
            let message = applyTunStep(clientID: clientID, enabled: false)
            if !tunnelIsDown(clientID) {
                _ = applyTunStep(clientID: clientID, enabled: true)
                return TunnelCloseResult(action: .none, error: "没能关掉 SwiftGate 的 TUN。\(message) 系统代理未改。")
            }
            return TunnelCloseResult(action: .accessibility, error: nil)
        }
    }

    private func tunnelIsDown(_ clientID: String) -> Bool {
        if TunnelHandoff.isUp(clientID: clientID, system: native.readSystem(), services: native.vpnServices()) == false {
            return true
        }
        for _ in 0..<8 {
            linger(0.4)
            if !TunnelHandoff.isUp(clientID: clientID, system: native.readSystem(), services: native.vpnServices()) {
                return true
            }
        }
        return false
    }

    private func serviceStillConnected(_ service: String) -> Bool {
        native.vpnServices().contains { $0.id == service && $0.connected }
    }

    private func canPatch(_ clientID: String) -> Bool {
        if case .patch = capability(clientID) { return tunActor != nil }
        return false
    }

    private func canUseAccessibility(_ clientID: String) -> Bool {
        if case .accessibility = capability(clientID) { return tunActor != nil }
        return false
    }

    /// Puts the previous tunnel and system proxy back. Called only after the current tunnel was closed or the proxy was touched.
    private func rollbackTunnel(_ closed: TunnelHandoff.Action, original: SystemView, proxyClient: String, touchedProxy: Bool) -> String {
        var notes: [String] = []
        switch closed {
        case .systemVPN(let service):
            let started = native.startVPN(service)
            if started.code != 0 {
                notes.append("重新连接原来的系统 VPN 失败")
            }
        case .controller, .accessibility:
            let message = applyTunStep(clientID: proxyClient, enabled: true)
            if !message.contains("已打开") {
                notes.append(message)
            }
        case .urlScheme:
            notes.append("小火箭隧道是用地址唤起断开的，请在小火箭里重新连接")
        case .none, .needController, .needAccessibility, .unknown:
            break
        }
        if touchedProxy, let previous = TunnelHandoff.originalProxy(original) {
            let restored = native.setProxy(port: previous.port, kind: previous.kind)
            if restored.code != 0 {
                notes.append("恢复原来的系统代理失败")
            }
        }
        return notes.joined(separator: "。")
    }

    /// Runs inside the one switch operation. Does nothing while auto-manage is off.
    /// A stuck tunnel stops the switch before the proxy changes. Others are quit only after the new proxy is in place.
    private func manageAroundProxy(spec: ClientSpec, port: Int, apply: () -> CtlResult) -> (CtlResult, String) {
        guard withLock({ config.autoManageClients }) else { return (apply(), "") }
        if env["HUANXIAN_FORBID_SWITCH"] == "1" {
            return (CtlResult(code: 126, stdout: "", stderr: "forbidden: activate blocked by HUANXIAN_FORBID_SWITCH\n"), "")
        }
        if let stuck = releaseStuckTunnels(except: spec.id) {
            return (CtlResult(code: 1, stdout: "", stderr: stuck + "\n"), stuck)
        }
        if let failure = ensureTarget(spec) {
            return (CtlResult(code: 1, stdout: "", stderr: failure + "\n"), failure)
        }
        let switched = apply()
        if switched.code != 0 { return (switched, "") }
        let after = native.readSystem()
        let sawProxy = after.httpEnabled || after.httpsEnabled || after.socksEnabled
        if sawProxy && !ProxyPlan.matches(system: after, port: port, kind: spec.proxyProtocol) {
            return (CtlResult(code: 1, stdout: "", stderr: "系统代理读回不是 127.0.0.1:\(port)，没有继续退出其它客户端。\n"), "")
        }
        let leftover = retireOthers(keeping: spec.id)
        return (switched, leftover)
    }

    private func releaseStuckTunnels(except target: String) -> String? {
        let ids = withLock { clients.map(\.id) }.filter { $0 != target && ClientManage.supported($0) }
        for id in ids {
            let presence = ClientManage.presence(clientID: id, system: native.readSystem())
            if presence.tunnelLeft && !presence.appRunning {
                _ = quitHolding(id)
                let again = ClientManage.presence(clientID: id, system: native.readSystem())
                if again.tunnelLeft || again.appRunning {
                    return "旧隧道无法释放（\(label(id))）。已停止切换，系统代理未改。"
                }
            }
        }
        return nil
    }

    private func ensureTarget(_ spec: ClientSpec) -> String? {
        let presence = ClientManage.presence(clientID: spec.id, system: native.readSystem())
        if presence.appRunning { return nil }
        if ClientManage.launchRefusal(spec.id) != nil { return nil }
        let started = launchHolding(spec.id)
        if started.contains("禁止切换") || started.contains("失败") || started.contains("尚未") || started.contains("停止重试") {
            return "启动\(label(spec.id))没有完成：\(started) 系统代理未改。"
        }
        return nil
    }

    private func retireOthers(keeping target: String) -> String {
        let system = native.readSystem()
        let others = ClientManage.othersRunning(selected: target, configured: withLock { clients.map(\.id) }, system: system)
        var notes: [String] = []
        for id in others {
            if lifeCancel {
                notes.append("已取消，没有继续退出其余客户端")
                break
            }
            let text = quitHolding(id)
            if text.contains("仍在") || text.contains("隧道") || text.contains("超时") {
                notes.append("\(label(id))：\(text)已停止后续操作。")
                break
            }
        }
        if notes.isEmpty { return "" }
        return "未独占：" + notes.joined()
    }

    public func setTunWatchHosts(_ hosts: [String]) {
        withLock {
            config.tunWatchHosts = hosts
            saveConfigUnlocked()
        }
    }

    public func noteTunWatch(clientID: String, down: Bool) {
        withLock { watchDown[clientID] = down }
    }

    public func tunStatus(clientID: String? = nil) -> String {
        let snap = snapshot()
        let rows = snap.lines.filter { clientID == nil || $0.id == clientID }
        if let clientID, rows.isEmpty { return "线路列表里没有 \(clientID)" }
        var lines = rows.map { line in
            let state = line.tunOn ? "开" : "关"
            let extra = line.tunDetail.isEmpty ? "" : " \(line.tunDetail)"
            return "\(line.id) TUN \(state)\(extra)"
        }
        lines.insert(snap.autoTun ? "自动 TUN 开" : "自动 TUN 关", at: 0)
        return lines.joined(separator: "\n")
    }

    /// Manual on/off. Returns before any controller or accessibility request when switching is forbidden.
    public func setTun(clientID: String, enabled: Bool) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" {
            return "禁止切换"
        }
        guard withLock({ clients.contains { $0.id == clientID } }) else { return "未知线路" }
        let system = native.readSystem()
        withLock { lastTunOwner = TunSighting.owner(system: system) }
        if enabled {
            let owner = withLock { lastTunOwner }
            if let message = TunPlan.conflict(enabling: clientID, owner: owner, canDisable: { self.canDisable($0) }) {
                withLock { tunNotes[clientID] = message }
                return message
            }
            let already = controllableOn(owner: owner)
            for step in TunPlan.steps(enabling: clientID, controllableOn: already) {
                let message = applyTunStep(clientID: step.clientID, enabled: step.enable)
                if !step.enable && message.contains("失败") { return message }
                if step.enable { return message }
            }
        }
        return applyTunStep(clientID: clientID, enabled: false)
    }

    /// Does nothing while the global switch is off, including after a line change.
    public func applyAutoTun() -> String {
        let auto = withLock { config.autoTunEnabled }
        guard auto else { return "自动 TUN 关着，不改" }
        if env["HUANXIAN_FORBID_SWITCH"] == "1" {
            return "禁止切换"
        }
        let current = withLock { currentSummaryUnlocked().id }
        guard !current.isEmpty else { return "没有当前线路" }
        let reachable = withLock { probes[current]?.reachable }
        let watched = withLock { watchDown[current] == true }
        let system = native.readSystem()
        let kernel = kernelUp(clientID: current, system: system)
        guard let decision = TunPolicy.decision(
            autoEnabled: true,
            isCurrent: true,
            proxyReachable: reachable,
            kernelUp: kernel,
            watchedDown: watched
        ) else {
            return "自动 TUN 关着，不改"
        }
        withLock { lastTunOwner = TunSighting.owner(system: system) }
        if decision.enable {
            let message = setTun(clientID: current, enabled: true)
            return decision.reason + "。" + message
        }
        let owner = withLock { lastTunOwner }
        if let owner, canDisable(owner.clientID) {
            let message = setTun(clientID: owner.clientID, enabled: false)
            return decision.reason + "。" + message
        }
        return decision.reason
    }

    private func canDisable(_ clientID: String) -> Bool {
        switch capability(clientID) {
        case .manual: return false
        case .patch, .accessibility: return tunActor != nil
        }
    }

    private func controllableOn(owner: TunOwner?) -> [String] {
        guard let owner, canDisable(owner.clientID) else { return [] }
        return [owner.clientID]
    }

    private func capability(_ clientID: String) -> TunCapability {
        let endpoint = withLock { endpoints.first { $0.clientID == clientID } }
        let hasController = (endpoint?.controllerPort ?? 0) > 0 || !(endpoint?.controllerSocket ?? "").isEmpty
        let hasSecret = !(endpoint?.secret ?? "").isEmpty
        return TunRoute.capability(clientID: clientID, hasController: hasController, hasSecret: hasSecret)
    }

    private func kernelUp(clientID: String, system: SystemView) -> Bool {
        let endpoint = withLock { endpoints.first { $0.clientID == clientID } }
        let port = (endpoint?.mixedPort ?? 0) > 0 ? (endpoint?.mixedPort ?? 0) : (withLock { clients.first { $0.id == clientID }?.proxyPort } ?? 0)
        return port > 0 && system.listener(port: port) != nil
    }

    private func applyTunStep(clientID: String, enabled: Bool) -> String {
        switch capability(clientID) {
        case .manual(let text):
            withLock { tunNotes[clientID] = text }
            return text
        case .patch:
            guard let tunActor else { return "当前环境不能开关 TUN" }
            guard let endpoint = withLock({ endpoints.first { $0.clientID == clientID } }) else {
                return "没有控制器"
            }
            let message = tunActor.patch(endpoint: endpoint, enabled: enabled)
            let note = enabled ? message + "。" + TunRoute.authorizationHint : message
            withLock { tunNotes[clientID] = note }
            return note
        case .accessibility:
            guard let tunActor else {
                let text = "请在 SwiftGate 里手动开 TUN 模式"
                withLock { tunNotes[clientID] = text }
                return text
            }
            let message = tunActor.toggleAccessibility(clientID: clientID, enabled: enabled)
            withLock { tunNotes[clientID] = message }
            return message
        }
    }

    @discardableResult
    public func setAPIEnabled(_ enabled: Bool) -> AppSnapshot {
        withLock {
            config.apiEnabled = enabled
            apiMessage = enabled ? "外部控制准备监听 127.0.0.1:\(config.apiPort)" : "外部控制已关闭"
            saveConfigUnlocked()
            return snapshotUnlocked()
        }
    }

    public func setAPIPort(_ port: Int) -> String? {
        guard (1024...65535).contains(port) else { return "端口需要在 1024 到 65535 之间" }
        withLock {
            config.apiPort = port
            saveConfigUnlocked()
        }
        return nil
    }

    public func setAPIMessage(_ message: String) {
        withLock { apiMessage = message }
    }

    @discardableResult
    public func setHotkey(_ enabled: Bool) -> AppSnapshot {
        withLock {
            config.hotkeyEnabled = enabled
            saveConfigUnlocked()
            return snapshotUnlocked()
        }
    }

    @discardableResult
    public func setLaunchAtLogin(_ enabled: Bool) -> AppSnapshot {
        withLock {
            config.launchAtLogin = enabled
            saveConfigUnlocked()
            return snapshotUnlocked()
        }
    }

    public func setExternalAI(enabled: Bool, endpoint: String?, model: String?) -> String? {
        let nextEndpoint = endpoint ?? withLock { config.externalAIEndpoint }
        let nextModel = model ?? withLock { config.externalAIModel }
        if enabled {
            guard EndpointCheck.validate(nextEndpoint) != nil else {
                return "外部分析地址需要是 http 或 https"
            }
            guard SecretStore.aiKey(env: env, directory: paths.root) != nil else {
                return "没有找到密钥。请设置环境变量 HUANXIAN_AI_API_KEY，或把密钥写入应用支持目录里的 ai.key"
            }
        }
        withLock {
            config.externalAIEnabled = enabled
            config.externalAIEndpoint = nextEndpoint
            config.externalAIModel = nextModel
            if !enabled { cachedExternal = nil }
            saveConfigUnlocked()
        }
        return nil
    }

    public func replaceConfig(_ body: (inout AppConfig) -> Void) {
        withLock {
            body(&config)
            config.clamp()
            saveConfigUnlocked()
        }
    }

    public func switchListener(clientID: String, port: Int, source: SwitchOrigin) -> SwitchAttempt {
        if source != .auto {
            withLock { manualPending += 1 }
        }
        defer {
            if source != .auto {
                withLock { manualPending -= 1 }
            }
        }
        op.lock()
        defer { op.unlock() }
        return performHoldingOp(client: clientID, source: source, reason: "节点端口 \(port)", listenerPort: port)
    }

    public func switchLine(_ client: String, source: SwitchOrigin, reason: String?) -> SwitchAttempt {
        if source != .auto {
            withLock { manualPending += 1 }
        }
        defer {
            if source != .auto {
                withLock { manualPending -= 1 }
            }
        }
        op.lock()
        defer { op.unlock() }
        return performHoldingOp(client: client, source: source, reason: reason, listenerPort: nil)
    }

    public func cycle(source: SwitchOrigin) -> SwitchAttempt {
        let active = snapshot().active
        guard let next = ClientCatalog.nextEnabled(after: active, in: currentClients()) else {
            let snap = snapshot()
            return SwitchAttempt(ok: false, error: "no_client", message: "没有已启用的线路", retryAfterSeconds: nil, log: nil, status: snap)
        }
        return switchLine(next.id, source: source, reason: "按顺序切换到下一条")
    }

    public func setNotificationGrant(_ granted: Bool?) {
        withLock {
            if let granted {
                notificationGrant = granted ? "granted" : "denied"
            } else {
                notificationGrant = "unknown"
            }
        }
    }

    public func monitorStatus() -> MonitorStatus {
        withLock { monitorStatusUnlocked() }
    }

    public func monitorPage(limit: Int, before: Date?) -> MonitorPage {
        withLock {
            MonitorPage(ok: true, records: MonitorBoard.page(monitorLog, limit: limit, before: before), limit: min(max(1, limit), MonitorBoard.pageLimit))
        }
    }

    public func allowMonitorRead(now: Date) -> Bool {
        withLock {
            monitorHits = monitorHits.filter { now.timeIntervalSince($0) < MonitorBoard.readWindow }
            if monitorHits.count >= MonitorBoard.readLimit { return false }
            monitorHits.append(now)
            return true
        }
    }

    private func monitorStatusUnlocked() -> MonitorStatus {
        let stamps = lastSiteCheck.merging(probes.mapValues(\.at)) { left, right in max(left, right) }
        return MonitorBoard.make(
            lines: snapshotUnlocked().lines,
            checkedAt: stamps,
            now: clock(),
            staleAfter: config.probeStaleSeconds,
            notification: notificationGrant
        )
    }

    private func recordMonitorUnlocked(now: Date) {
        let status = monitorStatusUnlocked()
        monitorLog.append(MonitorRecord(at: now, summary: status.summary, anomalyIDs: status.anomalies.map(\.id)))
        monitorLog = MonitorBoard.trim(monitorLog, now: now)
        JSONLFile.save(monitorLog, to: paths.monitor)
    }

    public func recentLogs(limit: Int) -> [SwitchLogEntry] {
        withLock {
            Array(switchLog.suffix(max(1, min(limit, 500))))
        }
    }

    public func logsText(limit: Int = 200) -> String {
        LogText.render(recentLogs(limit: limit))
    }

    public func metrics(limit: Int = 200) -> MetricsDump {
        withLock {
            let count = max(1, min(limit, 500))
            return MetricsDump(
                ok: true,
                probes: Array(probeLog.suffix(count)),
                detects: Array(detectLog.suffix(count)),
                switches: Array(switchLog.suffix(count))
            )
        }
    }

    public func ruleReport() -> AnalysisReport {
        let data = withLock { (probeLog, detectLog, switchLog, clients, clock()) }
        return Analyzer.report(probes: data.0, detects: data.1, switches: data.2, now: data.4, clients: data.3)
    }

    public func analyze() -> AnalysisReport {
        let rules = ruleReport()
        let context = withLock { (config.externalAIEnabled, config.externalAIEndpoint, config.externalAIModel, probeLog, detectLog) }
        guard context.0 else { return rules }
        guard let url = EndpointCheck.validate(context.1) else {
            var report = rules
            report.reasons.append("外部分析地址无效，已使用本机规则。")
            return report
        }
        guard let key = SecretStore.aiKey(env: env, directory: paths.root) else {
            var report = rules
            report.reasons.append("外部分析没有密钥，已使用本机规则。")
            return report
        }
        var payload = InsightMerge.payload(report: rules, probes: context.3, detects: context.4)
        if !context.2.isEmpty, var object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
            object["model"] = context.2
            if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
                payload = data
            }
        }
        switch transport.post(url: url, body: payload, apiKey: key) {
        case .failure:
            var report = rules
            report.reasons.append("外部分析不可用，已使用本机规则。")
            return report
        case .success(let data):
            guard let advice = InsightMerge.parse(data) else {
                var report = rules
                report.reasons.append("外部分析不可用，已使用本机规则。")
                return report
            }
            let merged = InsightMerge.apply(rules: rules, advice: advice, now: clock())
            withLock { cachedExternal = (clock(), merged) }
            return merged
        }
    }

    private func refreshHoldingOp(auto: Bool) -> (AppSnapshot, [AppEvent]) {
        var events: [AppEvent] = []
        events.append(contentsOf: detectAllHoldingOp())
        events.append(contentsOf: advanceSnoozeHoldingOp())
        events.append(contentsOf: smartRecoverHoldingOp(rescue: false))
        if sites != nil {
            events.append(contentsOf: runHealthHoldingOp())
            events.append(contentsOf: smartRecoverHoldingOp(rescue: true))
        } else if auto && withLock({ manualPending == 0 && config.autoSwitchEnabled }) {
            events.append(contentsOf: autoHoldingOp())
        }
        events.append(contentsOf: collectAnomalies())
        if withLock({ config.autoTunEnabled }) {
            _ = applyAutoTun()
        }
        let snap = withLock { () -> AppSnapshot in
            recordMonitorUnlocked(now: clock())
            return snapshotUnlocked()
        }
        return (snap, events)
    }

    private func detectAllHoldingOp() -> [AppEvent] {
        let rows = withLock { clients }
        let timeout = withLock { config.scriptTimeoutSeconds }
        let system = readSystemLimited()
        withLock {
            lastSystem = system
            lastTunOwner = TunSighting.owner(system: system)
        }
        let configs = readableConfigs(system)
        let records = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        let discovered = MihomoFamily.discover(
            records: records,
            tcp: system.listeners,
            unix: system.unixSockets,
            configs: configs,
            probes: classified(records: records, tcp: system.listeners, configs: configs)
        )
        withLock { endpoints = discovered }
        let picture = clashPicture(for: rows, system: system, endpoints: discovered)
        var pictures: [String: ClashPicture] = [:]
        if let picture { pictures["clash"] = picture }
        for endpoint in discovered where endpoint.clientID != "clash" {
            if endpoint.secret.isEmpty && endpoint.note.contains("需要密钥") { continue }
            if let shot = controllerPicture(endpoint) { pictures[endpoint.clientID] = shot }
        }
        withLock { controllerPictures = pictures }
        let found = CatalogDetector.detect(
            clients: rows,
            scripts: scripts,
            timeout: timeout,
            system: system,
            clash: picture,
            endpoints: discovered,
            pictures: pictures
        )
        return withLock { applyObservations(found) }
    }

    public func latestClashPicture() -> ClashPicture? {
        withLock { lastClashPictureValue }
    }

    public func controllerViews() -> [(clientID: String, note: String, nodes: [ClashNode])] {
        withLock {
            var seen = Set<String>()
            var rows: [(clientID: String, note: String, nodes: [ClashNode])] = []
            for (id, picture) in controllerPictures {
                seen.insert(id)
                var nodes = picture.listedNodes
                if !nodes.contains(where: \.selectable) {
                    nodes.append(contentsOf: listenerNodesUnlocked(clientID: id))
                }
                rows.append((id, NativeLogic.clashDetail(portOpen: true, picture: picture), nodes))
            }
            for endpoint in endpoints where !seen.contains(endpoint.clientID) && !endpoint.nodePorts.isEmpty {
                rows.append((endpoint.clientID, endpoint.note, listenerNodesUnlocked(clientID: endpoint.clientID)))
            }
            return rows
        }
    }

    private func listenerNodesUnlocked(clientID: String) -> [ClashNode] {
        guard let endpoint = endpoints.first(where: { $0.clientID == clientID }) else { return [] }
        let current = observations[clientID]?.isCurrent == true
        let currentPort = Self.portNumber(observations[clientID]?.proxy ?? "")
        return endpoint.nodePorts.map { port in
            ClashNode(name: "节点 \(port)", group: "listener", selectable: true, selected: current && port == currentPort, port: port)
        }
    }

    private static func portNumber(_ proxy: String) -> Int {
        Int(proxy.split(separator: ":").last.map(String.init) ?? "") ?? 0
    }

    public func selectMihomoNode(clientID: String, group: String, node: String) -> String {
        let endpoint = withLock { endpoints.first { $0.clientID == clientID } }
        guard let endpoint, endpoint.controllerPort > 0 || !endpoint.controllerSocket.isEmpty else {
            return "没有控制器，按整个客户端检测"
        }
        guard let clashPictures else { return "当前环境不能切换节点" }
        let result = clashPictures.selectNode(
            port: endpoint.controllerPort,
            unixPath: endpoint.controllerSocket,
            secret: endpoint.secret.isEmpty ? nil : endpoint.secret,
            group: group,
            node: node
        )
        let message = result.code == 126 ? "禁止切换节点" : (result.code == 0 ? "已切换节点" : "切换节点失败")
        withLock {
            if result.code == 0, var picture = controllerPictures[clientID] {
                picture.listedNodes = picture.listedNodes.map { item in
                    var copy = item
                    copy.selected = item.name == node && item.selectable
                    return copy
                }
                controllerPictures[clientID] = picture
                if clientID == "clash" { lastClashPictureValue = picture }
            }
            _ = appendLogUnlocked(source: .window, from: "", to: clientID, reason: "切换节点 \(node)", ok: result.code == 0, exitCode: Int(result.code), output: "")
        }
        return message
    }

    public func storedDelays() -> [StoredDelay] {
        withLock { delayMemory.values.sorted { $0.clientID + $0.node < $1.clientID + $1.node } }
    }

    /// One generate_204 through the client port, or one controller `/delay` for a node. Does not score sites or switch.
    public func measurePickerDelay(clientID: String, node: String, port: Int = 0) -> StoredDelay {
        let context = withLock { () -> (endpoint: MihomoEndpoint?, port: Int, proto: ProxyProtocol) in
            let endpoint = endpoints.first { $0.clientID == clientID }
            let spec = clients.first { $0.id == clientID }
            let discovered = endpoint?.mixedPort ?? 0
            let port = discovered > 0 ? discovered : (spec?.proxyPort ?? 0)
            return (endpoint, port, spec?.proxyProtocol ?? .http)
        }
        let sample: StoredDelay
        if port > 0 {
            let probe = prober.measure(client: clientID, port: port, proxyProtocol: context.proto, timeout: 5)
            sample = StoredDelay(clientID: clientID, node: node, milliseconds: probe.latencyMs, timedOut: probe.latencyMs == nil)
        } else if !node.isEmpty {
            if let endpoint = context.endpoint, let clashPictures,
               endpoint.controllerPort > 0 || !endpoint.controllerSocket.isEmpty {
                let result = clashPictures.nodeDelay(
                    port: endpoint.controllerPort,
                    unixPath: endpoint.controllerSocket,
                    secret: endpoint.secret.isEmpty ? nil : endpoint.secret,
                    node: node
                )
                sample = StoredDelay(clientID: clientID, node: node, milliseconds: result.milliseconds, timedOut: result.timedOut)
            } else {
                sample = StoredDelay(clientID: clientID, node: node, milliseconds: nil, timedOut: true)
            }
        } else if context.port > 0 {
            let probe = prober.measure(client: clientID, port: context.port, proxyProtocol: context.proto, timeout: 5)
            sample = StoredDelay(clientID: clientID, node: "", milliseconds: probe.latencyMs, timedOut: probe.latencyMs == nil)
        } else {
            sample = StoredDelay(clientID: clientID, node: "", milliseconds: nil, timedOut: true)
        }
        withLock { delayMemory[clientID + "\u{1f}" + node] = sample }
        return sample
    }

    private func controllerPicture(_ endpoint: MihomoEndpoint) -> ClashPicture? {
        guard let clashPictures else { return nil }
        let secret = endpoint.secret.isEmpty ? nil : endpoint.secret
        if endpoint.controllerPort > 0 {
            return clashPictures.picture(port: endpoint.controllerPort, secret: secret)
        }
        if !endpoint.controllerSocket.isEmpty {
            return clashPictures.pictureUnix(path: endpoint.controllerSocket, secret: secret)
        }
        return nil
    }

    private func readableConfigs(_ system: SystemView) -> [String: String] {
        var configs: [String: String] = [:]
        let sources = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        for record in sources {
            let launch = MihomoFamily.parseLaunch(record.command)
            var paths: [String] = []
            if !launch.file.isEmpty && launch.file != "-" { paths.append(launch.file) }
            if !launch.dir.isEmpty {
                paths.append(launch.dir + "/config.yaml")
                paths.append(launch.dir + "/config.yml")
            }
            for path in paths {
                guard let text = try? String(contentsOfFile: path, encoding: .utf8), text.count < 2_000_000 else { continue }
                configs[path] = text
                break
            }
        }
        return configs
    }

    private func rediscover() -> [MihomoEndpoint] {
        let system = native.readSystem()
        let configs = readableConfigs(system)
        let records = system.records.isEmpty
            ? system.commandLines.map { ProcessRecord(pid: 0, name: "", command: $0) }
            : system.records
        let found = MihomoFamily.discover(
            records: records,
            tcp: system.listeners,
            unix: system.unixSockets,
            configs: configs,
            probes: classified(records: records, tcp: system.listeners, configs: configs)
        )
        withLock { endpoints = found }
        return found
    }

    public func urlCheckBoard() -> URLCheckBoard {
        URLCheckBoard.load(from: paths.urlChecks)
    }

    public func saveURLCheckBoard(_ board: URLCheckBoard) {
        board.save(to: paths.urlChecks)
    }

    public func lastURLCheck() -> URLCheckReport? {
        URLCheckReport.load(from: paths.urlCheckLast)
    }

    /// Fresh listeners only. Does not write clients.json, change the system proxy, or touch automatic scores.
    public func urlCheckLines() -> [URLCheckLine] {
        let found = rediscover()
        let system = native.readSystem()
        return withLock {
            clients.filter(\.enabled).map { spec in
                let discovered = found.first { $0.clientID == spec.id }?.mixedPort ?? 0
                let port = discovered > 0 ? discovered : spec.proxyPort
                let listening = port > 0 && system.listener(port: port) != nil
                return URLCheckLine(id: spec.id, label: spec.label, port: port, kind: spec.proxyProtocol, listening: listening)
            }
        }
    }

    public func runURLCheck(lineIDs: [String], board: URLCheckBoard, fetch: URLFetching, cancel: URLCheckCancel = URLCheckCancel()) -> URLCheckReport {
        let wanted = Set(lineIDs)
        let lines = urlCheckLines().filter { wanted.contains($0.id) && board.lineOn[$0.id] != false }
        let report = URLCheckRunner.run(lines: lines, items: URLCheckCatalog.selectedItems(board), fetch: fetch, cancel: cancel)
        report.save(to: paths.urlCheckLast)
        return report
    }

    private func classified(records: [ProcessRecord], tcp: [PortListener], configs: [String: String]) -> [Int: PortRole] {
        guard let portClassifier else { return [:] }
        let ports = MihomoFamily.portsToClassify(records: records, tcp: tcp, configs: configs)
        if ports.isEmpty { return [:] }
        return portClassifier.classify(ports: ports)
    }

    private func clashPicture(for rows: [ClientSpec], system: SystemView, endpoints: [MihomoEndpoint]) -> ClashPicture? {
        guard rows.contains(where: { $0.id == "clash" && $0.enabled }) else { return nil }
        if let endpoint = endpoints.first(where: { $0.clientID == "clash" }) {
            let picture = controllerPicture(endpoint)
            if let picture { withLock { lastClashPictureValue = picture } }
            return picture
        }
        guard let clash = rows.first(where: { $0.id == "clash" }), let port = clash.apiPort else { return nil }
        let picture: ClashPicture?
        if system.listener(port: port) == nil {
            picture = system.listener(port: clash.proxyPort) != nil ? .unavailable : nil
        } else {
            picture = clashPictures?.picture(port: port, secret: clashAPISecret(system: system))
        }
        if let picture {
            withLock { lastClashPictureValue = picture }
        }
        return picture
    }

    private func clashAPISecret(system: SystemView) -> String? {
        let file = (try? String(contentsOf: paths.root.appendingPathComponent("clash.secret"), encoding: .utf8))
        var configText: String?
        for path in MihomoLaunch.configFiles(commandLines: system.commandLines, home: NSHomeDirectory()) {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                configText = text
                break
            }
        }
        return ClashAPISecret.resolve(
            environment: env["HUANXIAN_CLASH_API_SECRET"],
            keychain: secrets.load(account: ClashAPISecret.keychainAccount),
            file: file,
            configText: configText
        )
    }

    private func autoHoldingOp() -> [AppEvent] {
        if withLock({ manualPending > 0 }) { return [] }
        let first = withLock { decisionUnlocked() }
        let decision: PolicyDecision
        if case .needProbes = first {
            if withLock({ manualPending > 0 }) { return [] }
            speedtestHoldingOp()
            if withLock({ manualPending > 0 }) { return [] }
            decision = withLock { decisionUnlocked() }
        } else {
            decision = first
        }
        guard case let .switchTo(client, reason) = decision else { return [] }
        if withLock({ manualPending > 0 }) { return [] }
        let attempt = performHoldingOp(client: client, source: .auto, reason: reason)
        guard attempt.ok else { return [] }
        return [AppEvent(title: "换线", body: "已自动切换到\(label(client))", key: "switched")]
    }

    private func speedtestHoldingOp() {
        let timeout = withLock { config.probeTimeoutSeconds }
        let lines = withLock { selectableUnlocked() }
        let bag = ProbeBag()
        let group = DispatchGroup()
        for line in lines {
            group.enter()
            probeQueue.async {
                var sample = self.prober.measure(client: line.id, port: line.proxyPort, proxyProtocol: line.proxyProtocol, timeout: timeout)
                sample.at = self.clock()
                bag.add(sample)
                group.leave()
            }
        }
        group.wait()
        let samples = bag.items
        withLock {
            for sample in samples {
                probes[sample.client] = sample
                probeLog.append(sample)
            }
            if probeLog.count > JSONLFile.maxCount {
                probeLog = Array(probeLog.suffix(JSONLFile.maxCount))
            }
            JSONLFile.save(probeLog, to: paths.probes)
        }
        measureDownloads(lines)
    }

    /// Manual 测速 only. The 20 second tick does not download.
    private func measureDownloads(_ lines: [ClientSpec]) {
        guard let download else { return }
        var measured: [String: Double] = [:]
        for line in lines {
            let discovered = withLock { endpoints.first { $0.clientID == line.id }?.mixedPort ?? 0 }
            let port = discovered > 0 ? discovered : line.proxyPort
            guard port > 0 else { continue }
            let sample = download.measure(client: line.id, host: DownloadRate.proxyHost, port: port, proxyProtocol: line.proxyProtocol)
            if let rate = sample.bytesPerSecond {
                measured[line.id] = rate
            }
        }
        withLock {
            for (id, rate) in measured {
                downloadSpeeds[id] = rate
            }
            if let data = try? JSONCoders.encoder().encode(downloadSpeeds) {
                FileStore.write(data, to: paths.speeds, mode: 0o600)
            }
        }
    }

    public func history(filter: HistoryFilter = .all, clientID: String? = nil) -> [HistoryEvent] {
        withLock {
            let labels = Dictionary(uniqueKeysWithValues: clients.map { ($0.id, $0.label) })
            let scores = scoreHistory.values.flatMap { $0 }
            let merged = HistoryTimeline.merge(
                switches: switchLog,
                detects: detectLog,
                scores: scores,
                notes: historyNotes,
                labels: labels
            )
            return HistoryTimeline.filter(merged, kind: filter, clientID: clientID)
        }
    }

    public func historySummary(filter: HistoryFilter = .all, clientID: String? = nil) -> String {
        HistoryTimeline.summary(history(filter: filter, clientID: clientID))
    }

    private func pausedFlagsUnlocked() -> [String: Bool] {
        pauses.mapValues(\.paused)
    }

    private func recordPauseChangesUnlocked(before: [String: Bool]) {
        let now = clock()
        var changed = false
        for client in clients {
            let was = before[client.id] ?? false
            let paused = pauses[client.id]?.paused ?? false
            guard was != paused else { continue }
            changed = true
            historyNotes.append(HistoryNote(
                at: now,
                clientID: client.id,
                title: paused ? "\(client.label) 已暂停" : "\(client.label) 已恢复",
                detail: paused ? (pauses[client.id]?.banner ?? "连续失败") : "暂停已取消"
            ))
        }
        guard changed else { return }
        if historyNotes.count > 500 {
            historyNotes = Array(historyNotes.suffix(500))
        }
        JSONLFile.save(historyNotes, to: paths.history)
    }

    private func performHoldingOp(client: String, source: SwitchOrigin, reason: String?, listenerPort: Int? = nil) -> SwitchAttempt {
        let prepared = withLock { () -> (SwitchAttempt?, ClientSpec?, String) in
            let active = currentSummaryUnlocked().id
            let spec = clients.first { $0.id == client }
            let fresh = freshProbeUnlocked(client)
            if let rejection = ExternalGuard.rejection(
                source: source,
                client: client,
                active: active,
                cooldownRemaining: source.respectsGuards ? cooldownRemainingUnlocked() : 0,
                freshProbe: fresh,
                known: spec != nil,
                enabled: spec?.enabled ?? false
            ), !(listenerPort != nil && rejection.error == "already_active") {
                let shouldLog = source != .auto && (rejection.error == "cooldown" || rejection.error == "target_down")
                let entry: SwitchLogEntry?
                if shouldLog {
                    entry = appendLogUnlocked(
                        source: source,
                        from: active,
                        to: client,
                        reason: rejection.message,
                        ok: false,
                        exitCode: -1,
                        output: ""
                    )
                } else {
                    entry = nil
                }
                return (SwitchAttempt(
                    ok: false,
                    error: rejection.error,
                    message: rejection.message,
                    retryAfterSeconds: rejection.retryAfter,
                    log: entry,
                    status: snapshotUnlocked()
                ), nil, active)
            }
            return (nil, spec, active)
        }
        if let attempt = prepared.0 { return attempt }
        guard let spec = prepared.1 else {
            return withLock {
                SwitchAttempt(ok: false, error: "unknown_client", message: "未知线路", retryAfterSeconds: nil, log: nil, status: snapshotUnlocked())
            }
        }
        if source == .auto, withLock({ pauses[client]?.paused == true }) {
            return withLock {
                SwitchAttempt(ok: false, error: "paused", message: pauses[client]?.banner ?? "已暂停", retryAfterSeconds: nil, log: nil, status: snapshotUnlocked())
            }
        }
        if source != .auto && source != .detect {
            withLock { pauses[client] = LinePause() }
        }
        var why = reason ?? defaultReason(source)
        var fromID = prepared.2
        let timeout = withLock { config.scriptTimeoutSeconds }
        withLock { busy = true }
        let switched: CtlResult
        if spec.mode.usesScript {
            guard let args = AdapterPlan.arguments(for: .activate, client: spec) else {
                return withLock {
                    busy = false
                    return SwitchAttempt(ok: false, error: "unknown_client", message: "未知线路", retryAfterSeconds: nil, log: nil, status: snapshotUnlocked())
                }
            }
            switched = scripts.run(scriptPath: spec.scriptPath, args: args, timeout: timeout)
        } else {
            let found = freshEndpoint(spec)
            let endpoint = found.endpoint
            var port = found.port
            if let listenerPort {
                let pid = endpoint?.pid ?? 0
                func owned(_ view: SystemView, pid: Int) -> [Int] {
                    view.listeners.filter { pid == 0 || $0.pid == pid }.map(\.port)
                }
                if owned(native.readSystem(), pid: pid).contains(listenerPort) {
                    port = listenerPort
                } else if let mixed = endpoint?.mixedPort, mixed > 0 {
                    port = mixed
                    why = "节点端口 \(listenerPort) 已变，改用 \(mixed)"
                }
            }
            let listening = port > 0 && native.readSystem().listener(port: port) != nil
            if !listening {
                switched = CtlResult(code: 1, stdout: "", stderr: missingPortMessage(spec: spec, endpoint: endpoint, port: port) + "\n")
            } else {
                let preview = prober.measure(client: spec.id, port: port, proxyProtocol: spec.proxyProtocol, timeout: withLock { config.probeTimeoutSeconds })
                if !preview.reachable {
                    switched = CtlResult(code: 1, stdout: "", stderr: "目标 127.0.0.1:\(port) 探测不通。系统代理未改，隧道未关。\n")
                } else {
                    let before = native.readSystem()
                    let currentID = proxyClientID(system: before)
                    if !currentID.isEmpty { fromID = currentID }
                    let closed = closeCurrentTunnel(clientID: currentID, targetID: spec.id)
                    if let error = closed.error {
                        switched = CtlResult(code: 1, stdout: "", stderr: error + "\n")
                        why = error
                    } else {
                        var touched = false
                        let apply = { () -> CtlResult in
                            touched = true
                            return self.native.setProxy(port: port, kind: spec.proxyProtocol)
                        }
                        let managed = manageAroundProxy(spec: spec, port: port, apply: apply)
                        let verdict = SwitchCheck.judge(
                            port: port,
                            kind: spec.proxyProtocol,
                            code: managed.0.code,
                            stderr: managed.0.stderr,
                            system: native.readSystem(),
                            exclusiveNote: managed.1
                        )
                        switch verdict {
                        case .success, .partial:
                            let again = prober.measure(client: spec.id, port: port, proxyProtocol: spec.proxyProtocol, timeout: withLock { config.probeTimeoutSeconds })
                            if !again.reachable {
                                let restored = rollbackTunnel(closed.action, original: before, proxyClient: currentID, touchedProxy: touched)
                                switched = CtlResult(code: 1, stdout: "", stderr: "切换后经 127.0.0.1:\(port) 的探测不通。已尝试恢复原来的隧道和代理。\(restored)\n")
                                why = "切换后探测不通，已尝试恢复原来的隧道和代理。"
                            } else if case .partial(let note) = verdict {
                                switched = CtlResult(code: 2, stdout: managed.0.stdout, stderr: note + "\n")
                                why = "部分完成：系统代理已指向 \(label(spec.id)) 127.0.0.1:\(port)，但\(note)"
                            } else {
                                switched = managed.0
                                why += "。发现端口 \(port)"
                                if closed.action != .none { why += "。已先关掉当前隧道" }
                            }
                        case .failed(let detail):
                            let restored = rollbackTunnel(closed.action, original: before, proxyClient: currentID, touchedProxy: touched)
                            switched = CtlResult(code: managed.0.code == 0 ? 1 : managed.0.code, stdout: "", stderr: detail + " 已尝试恢复原来的隧道和代理。\(restored)\n")
                            why = detail + " 已尝试恢复原来的隧道和代理。"
                        }
                    }
                }
            }
        }
        let output = DetectMerge.combined(switched)
        if switched.code == 0 {
            _ = detectAllHoldingOp()
            if withLock({ config.autoTunEnabled }) {
                _ = applyAutoTun()
            }
        }
        return withLock {
            busy = false
            let from = fromID
            if switched.code != 0 {
                var existing = observations[client] ?? LineObservation(
                    id: client,
                    running: nil,
                    isCurrent: false,
                    healthy: nil,
                    proxy: "",
                    ok: false,
                    exitCode: switched.code,
                    output: output,
                    error: nil
                )
                existing.ok = false
                existing.exitCode = switched.code
                existing.output = output
                existing.error = activationError(switched, output: output)
                observations[client] = existing
            }
            lastSwitchAt = clock()
            if source == .auto {
                autoSwitchTimes.append(clock())
            } else if source != .detect {
                manualHoldUntil = clock().addingTimeInterval(HealthConfig.standard.manualHold)
            }
            if source != .auto, source != .detect, snooze.active, client != "shadowrocket" {
                snooze.switchedAway = true
                saveSnoozeUnlocked()
            }
            let entry = appendLogUnlocked(
                source: source,
                from: from,
                to: client,
                reason: why,
                ok: switched.code == 0,
                exitCode: Int(switched.code),
                output: output
            )
            let named = label(client)
            let message: String
            if switched.code == 0 {
                message = "已切换到\(named)。\(why)"
                lastOutput = output
            } else if switched.code == 2 {
                message = why
                lastOutput = message
            } else {
                let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
                message = detail.isEmpty
                    ? "切换到\(named)失败（退出码 \(switched.code)）。脚本没有输出。"
                    : "切换到\(named)失败（退出码 \(switched.code)）。\n\(detail)"
                lastOutput = message
            }
            let failure = switched.code == 0 ? nil : (switched.code == 2 ? "partial" : "script_failed")
            return SwitchAttempt(
                ok: switched.code == 0,
                error: failure,
                message: message,
                retryAfterSeconds: nil,
                log: entry,
                status: snapshotUnlocked()
            )
        }
    }

    private func defaultReason(_ source: SwitchOrigin) -> String {
        switch source {
        case .menu: return "从菜单切换"
        case .window: return "从主窗口切换"
        case .hotkey: return "全局快捷键切换"
        case .cli: return "外部命令行请求切换"
        case .api: return "外部接口请求切换"
        case .auto: return "自动换线"
        case .detect: return "检测"
        }
    }

    private func activationError(_ result: CtlResult, output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.code == 124 { return text.isEmpty ? "脚本超时" : text }
        if result.code == 125 { return text.isEmpty ? "脚本不可执行" : text }
        if result.code == 127 { return text.isEmpty ? "脚本不存在" : text }
        if text.isEmpty { return "激活失败（退出码 \(result.code)）" }
        return text
    }

    private func collectAnomalies() -> [AppEvent] {
        let report = ruleReport()
        return withLock {
            let now = clock()
            var events: [AppEvent] = []
            var changed = false
            for anomaly in report.anomalies where anomaly.kind != "disconnect" {
                if let last = notified[anomaly.id], now.timeIntervalSince(last) < 3600 { continue }
                notified[anomaly.id] = now
                changed = true
                events.append(AppEvent(title: "换线", body: anomaly.message, key: "anomaly-\(anomaly.id)"))
            }
            if changed { saveStateUnlocked() }
            return events
        }
    }

    private func applyObservations(_ found: [LineObservation]) -> [AppEvent] {
        for observation in found {
            let previous = observations[observation.id]
            if !observation.ok && (previous?.error != observation.error || previous?.ok != false) {
                _ = appendLogUnlocked(
                    source: .detect,
                    from: currentSummaryUnlocked().id,
                    to: observation.id,
                    reason: observation.error ?? "检测失败",
                    ok: false,
                    exitCode: Int(observation.exitCode),
                    output: observation.output
                )
            }
            observations[observation.id] = observation
            reviveIfLiveUnlocked(observation, previous: previous)
            if sites == nil {
                let before = pausedFlagsUnlocked()
                let hard = Self.hardFailure(observation)
                pauses[observation.id] = PausePolicy.record(
                    failed: hard,
                    reason: observation.error ?? "检测失败",
                    state: pauses[observation.id] ?? LinePause(),
                    now: clock()
                )
                recordPauseChangesUnlocked(before: before)
            }
        }
        let summary = currentSummaryUnlocked()
        let healthy = summary.healthy
        if healthy {
            consecutiveDown = 0
        } else {
            consecutiveDown += 1
        }
        if !summary.detail.isEmpty { lastOutput = summary.detail }
        saveStateUnlocked()
        let record = DetectRecord(at: clock(), active: summary.id, healthy: healthy)
        detectLog.append(record)
        if detectLog.count > JSONLFile.maxCount {
            detectLog = Array(detectLog.suffix(JSONLFile.maxCount))
        }
        JSONLFile.save(detectLog, to: paths.detects)
        var events: [AppEvent] = []
        if let wasHealthy, wasHealthy, !healthy {
            let name = summary.label
            let body = config.autoSwitchEnabled
                ? "当前线路已断开（\(name)）。确认后会按规则自动换线。"
                : "当前线路已断开（\(name)）。自动换线没有打开。"
            events.append(AppEvent(title: "换线", body: body, key: "disconnect"))
        }
        wasHealthy = healthy
        return events
    }

    private func decisionUnlocked() -> PolicyDecision {
        let selectable = selectableUnlocked()
        let fresh = selectable.allSatisfy { freshProbeUnlocked($0.id) != nil }
        let samples = selectable.compactMap { freshProbeUnlocked($0.id) }
        let summary = currentSummaryUnlocked()
        var recommended = recommendationUnlocked()
        if let value = recommended, !selectable.contains(where: { $0.id == value }) {
            recommended = nil
        }
        let input = PolicyInput(
            autoEnabled: config.autoSwitchEnabled,
            active: summary.id,
            healthy: summary.healthy,
            consecutiveDown: consecutiveDown,
            debounceFailures: config.debounceFailures,
            cooldownRemaining: cooldownRemainingUnlocked(),
            probes: samples,
            probesAreFresh: fresh,
            recommended: recommended,
            preferSlackMs: config.preferSlackMs,
            manualPending: manualPending > 0,
            clientOrder: selectable.map(\.id)
        )
        return AutoPolicy.decide(input)
    }

    private func selectableUnlocked() -> [ClientSpec] {
        ClientCatalog.enabled(in: clients).filter { observations[$0.id]?.ok != false }
    }

    private func freshProbeUnlocked(_ client: String) -> ProbeSample? {
        guard let sample = probes[client] else { return nil }
        if clock().timeIntervalSince(sample.at) > config.probeStaleSeconds { return nil }
        return sample
    }

    private func recommendationUnlocked() -> String? {
        if config.externalAIEnabled, let cachedExternal, clock().timeIntervalSince(cachedExternal.at) < 600 {
            return cachedExternal.report.recommended
        }
        return Analyzer.report(probes: probeLog, detects: detectLog, switches: switchLog, now: clock(), clients: clients).recommended
    }

    private func cooldownRemainingUnlocked() -> Int {
        guard let lastSwitchAt else { return 0 }
        let left = config.cooldownSeconds - clock().timeIntervalSince(lastSwitchAt)
        if left <= 0 { return 0 }
        return Int(ceil(left))
    }

    private func appendLogUnlocked(
        source: SwitchOrigin,
        from: String,
        to: String,
        reason: String,
        ok: Bool,
        exitCode: Int,
        output: String
    ) -> SwitchLogEntry {
        let entry = SwitchLogEntry(
            id: UUID().uuidString,
            at: clock(),
            source: source.rawValue,
            sourceLabel: source.label,
            fromClient: from,
            toClient: to,
            reason: reason,
            ok: ok,
            exitCode: exitCode,
            output: output
        )
        switchLog.append(entry)
        if switchLog.count > JSONLFile.maxCount {
            switchLog = Array(switchLog.suffix(JSONLFile.maxCount))
        }
        JSONLFile.save(switchLog, to: paths.logs)
        saveStateUnlocked()
        return entry
    }

    private func saveStateUnlocked() {
        RuntimeState(lastSwitchAt: lastSwitchAt, notified: notified, pauses: pauses).save(to: paths.state)
    }

    private func saveConfigUnlocked() {
        config.save(to: paths.config)
    }

    private func currentSummaryUnlocked() -> CurrentSummary {
        CurrentLine.resolve(observations: observations, clients: clients)
    }

    private func label(_ id: String) -> String {
        ClientCatalog.label(for: id, in: clients)
    }

    /// One system read at a time. A hung `lsof` or `sysctl` must not pile up timer threads or block status.
    private func readSystemLimited() -> SystemView {
        systemReadLock.lock()
        if systemReadBusy {
            systemReadLock.unlock()
            return withLock { lastSystem }
        }
        systemReadBusy = true
        systemReadLock.unlock()
        let box = SystemReadBox()
        DispatchQueue.global(qos: .utility).async {
            box.finish(self.native.readSystem())
        }
        if box.wait(seconds: 8), let view = box.view {
            systemReadLock.lock()
            systemReadBusy = false
            systemReadLock.unlock()
            return view
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let finished = box.wait(seconds: 120)
            if finished, let view = box.view {
                self?.withLock { self?.lastSystem = view }
            }
            self?.systemReadLock.lock()
            self?.systemReadBusy = false
            self?.systemReadLock.unlock()
        }
        return withLock { lastSystem }
    }

    private func liveProtocol(_ spec: ClientSpec, port: Int, system: SystemView) -> ProxyProtocol {
        if system.socksEnabled && system.socksPort == port { return .socks }
        if (system.httpEnabled && system.httpPort == port) || (system.httpsEnabled && system.httpsPort == port) {
            return .http
        }
        return spec.proxyProtocol
    }

    private func siteBrief(_ card: Scorecard?) -> String {
        guard let card else { return "" }
        return card.sites.map { site in
            let mark = site.up ? "通" : "不通"
            let code = site.status.map { "HTTP \($0)" } ?? "无响应"
            let delay = site.latencyMs.map { " \($0) ms" } ?? ""
            return "\(site.id) \(mark) \(code)\(delay)"
        }.joined(separator: "；")
    }

    private func saveScoresUnlocked() {
        let cards = latestCardsUnlocked()
        guard let data = try? JSONCoders.encoder().encode(cards) else { return }
        FileStore.write(data, to: paths.scores, mode: 0o600)
    }

    private func discoveredRunState(_ line: ClientSpec) -> String {
        var text = ClientManage.presence(clientID: line.id, system: lastSystem).text
        if line.proxyPort == 0, let mixed = endpoints.first(where: { $0.clientID == line.id })?.mixedPort, mixed > 0 {
            text += " · 发现端口 \(mixed)"
        }
        return text
    }

    private func snapshotUnlocked() -> AppSnapshot {
        let summary = currentSummaryUnlocked()
        let live = proxyStatusUnlocked(summary: summary)
        let liveID = clients.first { $0.enabled && $0.label == live.label }?.id ?? ""
        let lines = ClientCatalog.normalize(clients).map { line -> LineStatus in
            let sample = probes[line.id]
            let observation = observations[line.id]
            let card = scoreHistory[line.id]?.last
            let scriptError: String
            if !line.enabled {
                scriptError = ""
            } else {
                scriptError = observation?.error ?? ""
            }
            let discovered = endpoints.first { $0.clientID == line.id }?.mixedPort ?? 0
            let shownPort = discovered > 0 ? discovered : line.proxyPort
            var running = observation?.running
            if discovered > 0 { running = true }
            let picture = controllerPictures[line.id]
            let nodes = (picture?.listedNodes ?? []).filter(\.selectable).prefix(12).map {
                LineNodeChoice(group: $0.group, name: $0.name)
            }
            return LineStatus(
                id: line.id,
                label: line.label,
                port: shownPort,
                apiPort: line.apiPort,
                active: line.id == liveID && !liveID.isEmpty,
                latencyMs: sample?.latencyMs,
                reachable: sample?.reachable,
                probedAt: sample?.at,
                enabled: line.enabled,
                proxyProtocol: line.proxyProtocol.rawValue,
                order: line.order,
                mode: line.mode.rawValue,
                scriptPath: line.scriptPath,
                running: running,
                scriptOK: observation?.ok ?? true,
                scriptError: scriptError,
                score: card?.score,
                band: card?.band ?? "",
                averageLatencyMs: card?.averageLatencyMs,
                paused: pauses[line.id]?.paused ?? false,
                pauseReason: pauses[line.id]?.banner ?? "",
                tunOn: lastTunOwner?.clientID == line.id,
                tunDetail: tunNotes[line.id] ?? (lastTunOwner?.clientID == line.id ? (lastTunOwner?.detail ?? "") : ""),
                runState: discoveredRunState(line),
                siteBrief: siteBrief(card),
                nodes: nodes,
                nodeName: picture?.currentNode ?? "",
                downloadBytesPerSecond: downloadSpeeds[line.id]
            )
        }
        let synthetic = ["HEALTHY": summary.healthy ? "1" : "0"]
        return AppSnapshot(
            ok: true,
            title: busy ? "换线·切" : DetectText.title(for: synthetic),
            active: live.usedSystem ? liveID : summary.id,
            activeLabel: live.label,
            healthy: summary.healthy,
            proxy: live.proxy,
            busy: busy,
            autoSwitch: config.autoSwitchEnabled,
            autoTun: config.autoTunEnabled,
            autoManage: config.autoManageClients,
            apiEnabled: config.apiEnabled,
            apiPort: config.apiPort,
            apiMessage: apiMessage,
            hotkeyEnabled: config.hotkeyEnabled,
            launchAtLogin: config.launchAtLogin,
            externalAIEnabled: config.externalAIEnabled,
            externalAIEndpoint: config.externalAIEndpoint,
            cooldownRemainingSeconds: cooldownRemainingUnlocked(),
            consecutiveDown: consecutiveDown,
            detectIntervalSeconds: config.detectIntervalSeconds,
            lines: lines,
            lastOutput: lastOutput,
            autoExplanation: explainUnlocked(),
            detail: live.note.isEmpty ? (summary.conflict ? summary.detail : "") : live.note,
            version: AppVersion.short,
            build: AppVersion.build
        )
    }

    private func proxyStatusUnlocked(summary: CurrentSummary) -> (label: String, proxy: String, note: String, usedSystem: Bool) {
        let sawSystem = lastSystem.listeners.count + lastSystem.records.count + lastSystem.processes.count > 0
            || lastSystem.httpEnabled || lastSystem.socksEnabled || lastSystem.httpsEnabled
            || !lastSystem.defaultInterface.isEmpty
        if !sawSystem {
            return ("未知", "", "未知", false)
        }
        var ports: [String: Int] = [:]
        var labels: [String: String] = [:]
        var protocols: [String: String] = [:]
        for client in clients where client.enabled {
            let discovered = endpoints.first { $0.clientID == client.id }?.mixedPort ?? 0
            ports[client.id] = discovered > 0 ? discovered : client.proxyPort
            labels[client.id] = client.label
            protocols[client.id] = client.proxyProtocol.rawValue
        }
        let shown = ProxyDisplay.status(
            system: lastSystem,
            ports: ports,
            labels: labels,
            protocols: protocols,
            rememberedID: summary.id,
            rememberedProxy: summary.proxy
        )
        let proxy = shown.consistent ? shown.proxy : shown.note
        return (shown.label, proxy, shown.consistent ? "" : shown.note, true)
    }

    private func freshEndpoint(_ spec: ClientSpec) -> (endpoint: MihomoEndpoint?, port: Int) {
        func pick(_ list: [MihomoEndpoint]) -> (MihomoEndpoint?, Int) {
            let endpoint = list.first { $0.clientID == spec.id }
            let discovered = endpoint?.mixedPort ?? 0
            let port = discovered > 0 ? discovered : spec.proxyPort
            return (endpoint, port)
        }
        var found = pick(rediscover())
        let ready = { found.1 > 0 && self.native.readSystem().listener(port: found.1) != nil }
        if found.0?.running == true && !ready() {
            for _ in 0..<2 {
                linger(0.3)
                found = pick(rediscover())
                if ready() { break }
            }
        }
        return found
    }

    private func missingPortMessage(spec: ClientSpec, endpoint: MihomoEndpoint?, port: Int) -> String {
        let name = spec.label
        if endpoint == nil || endpoint?.running != true {
            return "\(name) 没有发现对应进程。系统代理未改。"
        }
        if port <= 0 {
            return "\(name) 的进程在（pid \(endpoint?.pid ?? 0)），但没有发现正在监听的代理端口。配置端口是 \(spec.proxyPort)。系统代理未改。"
        }
        return "\(name) 的端口 \(port) 没有在监听。系统代理未改。"
    }

    private func explainUnlocked() -> String {
        if !config.autoSwitchEnabled { return "自动换线已关闭" }
        guard sites != nil else { return explain(decisionUnlocked()) }
        let id = currentSummaryUnlocked().id
        if let card = scoreHistory[id]?.last {
            if card.score >= 60 {
                return "当前线路评分 \(card.score)，没有连续 3 次低于 60，不会自动换。"
            }
            let count = pauses[id]?.failures ?? 0
            return "当前线路评分 \(card.score)，连续低于 60 分 \(count) 次。满 3 次会暂停。"
        }
        return "还没有站点评分。自动换线看的是连续 3 次低于 60，不是旧的 2 次检测。"
    }

    private func explain(_ decision: PolicyDecision) -> String {
        switch decision {
        case .hold(let text): return text
        case .waitDebounce(let have, let need): return "已连续 \(have) 次为断，还要到 \(need) 次才考虑切换"
        case .cooldown(let remaining): return "冷却中，还要 \(remaining) 秒"
        case .noCandidate(let text): return text
        case .needProbes: return "当前线路已确认断开，下次会先测速再决定"
        case .switchTo(let client, _): return "条件已满足，将切到\(label(client))"
        }
    }

    public func checkNow() -> AppSnapshot {
        op.lock()
        defer { op.unlock() }
        withLock { forceSiteCheck = true }
        _ = runHealthHoldingOp()
        return withLock { snapshotUnlocked() }
    }

    public func noteWake() {
        withLock { forceSiteCheck = true }
    }

    public func noteNetworkChange() {
        withLock { forceSiteCheck = true }
    }

    /// A disconnect pause is stale once the snapshot shows the line running or current.
    /// Restart has no previous observation, so a rising edge alone misses that case.
    /// A site-failure pause on a line that stayed up keeps its 30 minute budget.
    /// Manual pause stays. An active Shadowrocket snooze is not treated as a recovery.
    private func reviveIfLiveUnlocked(_ observation: LineObservation, previous: LineObservation?) {
        guard let pause = pauses[observation.id], pause.paused, !pause.manual else { return }
        if observation.id == "shadowrocket", snooze.active { return }
        let live = observation.running == true || observation.isCurrent
        guard live else { return }
        let disconnectedPause = pause.reason.contains("未连接") || pause.reason.contains("没有可探测的端口")
        if let previous {
            let wasLive = previous.running == true || previous.isCurrent
            guard disconnectedPause || !wasLive else { return }
        } else {
            guard disconnectedPause else { return }
        }
        let before = pausedFlagsUnlocked()
        pauses[observation.id] = LinePause()
        forceSiteCheck = true
        recordPauseChangesUnlocked(before: before)
        saveStateUnlocked()
    }

    public func setSwitchMode(_ mode: SwitchMode) -> AppSnapshot {
        withLock {
            config.switchMode = mode.rawValue
            saveConfigUnlocked()
            return snapshotUnlocked()
        }
    }

    public func switchMode() -> SwitchMode {
        withLock { SwitchMode.parse(config.switchMode) }
    }

    public func snoozeStatus() -> ShadowrocketSnooze {
        withLock { snooze }
    }

    public func startSnooze(minutes: Int) -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        guard let minutes = SnoozePlan.minutes(minutes) else { return "暂休分钟数需要在 1 到 1440 之间" }
        let service = native.vpnServices().first { $0.shadowrocket }?.id ?? "Shadowrocket"
        let stopped = native.stopVPN(service)
        if stopped.code == 126 { return "禁止切换" }
        if stopped.code != 0 {
            let detail = stopped.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "没能断开小火箭" : detail
        }
        withLock {
            snooze = ShadowrocketSnooze(active: true, resumeAt: clock().addingTimeInterval(TimeInterval(minutes * 60)), minutes: minutes, switchedAway: false)
            saveSnoozeUnlocked()
            historyNotes.append(HistoryNote(at: clock(), clientID: "shadowrocket", title: "小火箭 暂休", detail: "\(minutes) 分钟后自动拉起"))
            JSONLFile.save(historyNotes, to: paths.history)
        }
        return "小火箭已暂休 \(minutes) 分钟"
    }

    public func cancelSnooze() -> String {
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return "禁止切换" }
        let current = withLock { currentSummaryUnlocked().id }
        let state = withLock { snooze }
        guard state.active else { return "小火箭没有在暂休" }
        withLock {
            snooze = .idle
            saveSnoozeUnlocked()
        }
        if SnoozePlan.shouldStart(snooze: state, currentClient: current) {
            return startShadowrocketVPN()
        }
        withLock {
            historyNotes.append(HistoryNote(at: clock(), clientID: "shadowrocket", title: "小火箭 暂休已取消", detail: "已经切到别的线路，没有抢回"))
            JSONLFile.save(historyNotes, to: paths.history)
        }
        return "已取消暂休，没有抢回小火箭"
    }

    private func saveSnoozeUnlocked() {
        guard let data = try? JSONCoders.encoder().encode(snooze) else { return }
        FileStore.write(data, to: paths.snooze, mode: 0o600)
    }

    private func startShadowrocketVPN() -> String {
        let service = native.vpnServices().first { $0.shadowrocket }?.id ?? "Shadowrocket"
        let started = native.startVPN(service)
        if started.code == 126 { return "禁止切换" }
        if started.code != 0 {
            let detail = started.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "没能拉起小火箭" : detail
        }
        return "已拉起小火箭"
    }

    private func advanceSnoozeHoldingOp() -> [AppEvent] {
        let state = withLock { snooze }
        guard state.active, let resumeAt = state.resumeAt, clock() >= resumeAt else { return [] }
        let current = proxyClientID(system: withLock { lastSystem })
        withLock {
            snooze = .idle
            saveSnoozeUnlocked()
        }
        if !SnoozePlan.shouldStart(snooze: state, currentClient: current) {
            withLock {
                historyNotes.append(HistoryNote(at: clock(), clientID: "shadowrocket", title: "小火箭 暂休结束", detail: "已经切到别的线路，没有抢回"))
                JSONLFile.save(historyNotes, to: paths.history)
            }
            return [AppEvent(title: "换线", body: "小火箭暂休结束，已经切到别的线路，没有抢回。", key: "snooze")]
        }
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return [] }
        let text = startShadowrocketVPN()
        withLock { forceSiteCheck = true }
        return [AppEvent(title: "换线", body: text, key: "snooze")]
    }

    private func smartRecoverHoldingOp(rescue: Bool) -> [AppEvent] {
        guard withLock({ SwitchMode.parse(config.switchMode) == .smart }) else { return [] }
        if env["HUANXIAN_FORBID_SWITCH"] == "1" { return [] }
        let now = clock()
        let retry = withLock { TimeInterval(config.shadowrocketRetryMinutes * 60) }
        if rescue {
            let cards = withLock { latestCardsUnlocked() }
            let allDead = !cards.isEmpty && cards.allSatisfy { TargetBoard.failed($0) }
            let cooling = withLock { lastRescueAt.map { now.timeIntervalSince($0) < retry } ?? false }
            guard allDead, withLock({ localNetworkUp }), !cooling else { return [] }
            withLock { lastRescueAt = now }
            let text = startShadowrocketVPN()
            withLock { forceSiteCheck = true }
            return [AppEvent(title: "换线", body: "线路都不通，已尝试拉起小火箭。\(text)", key: "rescue")]
        }
        let left = withLock { shadowrocketLeftAt }
        guard let left, now.timeIntervalSince(left) >= retry else { return [] }
        withLock { shadowrocketLeftAt = nil }
        let text = startShadowrocketVPN()
        withLock {
            if pauses["shadowrocket"]?.manual != true {
                pauses["shadowrocket"] = LinePause()
            }
            forceSiteCheck = true
        }
        return [AppEvent(title: "换线", body: "已重新拉起小火箭并复测，没有抢回当前线路。\(text)", key: "rocket-retry")]
    }

    private func currentWouldFail(grouped: [String: (ClientSpec, [SiteOutcome])], currentID: String, now: Date) -> Bool {
        guard let entry = grouped[currentID] else { return false }
        let card = ScoreRules.card(key: LineKey(clientID: currentID), label: entry.0.label, clientLabel: entry.0.label, sites: entry.1, at: now)
        return TargetBoard.failed(card)
    }

    private func localStillUp(_ sites: SiteChecking) -> Bool {
        for index in 0..<2 {
            if index > 0 { linger(3) }
            let sample = sites.check(target: CheckCatalog.localNetwork, proxyPort: nil, proxyProtocol: nil, timeout: CheckCatalog.requestTimeout)
            if !sample.outcome.up { return false }
        }
        return true
    }

    public func unpause(clientID: String) {
        withLock {
            let before = pausedFlagsUnlocked()
            pauses[clientID] = LinePause()
            recordPauseChangesUnlocked(before: before)
            saveStateUnlocked()
        }
    }

    /// Explicit user pause. The 30 minute recovery probe will not clear this.
    public func pauseManually(clientID: String) {
        withLock {
            let before = pausedFlagsUnlocked()
            pauses[clientID] = PausePolicy.manual("用户暂停")
            recordPauseChangesUnlocked(before: before)
            saveStateUnlocked()
        }
    }

    public func pauseState(clientID: String) -> LinePause {
        withLock { pauses[clientID] ?? LinePause() }
    }

    private static func hardFailure(_ observation: LineObservation) -> Bool {
        guard observation.ok else { return true }
        let text = observation.error ?? ""
        return text.contains("未连接") || text.contains("没有可用节点") || text.contains("占用")
    }

    public func pin(clientID: String?) {
        withLock { pinnedKey = clientID.map { LineKey(clientID: $0) } }
    }

    public func scoreboard() -> [Scorecard] {
        withLock { scoreHistory.values.compactMap(\.last) }
    }

    public func checkProgress() -> (done: Int, total: Int) {
        withLock { (checkCompleted, checkTotal) }
    }

    private func runHealthHoldingOp() -> [AppEvent] {
        guard let sites else { return [] }
        let now = clock()
        let force = withLock { () -> Bool in
            let value = forceSiteCheck || probePausedAnyway
            forceSiteCheck = false
            probePausedAnyway = false
            return value
        }
        let enabled = withLock { ClientCatalog.enabled(in: clients) }
        let currentID = withLock { currentSummaryUnlocked().id }
        let slowed = withLock { autoSwitchTimes.filter { now.timeIntervalSince($0) <= 600 }.count >= 3 }
        let allDown = withLock { latestCardsUnlocked().allSatisfy { $0.score < 60 } && !latestCardsUnlocked().isEmpty }
        let local = sites.check(
            target: CheckCatalog.localNetwork,
            proxyPort: nil,
            proxyProtocol: nil,
            timeout: CheckCatalog.requestTimeout
        )
        withLock { localNetworkUp = local.outcome.up }
        var jobs: [(ClientSpec, CheckTarget)] = []
        let systemNow = withLock { lastSystem }
        for client in enabled {
            var spec = client
            if let endpoint = withLock({ endpoints.first { $0.clientID == client.id } }), endpoint.mixedPort > 0 {
                spec.proxyPort = endpoint.mixedPort
            }
            spec.proxyProtocol = liveProtocol(spec, port: spec.proxyPort, system: systemNow)
            guard (1...65535).contains(spec.proxyPort) else { continue }
            if client.id == "shadowrocket", withLock({ snooze.active }) { continue }
            let last = withLock { lastSiteCheck[client.id] }
            let pause = withLock { pauses[client.id] ?? LinePause() }
            if pause.manual { continue }
            if pause.paused && !PausePolicy.shouldProbe(state: pause, now: now, force: false) { continue }
            if HealthPolicy.due(
                isCurrent: client.id == currentID,
                lastCheck: last,
                now: now,
                force: force,
                slowed: slowed,
                allDown: allDown && local.outcome.up,
                currentInterval: SwitchModePlan.plan(mode: SwitchMode.parse(withLock { config.switchMode }), card: withLock { scoreHistory[client.id]?.last }).interval
            ) {
                jobs.append(contentsOf: CheckCatalog.throughProxy.map { (spec, $0) })
            }
        }
        withLock {
            checkTotal = jobs.count
            checkCompleted = 0
        }
        let samples = ParallelWork.run(items: jobs, limit: CheckCatalog.concurrency) { job in
            let sample = SiteProbe.check(
                sites,
                target: job.1,
                proxyPort: job.0.proxyPort,
                proxyProtocol: job.0.proxyProtocol,
                timeout: CheckCatalog.requestTimeout
            )
            self.withLock { self.checkCompleted += 1 }
            return (job.0, sample.outcome)
        }
        var grouped: [String: (ClientSpec, [SiteOutcome])] = [:]
        for (client, outcome) in samples {
            var entry = grouped[client.id] ?? (client, [])
            entry.1.append(outcome)
            grouped[client.id] = entry
        }
        if local.outcome.up, currentWouldFail(grouped: grouped, currentID: currentID, now: now) {
            if !localStillUp(sites) {
                withLock { localNetworkUp = false }
                return [AppEvent(title: "换线", body: "本地直连不通，这次不算线路失败，也不切换。", key: "health")]
            }
        }
        let action: HealthAction = withLock {
            let pausedBeforeHealth = pausedFlagsUnlocked()
            for (id, entry) in grouped {
                let card = ScoreRules.card(
                    key: LineKey(clientID: id),
                    label: entry.0.label,
                    clientLabel: entry.0.label,
                    sites: entry.1,
                    at: now
                )
                let live = id == currentID && observations[id]?.isCurrent == true && observations[id]?.healthy != false
                let transportOnly = entry.1.allSatisfy { !$0.up && $0.status == nil }
                if live && transportOnly && card.score < 60 {
                    lastSiteCheck[id] = now
                    continue
                }
                var history = scoreHistory[id] ?? []
                history.append(card)
                if history.count > 12 { history.removeFirst(history.count - 12) }
                scoreHistory[id] = history
                lastSiteCheck[id] = now
                let ownsProxy = id == currentID && observations[id]?.isCurrent == true
                if !(TargetBoard.failed(card) && ownsProxy) {
                    pauses[id] = PausePolicy.record(
                        failed: TargetBoard.failed(card),
                        reason: TargetBoard.failed(card) ? "评分 \(card.score)" : "",
                        state: pauses[id] ?? LinePause(),
                        now: now
                    )
                }
            }
            saveScoresUnlocked()
            let pausedBefore = Set(pauses.filter { $0.value.paused && !$0.value.manual }.map(\.key))
            for client in enabled where grouped[client.id] == nil {
                let pause = pauses[client.id] ?? LinePause()
                if pause.manual { continue }
                if pause.paused {
                    if PausePolicy.shouldProbe(state: pause, now: now, force: false) {
                        pauses[client.id] = PausePolicy.record(
                            failed: true,
                            reason: "没有可探测的端口，未改系统代理",
                            state: pause,
                            now: now
                        )
                    }
                    continue
                }
                if let observation = observations[client.id], Self.hardFailure(observation) {
                    let live = observation.isCurrent && observation.healthy != false
                    if !live {
                        pauses[client.id] = PausePolicy.record(
                            failed: true,
                            reason: observation.error ?? "客户端未连接",
                            state: pause,
                            now: now
                        )
                    }
                }
            }
            recordPauseChangesUnlocked(before: pausedBeforeHealth)
            saveStateUnlocked()
            let cards = latestCardsUnlocked()
            let current = cards.first { $0.key.clientID == currentID && $0.key.node == nil }
            let currentHealthy = current.map { !TargetBoard.failed($0) } ?? false
            let backups = cards.filter { card in
                let id = card.key.clientID
                if pauses[id]?.paused == true { return false }
                if currentHealthy && pausedBefore.contains(id) { return false }
                return card.key != current?.key
            }
            if let current, let best = ScoreRules.rank(backups).first, current.score + 30 <= best.score {
                if gapSince == nil { gapSince = now }
            } else {
                gapSince = nil
            }
            return HealthPolicy.decide(HealthInput(
                now: now,
                autoEnabled: config.autoSwitchEnabled,
                localNetworkUp: localNetworkUp,
                current: current,
                backups: backups,
                currentHistory: scoreHistory[currentID] ?? [],
                lastAutoSwitchAt: autoSwitchTimes.last,
                autoSwitchTimes: autoSwitchTimes,
                manualHoldUntil: manualHoldUntil,
                pinnedKey: pinnedKey,
                gapSince: gapSince,
                slowed: slowed,
                mode: SwitchMode.parse(config.switchMode),
                avoidClient: avoidClient,
                avoidUntil: avoidUntil
            ))
        }
        switch action {
        case .hold:
            return []
        case .notify(let text):
            return [AppEvent(title: "换线", body: text, key: "health")]
        case .retestSoon(let text):
            var events = [AppEvent(title: "换线", body: text, key: "health")]
            if !recovering, let recovery = attemptRecovery(now: clock()) {
                events.append(recovery)
                recovering = true
                withLock { forceSiteCheck = true }
                events.append(contentsOf: runHealthHoldingOp())
                recovering = false
            }
            return events
        case .switchTo(let key, let reason):
            let previousID = withLock { currentSummaryUnlocked().id }
            let previousScore = withLock { scoreHistory[previousID]?.last }
            let attempt = performHoldingOp(client: key.clientID, source: .auto, reason: reason)
            if attempt.ok {
                withLock {
                    avoidClient = previousID
                    avoidUntil = clock().addingTimeInterval(600)
                    if previousID == "shadowrocket" { shadowrocketLeftAt = clock() }
                }
            }
            if attempt.ok, let previousScore, let client = withLock({ clients.first { $0.id == key.clientID } }) {
                let reviewed = review(client: client, sites: sites, now: clock())
                if let reviewed, !ScoreRules.improved(reviewed, comparedTo: previousScore) {
                    _ = performHoldingOp(client: previousID, source: .auto, reason: "切到\(client.label)后复查没有变好，退回\(label(previousID))")
                    return [AppEvent(title: "换线", body: "已切到\(client.label)但复查没有变好，已退回。", key: "switched")]
                }
            }
            let body = attempt.ok ? attempt.message + "。" + reason : attempt.message
            return [AppEvent(title: "换线", body: body, key: "switched")]
        }
    }

    private func review(client: ClientSpec, sites: SiteChecking, now: Date) -> Scorecard? {
        let outcomes = CheckCatalog.throughProxy.map { target in
            SiteProbe.check(
                sites,
                target: target,
                proxyPort: client.proxyPort,
                proxyProtocol: client.proxyProtocol,
                timeout: CheckCatalog.requestTimeout
            ).outcome
        }
        let card = ScoreRules.card(key: LineKey(clientID: client.id), label: client.label, clientLabel: client.label, sites: outcomes, at: now)
        withLock {
            var history = scoreHistory[client.id] ?? []
            history.append(card)
            scoreHistory[client.id] = history
        }
        return card
    }

    public func secretPresence() -> [SecretPresence] {
        SecretBook.presence(store: secrets)
    }

    public func secretDisplay() -> [SecretDisplay] {
        SecretBook.display(store: secrets)
    }

    public func saveSecret(client: String, kind: SecretKind, value: String) -> String? {
        SecretBook.save(store: secrets, client: client, kind: kind, value: value)
    }

    public func deleteSecret(client: String, kind: SecretKind) -> String? {
        SecretBook.delete(store: secrets, client: client, kind: kind)
    }

    public func sharedSubscriptions() -> [SharedSubscriptionPublic] {
        SharedSubscriptionBook.publish(SharedSubscriptionBook.list(store: secrets), stats: loadStats())
    }

    public func saveSharedSubscription(id: String?, label: String, url: String, clients: [String]) -> String? {
        SharedSubscriptionBook.save(store: secrets, id: id, label: label, url: url, clients: clients)
    }

    public func deleteSharedSubscription(id: String) -> String? {
        let error = SharedSubscriptionBook.delete(store: secrets, id: id)
        if error == nil {
            var stats = loadStats()
            stats.removeAll { $0.id == id }
            saveStats(stats)
        }
        return error
    }

    public func inspectSharedSubscription(id: String) -> String {
        guard let row = SharedSubscriptionBook.list(store: secrets).first(where: { $0.id == id }) else { return "没有这条订阅" }
        guard let fetcher else { return "当前环境不能拉取订阅" }
        let fetched = fetcher.fetch(url: row.url)
        if let error = fetched.error, fetched.body.isEmpty {
            return "拉取失败。\(error)"
        }
        var stats = SubscriptionText.summarize(body: fetched.body, userInfo: fetched.userInfo)
        stats = SubscriptionStats(id: id, format: stats.format, nodes: stats.nodes, upload: stats.upload, download: stats.download, total: stats.total, expire: stats.expire, notice: stats.notice)
        var stored = loadStats()
        stored.removeAll { $0.id == id }
        stored.append(stats)
        saveStats(stored)
        let notice = stats.notice.isEmpty ? "" : " \(stats.notice)"
        return "\(row.label)：\(stats.nodes) 个节点，\(SubscriptionText.remaining(upload: stats.upload, download: stats.download, total: stats.total))，\(SubscriptionText.expire(stats.expire))\(notice)"
    }

    public func previewSharedImport(id: String) -> ImportPreview? {
        guard let row = SharedSubscriptionBook.list(store: secrets).first(where: { $0.id == id }) else { return nil }
        return ImportPreview(id: row.id, label: row.label, clients: row.clients, lines: importLines(for: row.clients))
    }

    public func confirmSharedImport(id: String, home: String) -> String {
        guard let row = SharedSubscriptionBook.list(store: secrets).first(where: { $0.id == id }) else { return "没有这条订阅" }
        var notes: [String] = []
        if row.clients.contains("clash") {
            notes.append(writeMihomo(row, home: home))
        }
        if row.clients.contains("shadowrocket") {
            notes.append(openShadowrocket(row))
        }
        let text = notes.joined(separator: "")
        withLock {
            _ = appendLogUnlocked(source: .window, from: "", to: row.clients.joined(separator: ","), reason: "导入订阅 \(row.label)", ok: !text.contains("失败") && !text.contains("读不到"), exitCode: 0, output: "")
        }
        return text
    }

    private func importLines(for clients: [String]) -> [String] {
        var lines: [String] = []
        if clients.contains("clash") {
            lines.append("mihomo：先把配置备份为 .huanxian-backup，再写入订阅。provider 使用 DIRECT，并在规则最前加入订阅域名直连。")
        }
        if clients.contains("shadowrocket") {
            lines.append("小火箭：打开客户端并请求导入这条订阅。")
        }
        return lines
    }

    private func writeMihomo(_ row: SharedSubscription, home: String) -> String {
        guard let path = MihomoConfigLocations.candidates(home: home).first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return "读不到 mihomo 配置，没有写入。"
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8),
              let updated = MihomoConfigEdit.installingDirectProvider(yaml: text, provider: row.id, url: row.url) else {
            return "没有改成带直连的订阅配置。"
        }
        if let error = ConfigFileBackup.replace(at: path, with: updated) { return error + "。" }
        if let subscription, let error = subscription.refreshClashProvider(port: 9090, provider: row.id) {
            return "已备份并写入 mihomo，但刷新失败。\(error)。"
        }
        return "已备份并写入 mihomo，订阅域名走直连。"
    }

    private func openShadowrocket(_ row: SharedSubscription) -> String {
        guard let link = ShadowrocketLink.addSubscription(url: row.url, remark: row.label) else { return "小火箭导入链接无效。" }
        guard let links else { return "当前环境不能打开小火箭。" }
        if let error = links.open(url: link) { return "没能打开小火箭。\(error)。" }
        return "已打开小火箭并请求导入。"
    }

    private func loadStats() -> [SubscriptionStats] {
        guard let data = try? Data(contentsOf: paths.subscriptionStats) else { return [] }
        return (try? JSONCoders.decoder().decode([SubscriptionStats].self, from: data)) ?? []
    }

    private func saveStats(_ stats: [SubscriptionStats]) {
        guard let data = try? JSONCoders.encoder().encode(stats) else { return }
        try? data.write(to: paths.subscriptionStats, options: .atomic)
    }

    public func proposeMihomoSubscriptions(home: String) -> [SubscriptionProposal] {
        var found: [String] = []
        for path in MihomoConfigLocations.candidates(home: home) {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for url in ProviderURLScan.subscriptionURLs(in: text) where !found.contains(url) {
                found.append(url)
            }
        }
        proposals = [:]
        return found.enumerated().map { index, url in
            proposals[index] = url
            return SubscriptionProposal(id: index, mask: SecretMask.subscription(url))
        }
    }

    public func confirmProposal(_ id: Int) -> String? {
        guard let url = proposals[id] else { return "没有待确认的订阅" }
        let error = SecretBook.save(store: secrets, client: "clash", kind: .subscription, value: url)
        if error == nil { proposals[id] = nil }
        return error
    }

    public func refreshSavedSubscriptions() -> String {
        attemptRecovery(now: clock(), ignoreCooldown: true)?.body ?? "没有已保存的订阅可更新"
    }

    public func relogin(_ client: String) -> String {
        guard client == "jilianyun" || client == "shadowrocket" else {
            return "这个客户端没有登录填写"
        }
        guard let account = SecretAccount.key(client: client, kind: .username),
              let passwordAccount = SecretAccount.key(client: client, kind: .password),
              let username = secrets.load(account: account),
              let password = secrets.load(account: passwordAccount) else {
            return "请到账号与订阅里填写账号和密码"
        }
        guard let login else { return "当前环境不能填写登录窗口" }
        if !login.isTrusted() {
            return "请在系统设置的辅助功能里允许换线，然后再试一次"
        }
        if let error = login.fill(client: client, username: username, password: password) {
            return "重新登录失败。请到账号与订阅里重新填写，新的内容会覆盖旧的。"
                + (error.isEmpty ? "" : " \(error)")
        }
        return "已把保存的账号密码填进登录窗口"
    }

    private func attemptRecovery(now: Date, ignoreCooldown: Bool = false) -> AppEvent? {
        let cards = withLock { latestCardsUnlocked() }
        let allDown = !cards.isEmpty && cards.allSatisfy { $0.score < 60 }
        let authExpired = withLock { observations.values.contains { $0.output.contains("AUTH=expired") } }
        let localUp = withLock { localNetworkUp }
        let last = withLock { lastRecoveryAt }
        if !ignoreCooldown && !RecoveryPolicy.shouldAttempt(
            allDown: allDown,
            localUp: localUp,
            authExpired: authExpired,
            lastAttempt: last,
            now: now
        ) {
            return nil
        }
        withLock { lastRecoveryAt = now }
        var providerNames: [String] = []
        if secrets.contains(account: SecretAccount.key(client: "clash", kind: .subscription) ?? "") {
            providerNames.append(clashProviderName)
        }
        for item in SharedSubscriptionBook.list(store: secrets) where item.clients.contains("clash") && !providerNames.contains(item.id) {
            providerNames.append(item.id)
        }
        if !providerNames.isEmpty {
            guard let subscription else {
                return AppEvent(title: "换线", body: "已保存 mihomo 订阅，但当前环境不能替它刷新。请到客户端里更新。", key: "subscription")
            }
            var errors: [String] = []
            for name in providerNames {
                if let error = subscription.refreshClashProvider(port: 9090, provider: name) {
                    errors.append(error)
                }
            }
            if errors.isEmpty {
                return AppEvent(title: "换线", body: "已更新 mihomo 订阅，正在重新检测。", key: "subscription")
            }
            return AppEvent(title: "换线", body: "更新订阅失败。请到账号与订阅里重新填写。\(errors.joined(separator: " "))", key: "subscription")
        }
        if authExpired {
            let message = relogin("jilianyun")
            return AppEvent(title: "换线", body: message, key: "relogin")
        }
        return AppEvent(title: "换线", body: "线路都不通。若订阅或登录过期，请到账号与订阅里重新填写。", key: "subscription")
    }

    private func latestCardsUnlocked() -> [Scorecard] {
        scoreHistory.values.compactMap(\.last)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

private let probeQueue = DispatchQueue(label: "huanxian.probe", attributes: .concurrent)

private final class SystemReadBox {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var stored: SystemView?
    private var signaled = false

    func finish(_ view: SystemView) {
        lock.lock()
        stored = view
        let first = !signaled
        signaled = true
        lock.unlock()
        if first { semaphore.signal() }
    }

    var view: SystemView? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func wait(seconds: TimeInterval) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }
}

private final class ProbeBag {
    private let lock = NSLock()
    private var storage: [ProbeSample] = []

    func add(_ sample: ProbeSample) {
        lock.lock()
        storage.append(sample)
        lock.unlock()
    }

    var items: [ProbeSample] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
