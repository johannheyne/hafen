import XCTest
@testable import Hafen

/// Tests für das Parsen von `socketfilterfw --listapps` und den Freigabe-Befehl.
final class FirewallServiceTests: XCTestCase {
    private let sample = """
    Total number of apps = 3

    1 : /Applications/Xcode.app/Contents/Python.app 
                                    (Allow incoming connections)
    2 : /usr/local/Cellar/caddy/2.11.8/bin/caddy 
                                    (Block incoming connections)
    3 : /usr/local/Cellar/caddy/2.11.9/bin/caddy 
                                    (Allow incoming connections)

    """

    func testParsesEntries() {
        let e = FirewallService.parseListApps(sample)
        XCTAssertEqual(e.count, 3)
        XCTAssertEqual(e[0], .init(path: "/Applications/Xcode.app/Contents/Python.app", allowsIncoming: true))
        XCTAssertFalse(e[1].allowsIncoming)
    }

    func testIsAllowedChecksStateAndPath() {
        let e = FirewallService.parseListApps(sample)
        XCTAssertTrue(FirewallService.isAllowed("/usr/local/Cellar/caddy/2.11.9/bin/caddy", in: e))
        XCTAssertFalse(FirewallService.isAllowed("/usr/local/Cellar/caddy/2.11.8/bin/caddy", in: e))
        XCTAssertFalse(FirewallService.isAllowed("/usr/local/Cellar/caddy/2.12.0/bin/caddy", in: e))
    }

    func testEmptyAndGarbageInput() {
        XCTAssertTrue(FirewallService.parseListApps("").isEmpty)
        XCTAssertTrue(FirewallService.parseListApps("(Allow incoming connections)\nfoo : bar\n").isEmpty)
    }

    func testPathWithSpaces() {
        let e = FirewallService.parseListApps("1 : /Users/a b/Application Support/x \n (Allow incoming connections)\n")
        XCTAssertEqual(e.first?.path, "/Users/a b/Application Support/x")
    }

    func testStaleCaddyPaths() {
        let e = FirewallService.parseListApps(sample)
        XCTAssertEqual(FirewallService.staleCaddyPaths(in: e, current: "/usr/local/Cellar/caddy/2.11.9/bin/caddy"),
                       ["/usr/local/Cellar/caddy/2.11.8/bin/caddy"])
    }

    func testAllowCommand() {
        let c = FirewallService.allowCommand(path: "/c/it's/caddy", removing: ["/old"])
        let fw = "'/usr/libexec/ApplicationFirewall/socketfilterfw'"
        XCTAssertEqual(c, "\(fw) --remove '/old' >/dev/null 2>&1; \(fw) --add '/c/it'\\''s/caddy'; \(fw) --unblockapp '/c/it'\\''s/caddy'")
    }

    func testAllowCommandReplacesExistingEntry() {
        let c = FirewallService.allowCommand(path: "/c/caddy", replacing: true)
        let fw = "'/usr/libexec/ApplicationFirewall/socketfilterfw'"
        XCTAssertEqual(c, "\(fw) --remove '/c/caddy' >/dev/null 2>&1; \(fw) --add '/c/caddy'; \(fw) --unblockapp '/c/caddy'")
    }

    func testUnsignedCaddyNeedsAllowingEvenWhenListed() {
        let entries = [FirewallService.Entry(path: "/c/caddy", allowsIncoming: true)]
        XCTAssertFalse(FirewallService.Status(enabled: true, caddyPath: "/c/caddy", entries: entries).needsAllowing)
        XCTAssertTrue(FirewallService.Status(enabled: true, caddyPath: "/c/caddy", entries: entries, caddySigned: false).needsAllowing)
        XCTAssertFalse(FirewallService.Status(enabled: false, caddyPath: "/c/caddy", entries: [], caddySigned: false).needsAllowing)
    }
}
