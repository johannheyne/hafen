import XCTest
@testable import Hafen

/// Tests für Netzwerk-Kennung (route/arp-Parser) und die Entscheidung über das Abschalten des LAN-Zugriffs.
final class NetworkIdentityTests: XCTestCase {
    private let route = """
       route to: default
    destination: default
           mask: default
        gateway: 192.168.2.1
      interface: en0
          flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
    """

    func testParseDefaultRoute() {
        let r = NetworkIdentity.parseDefaultRoute(route)
        XCTAssertEqual(r?.gateway, "192.168.2.1")
        XCTAssertEqual(r?.interface, "en0")
        XCTAssertNil(NetworkIdentity.parseDefaultRoute("route: writing to routing socket: not in table"))
        XCTAssertNil(NetworkIdentity.parseDefaultRoute("gateway: link#14\ninterface: utun3"))
    }

    func testParseARPNormalizesAndPrefersInterface() {
        let out = """
        ? (192.168.2.1) at 50:6f:c:fe:37:e0 on en0 ifscope [ethernet]
        ? (192.168.2.1) at 11:22:33:44:55:66 on en1 ifscope [ethernet]
        """
        XCTAssertEqual(NetworkIdentity.parseARP(out, interface: "en0"), "50:6f:0c:fe:37:e0")
        XCTAssertEqual(NetworkIdentity.parseARP(out, interface: "en1"), "11:22:33:44:55:66")
        XCTAssertEqual(NetworkIdentity.parseARP(out), "50:6f:0c:fe:37:e0")
    }

    func testParseARPWithoutUsableEntry() {
        XCTAssertNil(NetworkIdentity.parseARP("? (192.168.2.1) at (incomplete) on en0 ifscope [ethernet]"))
        XCTAssertNil(NetworkIdentity.parseARP("192.168.2.1 (192.168.2.1) -- no entry"))
        XCTAssertNil(NetworkIdentity.parseARP(""))
    }

    func testDecide() {
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: "a", current: "a"), .keep)
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: "a", current: "b"), .disable)
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: "a", current: nil), .keep)
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: nil, current: "b"), .adopt("b"))
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: nil, current: nil), .keep)
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: false, stored: "a", current: "b"), .keep)
    }

    func testDecideKeepsWhenOnlyGatewayIPIsKnown() {
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: "aa:bb:cc:dd:ee:ff", current: "ip:192.168.2.1"), .keep)
        XCTAssertEqual(NetworkIdentity.decide(lanAccess: true, stored: "ip:192.168.2.1", current: "ip:10.0.0.1"), .disable)
    }
}
