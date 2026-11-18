import AppKit
import Foundation

enum Huanxian {
    static let clients: [(id: String, label: String)] = [
        ("shadowrocket", "小火箭"),
        ("clash", "mihomo"),
        ("jilianyun", "极连云"),
    ]

    static var ctlPath: String {
        let env = ProcessInfo.processInfo.environment["VPN_CTL"] ?? ""
        if !env.isEmpty { return env }
        return NSHomeDirectory()
            + "/.hermes/skills/devops/vpn-stability-agent/scripts/vpn_ctl.sh"
    }

    static func parseKV(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = String(line).trimmingCharacters(in: .whitespaces)
            if raw.isEmpty || raw.hasPrefix("#") || raw.hasPrefix("[") { continue }
            guard let eq = raw.firstIndex(of: "=") else { continue }
            let key = String(raw[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(raw[raw.index(after: eq)...])
                .trimmingCharacters(in: .whitespaces)
            let keyOK = !key.isEmpty && key.allSatisfy { $0.isLetter || $0 == "_" }
            if keyOK { out[key] = val }
        }
        return out
    }

    static func title(for fields: [String: String]) -> String {
        fields["HEALTHY"] == "1" ? "换线·通" : "换线·断"
    }

    static func label(for id: String) -> String {
        clients.first { $0.id == id }?.label ?? id
    }

    /// Only these three ids may be passed to `vpn_ctl.sh switch`.
    static func switchArgs(for client: String) -> [String]? {
        guard clients.contains(where: { $0.id == client }) else { return nil }
        return ["switch", client]
    }
}

struct CtlResult {
    var code: Int32
    var stdout: String
    var stderr: String
    var fields: [String: String] { Huanxian.parseKV(stdout) }
}

func runCtl(_ args: [String]) -> CtlResult {
    let path = Huanxian.ctlPath
    guard FileManager.default.isExecutableFile(atPath: path) else {
        return CtlResult(code: 127, stdout: "", stderr: "missing \(path)\n")
    }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/bash")
    proc.arguments = [path] + args
    let out = Pipe()
    let err = Pipe()
    proc.standardOutput = out
    proc.standardError = err
    do {
        try proc.run()
    } catch {
        return CtlResult(code: 127, stdout: "", stderr: "\(error)\n")
    }
    proc.waitUntilExit()
    let so = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let se = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return CtlResult(code: proc.terminationStatus, stdout: so, stderr: se)
}

enum SelfTest {
    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "PASS \(name)" : "FAIL \(name)")
            if !ok { fails += 1 }
        }

        let sample = """
        ACTIVE=shadowrocket
        PROXY=http://127.0.0.1:1082
        API=http://127.0.0.1:9090
        HEALTHY=1
        ALT_CLIENT=none
        ALT_PROXY=
        SYS_PROXY=http://127.0.0.1:1082
        CLASH_LISTEN=http://127.0.0.1:7890
        SR_LISTEN=http://127.0.0.1:1082
        JL_LISTEN=
        DETAIL=system_proxy
        """
        let fields = Huanxian.parseKV(sample)
        check("parse active", fields["ACTIVE"] == "shadowrocket")
        check("parse empty alt", fields["ALT_PROXY"] == "")
        check("title up", Huanxian.title(for: fields) == "换线·通")

        var down = fields
        down["HEALTHY"] = "0"
        check("title down", Huanxian.title(for: down) == "换线·断")
        check("missing healthy is down", Huanxian.title(for: [:]) == "换线·断")

        let noisy = "[2026-11-19 02:15:40] detect ACTIVE=clash\nACTIVE=jilianyun\nHEALTHY=1\n"
        check("ignore log line", Huanxian.parseKV(noisy)["ACTIVE"] == "jilianyun")

        check("switch clash", Huanxian.switchArgs(for: "clash") == ["switch", "clash"])
        check(
            "switch sr",
            Huanxian.switchArgs(for: "shadowrocket") == ["switch", "shadowrocket"]
        )
        check("switch jl", Huanxian.switchArgs(for: "jilianyun") == ["switch", "jilianyun"])
        check("reject unknown", Huanxian.switchArgs(for: "heal") == nil)
        check("reject inject", Huanxian.switchArgs(for: "clash; rm") == nil)
        check("three clients", Huanxian.clients.count == 3)
        check("ctl is vpn_ctl", Huanxian.ctlPath.hasSuffix("vpn_ctl.sh"))
        check("self-test did not switch", !CommandLine.arguments.contains("switch"))

        if fails == 0 {
            print("self-test ok")
            return 0
        }
        print("self-test failed \(fails)")
        return 1
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var fields: [String: String] = [:]
    private var lastOutput = ""
    private var busy = false
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "换线·…"
        menu.delegate = self
        statusItem.menu = menu
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        fill(menu)
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let active = fields["ACTIVE"] ?? ""
        let head = NSMenuItem(title: statusLine(), action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        menu.addItem(.separator())
        for client in Huanxian.clients {
            let item = NSMenuItem(
                title: client.label,
                action: #selector(switchClient(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = client.id
            item.state = client.id == active ? .on : .off
            item.isEnabled = !busy
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "刷新", action: #selector(onRefresh), keyEquivalent: "r")
        refreshItem.target = self
        refreshItem.isEnabled = !busy
        menu.addItem(refreshItem)
        let copyItem = NSMenuItem(title: "复制上次输出", action: #selector(onCopy), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = !lastOutput.isEmpty
        menu.addItem(copyItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(onQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func statusLine() -> String {
        let id = fields["ACTIVE"] ?? "未知"
        let proxy = fields["PROXY"] ?? ""
        if proxy.isEmpty { return "当前 \(Huanxian.label(for: id))" }
        return "当前 \(Huanxian.label(for: id))  \(proxy)"
    }

    private func applyTitle() {
        statusItem.button?.title = busy ? "换线·切" : Huanxian.title(for: fields)
    }

    @objc private func onRefresh() { refresh() }

    private func refresh() {
        if busy { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = runCtl(["detect"])
            DispatchQueue.main.async {
                guard let self else { return }
                if result.code == 0 || !result.fields.isEmpty {
                    self.fields = result.fields
                }
                self.lastOutput = result.stdout
                if result.code != 0 && !result.stderr.isEmpty {
                    self.lastOutput += result.stderr
                }
                self.applyTitle()
            }
        }
    }

    @objc private func switchClient(_ sender: NSMenuItem) {
        guard !busy, let id = sender.representedObject as? String,
              let args = Huanxian.switchArgs(for: id) else { return }
        busy = true
        applyTitle()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let switched = runCtl(args)
            let detected = runCtl(["detect"])
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                var text = switched.stdout
                if !switched.stderr.isEmpty { text += switched.stderr }
                if !detected.stdout.isEmpty {
                    self.fields = detected.fields
                    text += detected.stdout
                }
                self.lastOutput = text
                self.applyTitle()
            }
        }
    }

    @objc private func onCopy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastOutput, forType: .string)
    }

    @objc private func onQuit() {
        NSApp.terminate(nil)
    }
}

@main
enum Main {
    static var delegate: AppDelegate?

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let cmd = args.first {
            switch cmd {
            case "self-test":
                exit(SelfTest.run())
            case "detect":
                exit(printDetect())
            default:
                fputs("usage: huanxian [self-test|detect]\n", stderr)
                exit(2)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    static func printDetect() -> Int32 {
        let result = runCtl(["detect"])
        FileHandle.standardOutput.write(Data(result.stdout.utf8))
        let active = result.fields["ACTIVE"] ?? "unknown"
        let state = result.fields["HEALTHY"] == "1" ? "通" : "断"
        print("当前客户端=\(active)")
        print("状态=\(state)")
        if result.code != 0 {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        return result.code == 0 ? 0 : result.code
    }
}
