import XCTest
@testable import HuanxianCore

final class SelectionListTests: XCTestCase {
    func testCurrentNodeFollowsTheGroupActuallyInUse() {
        let nested = """
        {"proxies":{
          "GLOBAL":{"type":"Selector","now":"自动选择","all":["自动选择"]},
          "自动选择":{"type":"URLTest","now":"日本 02","all":["日本 02"]},
          "日本 02":{"type":"Vless"}
        }}
        """
        XCTAssertEqual(ClashJSON.picture(proxiesJSON: nested, providersJSON: "", delayStatus: 200).currentNode, "日本 02")
        let direct = #"{"proxies":{"GLOBAL":{"type":"Selector","now":"DIRECT","all":["DIRECT"]},"DIRECT":{"type":"Direct"}}}"#
        XCTAssertEqual(ClashJSON.picture(proxiesJSON: direct, providersJSON: "", delayStatus: 200).currentNode, "")
        let missing = #"{"proxies":{"GLOBAL":{"type":"Selector","now":"","all":[]}}}"#
        XCTAssertEqual(ClashJSON.picture(proxiesJSON: missing, providersJSON: "", delayStatus: 200).currentNode, "")
        let secret = "fixture-marker"
        XCTAssertFalse(ClashJSON.picture(proxiesJSON: nested, providersJSON: "secret: \(secret)", delayStatus: 200).currentNode.contains(secret))
    }

    func testSnapshotLinesShowBeforeAnyScore() {
        let lines = [
            line("shadowrocket", "小火箭", active: true, score: 100, band: "通"),
            line("clash", "mihomo", scriptError: "端口已开，但没有可用节点"),
            line("jilianyun", "极连云", paused: true, pauseReason: "已暂停（3 次失败）"),
        ]
        let rows = SelectionList.entries(lines: lines, cards: [], nodes: [], clashNote: "", currentID: "shadowrocket")
        XCTAssertEqual(rows.map(\.label), ["小火箭", "mihomo", "极连云"])
        XCTAssertEqual(rows[0].scoreText, "100 分 通")
        XCTAssertTrue(rows[0].current)
        XCTAssertTrue(rows[1].detail.contains("没有可用节点"))
        XCTAssertTrue(rows[2].paused)
        XCTAssertTrue(rows[2].detail.contains("已暂停（3 次失败）"))
    }

    func testGlobalNodesStayWhenAnotherGroupFilterIsEmpty() {
        let json = """
        {"proxies":{
          "GLOBAL":{"type":"Selector","all":["香港 01","套餐到期","剩余流量","DIRECT"],"now":"香港 01"},
          "化A":{"type":"Selector","all":[],"now":""},
          "香港 01":{"type":"Vless","alive":true},
          "套餐到期":{"type":"Vless"},
          "剩余流量":{"type":"Vless"},
          "DIRECT":{"type":"Direct"}
        }}
        """
        let picture = ClashJSON.picture(proxiesJSON: json, providersJSON: "", delayStatus: 404)
        XCTAssertEqual(picture.listedNodes.map(\.name), ["香港 01"])
        XCTAssertEqual(picture.currentNode, "香港 01")
        XCTAssertEqual(picture.listedNodes.map(\.group), ["GLOBAL"])
        XCTAssertTrue(picture.emptyGroups.contains("化A"))
        let note = NativeLogic.clashDetail(portOpen: true, picture: picture)
        XCTAssertTrue(note.contains("化A"))
        XCTAssertTrue(note.contains("没有匹配到节点"))
        let rows = SelectionList.entries(
            lines: [line("clash", "mihomo", scriptError: "端口已开，但没有可用节点。订阅里没有可用节点")],
            cards: [],
            nodes: picture.listedNodes,
            clashNote: note,
            currentID: ""
        )
        XCTAssertEqual(rows.map(\.label), ["mihomo", "香港 01 · GLOBAL"])
        XCTAssertTrue(rows[0].detail.contains("没有可用节点") || rows[0].detail.contains("没有匹配"))
    }

