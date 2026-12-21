import XCTest
@testable import HuanxianCore

final class NetworkServiceTests: XCTestCase {
    private let orderText = """
    An asterisk (*) denotes that a network service is disabled.
    (1) Thunderbolt Bridge
    (Hardware Port: Thunderbolt Bridge, Device: bridge0)

    (2) Wi-Fi
    (Hardware Port: Wi-Fi, Device: en0)

    (3) iPhone USB
    (Hardware Port: iPhone USB, Device: )

    (4) Shadowrocket
    (Hardware Port: com.liguangming.Shadowrocket, Device: )
    """

    private let ifconfig = """
    bridge0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    \tinet 192.168.1.8 netmask 0xffffff00 broadcast 192.168.1.255
    utun6: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500
    \tinet 198.18.0.1 --> 198.18.0.1 netmask 0xffffff00
    """

    func testPrimaryWiFiIsChosenInsteadOfThunderboltBridge() {
        let order = NetworkServicePick.order(from: orderText)
        XCTAssertEqual(order.map(\.name), ["Thunderbolt Bridge", "Wi-Fi", "iPhone USB", "Shadowrocket"])
        let primary = NetworkServicePick.primary(from: """
        <dictionary> {
          PrimaryInterface : en0
          PrimaryService : 11111111-2222-3333-4444-555555555555
          Router : 192.168.1.1
        }
        """)
        XCTAssertEqual(primary.interfaceName, "en0")
        let chosen = NetworkServicePick.choose(
            primary: primary,
            order: order,
            ipv4Devices: NetworkServicePick.ipv4Devices(from: ifconfig)
        )
        XCTAssertEqual(chosen, "Wi-Fi")
        XCTAssertNotEqual(chosen, "Thunderbolt Bridge")
    }

    func testUtunPrimaryFallsBackToWiFi() {
        let order = NetworkServicePick.order(from: orderText)
        let primary = NetworkServicePick.primary(from: "PrimaryInterface : utun6\nPrimaryService : ABC\n")
        let chosen = NetworkServicePick.choose(
            primary: primary,
            order: order,
            ipv4Devices: NetworkServicePick.ipv4Devices(from: ifconfig)
        )
        XCTAssertEqual(chosen, "Wi-Fi")
        XCTAssertNotEqual(chosen, "Thunderbolt Bridge")
        XCTAssertNotEqual(chosen, "Shadowrocket")
    }

    func testEmptyReadbackSaysProxyIsOffAndNamesTheService() {
        let empty = NetworkServicePick.readbackFailure(live: SystemView(), port: 7890, service: "Wi-Fi")
        XCTAssertTrue(empty.contains("系统代理未开启（空）"))
        XCTAssertTrue(empty.contains("Wi-Fi"))
        XCTAssertFalse(empty.contains("另一组代理"))
        let other = NetworkServicePick.readbackFailure(
            live: SystemView(socksEnabled: true, socksHost: "127.0.0.1", socksPort: 1082),
            port: 7890,
            service: "Wi-Fi"
        )
        XCTAssertTrue(other.contains("127.0.0.1:1082"))
        XCTAssertFalse(other.contains("另一组代理"))
        XCTAssertFalse(other.contains("系统代理未开启"))
    }
}
