import XCTest
@testable import Hafen

/// Tests für die Auswahl der per Bonjour angekündigten Domains und Adressen.
final class BonjourServiceTests: XCTestCase {
    func testAnnounceableDomainsFiltersAndNormalizes() {
        let result = BonjourService.announceableDomains([
            "Buchhaltung.local", "buchhaltung.local", "shop.test", "*.wp.local", "local", ".local",
            "a..local", "www.kunde.local.", " blog.local "
        ])
        XCTAssertEqual(result, ["blog.local", "buchhaltung.local", "www.kunde.local"])
    }

    func testDomainsToAnnounceRequiresLANAccessAndRunningServers() {
        let a = Project(name: "A", domains: ["a.local", "a.test"], documentRoot: "/tmp", phpVersion: "8.4")
        XCTAssertEqual(BonjourService.domainsToAnnounce(projects: [a], lanAccess: false, running: true, stopped: []), [])
        XCTAssertEqual(BonjourService.domainsToAnnounce(projects: [a], lanAccess: true, running: false, stopped: []), [])
        XCTAssertEqual(BonjourService.domainsToAnnounce(projects: [a], lanAccess: true, running: true, stopped: []),
                       ["a.local"])
    }

    func testDomainsToAnnounceSkipsDisabledAndStoppedProjects() {
        let a = Project(name: "A", domains: ["a.local"], documentRoot: "/tmp", phpVersion: "8.4")
        var b = Project(name: "B", domains: ["b.local"], documentRoot: "/tmp", phpVersion: "8.4")
        b.enabled = false
        let c = Project(name: "C", domains: ["c.local"], documentRoot: "/tmp", phpVersion: "8.4")
        XCTAssertEqual(BonjourService.domainsToAnnounce(projects: [a, b, c], lanAccess: true, running: true,
                                                        stopped: [c.id]), ["a.local"])
    }

    func testSelectAddressesSkipsLoopbackLinkLocalAndInactive() {
        let all = [
            InterfaceAddress(interface: "en0", ip: "192.168.1.20", isIPv6: false),
            InterfaceAddress(interface: "en0", ip: "192.168.1.20", isIPv6: false),
            InterfaceAddress(interface: "en0", ip: "169.254.3.4", isIPv6: false),
            InterfaceAddress(interface: "en0", ip: "fe80::1", isIPv6: true),
            InterfaceAddress(interface: "en0", ip: "2001:db8::5", isIPv6: true),
            InterfaceAddress(interface: "lo0", ip: "127.0.0.1", isIPv6: false, isLoopback: true),
            InterfaceAddress(interface: "lo0", ip: "::1", isIPv6: true),
            InterfaceAddress(interface: "en1", ip: "10.0.0.2", isIPv6: false, isUp: false),
            InterfaceAddress(interface: "utun0", ip: "10.8.0.2", isIPv6: false, supportsMulticast: false),
        ]
        XCTAssertEqual(BonjourService.selectAddresses(all).map(\.ip), ["192.168.1.20", "2001:db8::5"])
    }

    func testAddressBytes() {
        XCTAssertEqual(InterfaceAddress(interface: "en0", ip: "192.168.1.20", isIPv6: false).bytes, [192, 168, 1, 20])
        XCTAssertEqual(InterfaceAddress(interface: "en0", ip: "fe80::1%en0", isIPv6: true).bytes?.count, 16)
        XCTAssertNil(InterfaceAddress(interface: "en0", ip: "kaputt", isIPv6: false).bytes)
    }
}