    func testBuiltinOnlyGroupsExplainProviderNodes() {
        let proxies = """
        {"proxies":{
          "AI":{"type":"Selector","now":"COMPATIBLE","all":["COMPATIBLE"],"filter":"化A"},
          "GLOBAL":{"type":"Selector","now":"DIRECT","all":["DIRECT","REJECT","COMPATIBLE","AI"]},
          "PROXY":{"type":"Selector","now":"AI","all":["AI","COMPATIBLE"]},
          "DIRECT":{"type":"Direct"},
          "REJECT":{"type":"Reject"},
          "COMPATIBLE":{"type":"Compatible"},
          "AI":{"type":"Selector","now":"COMPATIBLE","all":["COMPATIBLE"],"filter":"化A"}
        }}
        """
        let providers = """
        {"providers":{"sub":{"proxies":[
          {"name":"香港 01","type":"Vless"},
          {"name":"套餐到期","type":"Vless"},
          {"name":"剩余流量","type":"Vless"}
        ]}}}
        """
        let picture = ClashJSON.picture(proxiesJSON: proxies, providersJSON: providers, delayStatus: 404)
        XCTAssertEqual(picture.nodes, 0)
        XCTAssertTrue(picture.diagnosis.contains("没有可用节点"))
        XCTAssertTrue(picture.diagnosis.contains("化A"))
        XCTAssertTrue(picture.diagnosis.contains("信息节点"))
        XCTAssertTrue(picture.diagnosis.contains("不在任何组"))
        XCTAssertEqual(picture.listedNodes.map(\.name), ["香港 01"])
        XCTAssertFalse(picture.listedNodes[0].selectable)
        let detail = NativeLogic.clashDetail(portOpen: true, picture: picture)
        let paused = SelectionList.entries(
            lines: [line("clash", "mihomo", scriptError: detail + "。小火箭 TUN 198.18.0.1/24 与 mihomo fake-ip 198.18.0.1/16 重叠", paused: true, pauseReason: "已暂停（3 次失败）")],
            cards: [],
            nodes: picture.listedNodes,
            clashNote: detail,
            currentID: ""
        )
        XCTAssertTrue(paused[0].paused)
        XCTAssertTrue(paused[0].detail.contains("没有可用节点"))
        XCTAssertTrue(paused[0].detail.contains("重叠"))
        XCTAssertTrue(paused[0].detail.contains("已暂停"))
        XCTAssertEqual(paused[1].detail, "不在任何组，无法切换")
    }

    func testMissingControllerIsExplained() {
        let note = NativeLogic.clashDetail(portOpen: true, picture: .needsSecret)
        let rows = SelectionList.entries(
            lines: [line("clash", "mihomo")],
            cards: [],
            nodes: [],
            clashNote: note,
            currentID: ""
        )
        XCTAssertTrue(rows[0].detail.contains("9090 需要密钥"))
        XCTAssertEqual(rows.count, 1)
    }

    func testOverlapDoesNotReplaceNodeStatus() {
        let system = SystemView(
            listeners: [PortListener(port: 7890, process: "mihomo"), PortListener(port: 1082, process: "MacPacket")],
            processes: ["mihomo", "MacPacketTunnel"],
            tunAddresses: ["198.18.0.1"],
            defaultInterface: "utun6"
        )
        let picture = ClashJSON.picture(
            proxiesJSON: #"{"proxies":{"GLOBAL":{"type":"Selector","all":[],"now":""},"化A":{"type":"Selector","all":[]}}}"#,
            providersJSON: "",
            delayStatus: 404
        )
        let rows = NativeLogic.observe(clients: ClientCatalog.defaults(vpnCtlPath: ""), system: system, clash: picture)
        let clash = rows.first { $0.id == "clash" }?.error ?? ""
        XCTAssertTrue(clash.contains("没有可用节点"))
        XCTAssertTrue(clash.contains("重叠"))
        XCTAssertTrue(clash.contains("化A"))
    }

    func testPickerGroupsNodesAndColorsDelay() {
        let lines = [
            line("shadowrocket", "小火箭", active: true, score: 100, band: "通", latencyMs: 120),
            line("clash", "mihomo", scriptError: "端口已开，但没有可用节点"),
            line("jilianyun", "极连云", scriptError: "客户端未连接", paused: true, pauseReason: "已暂停（3 次失败）"),
        ]
        let nodes = [
            ClashNode(name: "香港 02", group: "GLOBAL", selected: true),
            ClashNode(name: "套餐到期", group: "GLOBAL", selectable: true),
            ClashNode(name: "备用", group: "不在任何组", selectable: false),
        ]
        let rows = NodePicker.rows(
            lines: lines,
            nodesByClient: ["clash": nodes],
            delays: [StoredDelay(clientID: "clash", node: "香港 02", milliseconds: 420, timedOut: false)]
        )
        XCTAssertEqual(rows.map(\.title), ["小火箭", "小火箭", "mihomo", "香港 02", "套餐到期", "备用", "极连云", "极连云"])
        XCTAssertEqual(rows.map(\.kind), [.header, .client, .header, .node, .node, .node, .header, .client])
        XCTAssertTrue(rows[1].current)
        XCTAssertEqual(rows[1].delayText, "120")
        XCTAssertEqual(rows[1].tone, .green)
        XCTAssertTrue(rows[1].switchable)
        XCTAssertTrue(rows[1].tooltip.contains("100 分"))
        XCTAssertFalse(rows[3].current)
        XCTAssertEqual(rows[3].delayText, "420")
        XCTAssertEqual(rows[3].tone, .yellow)
        XCTAssertTrue(rows[3].switchable)
        XCTAssertEqual(rows[4].reason, "信息节点")
        XCTAssertFalse(rows[4].switchable)
        XCTAssertEqual(rows[5].reason, "不在任何组")
        XCTAssertTrue(rows[6].paused)
        XCTAssertEqual(rows[7].reason, "未连接")
        XCTAssertFalse(rows[7].switchable)
        XCTAssertTrue(rows[2].tooltip.contains("没有可用节点"))
        XCTAssertFalse(rows[2].title.contains("分"))
        let jobs = DelayPlan.jobs(rows: rows)
        XCTAssertEqual(jobs.map(\.clientID), ["shadowrocket", "clash"])
        XCTAssertEqual(jobs.map(\.node), ["", "香港 02"])
        XCTAssertFalse(jobs[0].usesController)
        XCTAssertTrue(jobs[1].usesController)
    }

