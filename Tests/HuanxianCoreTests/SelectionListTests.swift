import XCTest
@testable import HuanxianCore

final class SelectionListTests: XCTestCase {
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

    private func line(
        _ id: String,
        _ label: String,
        active: Bool = false,
        score: Int? = nil,
        band: String = "",
        scriptError: String = "",
        paused: Bool = false,
        pauseReason: String = ""
    ) -> LineStatus {
        LineStatus(
            id: id,
            label: label,
            port: 1,
            apiPort: nil,
            active: active,
            latencyMs: nil,
            reachable: nil,
            probedAt: nil,
            scriptError: scriptError,
            score: score,
            band: band,
            paused: paused,
            pauseReason: pauseReason
        )
    }
}
