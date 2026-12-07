import XCTest
@testable import Hafen

final class PHPServiceTests: XCTestCase {
    func testPortForVersion() {
        XCTAssertEqual(PHPService.port(for: "8.3"), 9083)
        XCTAssertEqual(PHPService.port(for: "7.4"), 9074)
        XCTAssertEqual(PHPService.port(for: "8.0"), 9080)
        // Nur Major.Minor ist vorgesehen, alles andere fällt auf 9000 zurück.
        XCTAssertEqual(PHPService.port(for: "8.3.14"), 9000)
        XCTAssertEqual(PHPService.port(for: "8"), 9000)
        XCTAssertEqual(PHPService.port(for: ""), 9000)
        XCTAssertEqual(PHPService.port(for: "x.y"), 9000)
    }

    func testPortsOfKnownVersionsAreUnique() {
        let ports = PHPService.fallbackVersions.map(PHPService.port(for:))
        XCTAssertEqual(Set(ports).count, ports.count)
    }

    func testSortVersionsNumericDescending() {
        XCTAssertEqual(PHPService.sortVersions(["7.4", "8.10", "8.2", "8.3", "5.6"]),
                       ["8.10", "8.3", "8.2", "7.4", "5.6"])
        XCTAssertEqual(PHPService.sortVersions(Set(["8.1", "8.0"])), ["8.1", "8.0"])
        XCTAssertEqual(PHPService.sortVersions([String]()), [])
    }

    func testFpmArguments() {
        let config = URL(fileURLWithPath: "/tmp/php 8.3/php-fpm.conf")
        XCTAssertEqual(PHPService.fpmArguments(config: config, xdebug: false),
                       ["-F", "-y", "/tmp/php 8.3/php-fpm.conf", "-d", "xdebug.mode=off"])
        XCTAssertEqual(PHPService.fpmArguments(config: config, xdebug: true), [
            "-F", "-y", "/tmp/php 8.3/php-fpm.conf",
            "-d", "xdebug.mode=debug",
            "-d", "xdebug.start_with_request=trigger",
            "-d", "xdebug.client_host=127.0.0.1",
            "-d", "xdebug.client_port=9003",
        ])
    }
}

final class UpdateServiceTests: XCTestCase {
    func testMajorMinor() {
        XCTAssertEqual(UpdateService.majorMinor("8.3.14"), "8.3")
        XCTAssertEqual(UpdateService.majorMinor("8.3"), "8.3")
        XCTAssertEqual(UpdateService.majorMinor("8"), "8")
        XCTAssertEqual(UpdateService.majorMinor("11.4.2.1"), "11.4")
        XCTAssertEqual(UpdateService.majorMinor(""), "")
    }

    func testIsNewer() {
        XCTAssertTrue(UpdateService.isNewer("8.3.10", than: "8.3.9"))
        XCTAssertTrue(UpdateService.isNewer("5.0.0", than: "4.17.1"))
        XCTAssertTrue(UpdateService.isNewer("9.0", than: "8.4.2"))
        XCTAssertFalse(UpdateService.isNewer("8.3.9", than: "8.3.10"))
        XCTAssertFalse(UpdateService.isNewer("8.3.14", than: "8.3.14"))
    }
}

final class BrewReceiptTests: XCTestCase {
    func testReceiptTap() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"source":{"tap":"homebrew/core","spec":"stable"}}"#.utf8).write(to: url)
        XCTAssertEqual(Brew.receiptTap(at: url), "homebrew/core")
        XCTAssertNil(Brew.receiptTap(at: url.appendingPathExtension("missing")))
    }

    func testStableVersionFromInfoJSON() {
        let json = #"Warning: x\n{"formulae":[{"name":"php","versions":{"stable":"8.6.0"}}]}"#.replacingOccurrences(of: "\\n", with: "\n")
        XCTAssertEqual(Brew.stableVersion(fromInfoJSON: json), "8.6.0")
        XCTAssertNil(Brew.stableVersion(fromInfoJSON: "nope"))
    }
}