    func testDelayToneBands() {
        XCTAssertEqual(DelayTone.tone(milliseconds: nil, timedOut: false), .unset)
        XCTAssertEqual(DelayTone.text(milliseconds: nil, timedOut: false), "—")
        XCTAssertEqual(DelayTone.tone(milliseconds: 299, timedOut: false), .green)
        XCTAssertEqual(DelayTone.tone(milliseconds: 300, timedOut: false), .yellow)
        XCTAssertEqual(DelayTone.tone(milliseconds: 799, timedOut: false), .yellow)
        XCTAssertEqual(DelayTone.tone(milliseconds: 800, timedOut: false), .red)
        XCTAssertEqual(DelayTone.text(milliseconds: nil, timedOut: true), "超时")
        XCTAssertEqual(ClashDelayJSON.read(body: #"{"delay":186}"#, status: 200).milliseconds, 186)
        XCTAssertFalse(ClashDelayJSON.read(body: #"{"delay":186}"#, status: 200).timedOut)
        XCTAssertTrue(ClashDelayJSON.read(body: #"{"delay":0}"#, status: 200).timedOut)
        XCTAssertTrue(ClashDelayJSON.read(body: "", status: 504).timedOut)
    }

    func testCurrentNodeIsCheckedOnlyOnTheActiveClient() {
        let lines = [
            line("clash", "mihomo", active: true),
            line("swiftgate", "SwiftGate"),
        ]
        let rows = NodePicker.rows(
            lines: lines,
            nodesByClient: [
                "clash": [ClashNode(name: "香港 01", group: "GLOBAL", selected: true)],
                "swiftgate": [ClashNode(name: "日本 01", group: "GLOBAL", selected: true)],
            ],
            delays: []
        )
        let checked = rows.filter(\.current).map(\.title)
        XCTAssertEqual(checked, ["香港 01"])
        XCTAssertEqual(rows.first { $0.title == "香港 01" }?.delayText, "—")
    }

    func testListenerNodesStayClickableWhenTheControllerHidesItsSecret() {
        let rows = NodePicker.rows(
            lines: [line("swiftgate", "SwiftGate", active: true, scriptError: "控制接口需要密钥，SwiftGate 不公开")],
            nodesByClient: ["swiftgate": [ClashNode(name: "节点 55442", group: "listener", port: 55442)]],
            delays: []
        )
        let node = rows.first { $0.title == "节点 55442" }
        XCTAssertEqual(node?.port, 55442)
        XCTAssertTrue(node?.switchable == true)
        XCTAssertEqual(node?.reason, "")
        XCTAssertTrue(rows[0].tooltip.contains("不公开"))
        let jobs = DelayPlan.jobs(rows: rows)
        XCTAssertEqual(jobs.map(\.port), [55442])
        XCTAssertFalse(jobs[0].usesController)
    }

    func testMeasurePickerDelayStoresProxyLatency() {
        let (engine, _, prober, _, _) = makeEngine()
        var samples = prober.samples
        samples["shadowrocket"] = sample("shadowrocket", ms: 42)
        prober.samples = samples
        let stored = engine.measurePickerDelay(clientID: "shadowrocket", node: "")
        XCTAssertEqual(stored.milliseconds, 42)
        XCTAssertFalse(stored.timedOut)
        XCTAssertEqual(prober.ports, [1082])
        XCTAssertEqual(engine.storedDelays().map(\.milliseconds), [42])
        let missing = engine.measurePickerDelay(clientID: "clash", node: "香港 01")
        XCTAssertTrue(missing.timedOut)
        XCTAssertNil(missing.milliseconds)
    }

    private func line(
        _ id: String,
        _ label: String,
        active: Bool = false,
        score: Int? = nil,
        band: String = "",
        scriptError: String = "",
        paused: Bool = false,
        pauseReason: String = "",
        latencyMs: Int? = nil,
        reachable: Bool? = nil
    ) -> LineStatus {
        LineStatus(
            id: id,
            label: label,
            port: 1,
            apiPort: nil,
            active: active,
            latencyMs: latencyMs,
            reachable: reachable,
            probedAt: nil,
            scriptError: scriptError,
            score: score,
            band: band,
            paused: paused,
            pauseReason: pauseReason
        )
    }
}
