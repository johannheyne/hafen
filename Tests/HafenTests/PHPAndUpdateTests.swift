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

@MainActor
final class UpdateScheduleTests: XCTestCase {
    private func calendar(_ zone: String = "Europe/Berlin") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, cal: Calendar? = nil) -> Date {
        let c = cal ?? calendar()
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func due(now: Date, last: Date? = nil, minute: Int = 720, notBefore: Date? = nil,
                     failed: Date? = nil, cal: Calendar? = nil) -> Bool {
        Engine.isUpdateCheckDue(now: now, lastCheck: last, minute: minute, notBefore: notBefore,
                                lastFailedAttempt: failed, calendar: cal ?? calendar())
    }

    func testBeforeSlotTodayYesterdayCheckedIsNotDue() {
        XCTAssertFalse(due(now: date(2026, 3, 10, 11, 59), last: date(2026, 3, 9, 12, 5)))
    }

    func testAfterSlotTodayNotYetCheckedIsDue() {
        XCTAssertTrue(due(now: date(2026, 3, 10, 12, 0), last: date(2026, 3, 9, 12, 5)))
        XCTAssertTrue(due(now: date(2026, 3, 10, 15), last: date(2026, 3, 9, 12, 5)))
    }

    func testAlreadyCheckedTodayIsNotDue() {
        XCTAssertFalse(due(now: date(2026, 3, 10, 15), last: date(2026, 3, 10, 12, 30)))
        XCTAssertFalse(due(now: date(2026, 3, 10, 15), last: date(2026, 3, 10, 12, 0)))
    }

    func testNilLastCheckIsDue() {
        XCTAssertTrue(due(now: date(2026, 3, 10, 8)))   // Termin von gestern
    }

    func testFutureLastCheckCountsAsNoCheck() {
        XCTAssertTrue(due(now: date(2026, 3, 10, 15), last: date(2026, 3, 20, 9)))
    }

    func testMissedSlotYesterdayIsMadeUp() {
        // Heute vor dem Termin, gestern nach dem Termin nicht geprüft.
        XCTAssertTrue(due(now: date(2026, 3, 10, 9), last: date(2026, 3, 9, 11, 0)))
        XCTAssertFalse(due(now: date(2026, 3, 10, 9), last: date(2026, 3, 9, 13, 0)))
    }

    func testNotBefore() {
        let now = date(2026, 3, 10, 15)
        // Einstellung nach dem Termin geändert: kein sofortiger Check.
        XCTAssertFalse(due(now: now, last: nil, notBefore: date(2026, 3, 10, 14)))
        // Änderung vor dem Termin: normaler Check.
        XCTAssertTrue(due(now: now, last: nil, notBefore: date(2026, 3, 10, 11)))
        // Am nächsten Tag zum Termin wieder fällig.
        XCTAssertTrue(due(now: date(2026, 3, 11, 12), last: date(2026, 3, 10, 13), notBefore: date(2026, 3, 10, 14)))
    }

    func testFailedAttemptBackoff() {
        let now = date(2026, 3, 10, 15)
        XCTAssertFalse(due(now: now, failed: now.addingTimeInterval(-59 * 60)))
        XCTAssertTrue(due(now: now, failed: now.addingTimeInterval(-60 * 60)))
        XCTAssertTrue(due(now: now, failed: now.addingTimeInterval(-3 * 3600)))
    }

    func testDSTChangeDays() {
        let cal = calendar()
        // 29.03.2026: Umstellung auf Sommerzeit (02:00 → 03:00), der Tag hat 23 Stunden.
        let slot = Engine.lastScheduledUpdateCheck(now: date(2026, 3, 29, 13), minute: 720, calendar: cal)
        XCTAssertEqual(slot, date(2026, 3, 29, 12))
        XCTAssertFalse(due(now: date(2026, 3, 29, 13), last: date(2026, 3, 29, 12, 1)))
        XCTAssertTrue(due(now: date(2026, 3, 29, 12, 0), last: date(2026, 3, 28, 12, 1)))
        // Vor dem Termin am Umstellungstag zählt der Termin des Vortags.
        XCTAssertEqual(Engine.lastScheduledUpdateCheck(now: date(2026, 3, 29, 9), minute: 720, calendar: cal),
                       date(2026, 3, 28, 12))
        // 25.10.2026: Rückstellung, Tag hat 25 Stunden.
        XCTAssertEqual(Engine.lastScheduledUpdateCheck(now: date(2026, 10, 25, 13), minute: 720, calendar: cal),
                       date(2026, 10, 25, 12))
        XCTAssertEqual(Engine.lastScheduledUpdateCheck(now: date(2026, 10, 25, 9), minute: 720, calendar: cal),
                       date(2026, 10, 24, 12))
        // Termin in der Nacht der Umstellung (02:30 existiert am 29.03. nicht) liefert dennoch einen Termin.
        XCTAssertNotNil(Engine.lastScheduledUpdateCheck(now: date(2026, 3, 29, 12), minute: 150, calendar: cal))
    }

    func testInvalidMinuteFallsBackToDefault() {
        XCTAssertEqual(Engine.lastScheduledUpdateCheck(now: date(2026, 3, 10, 15), minute: 5000, calendar: calendar()),
                       date(2026, 3, 10, 12))
    }

    func testSettingsDefaultMissingInvalidRoundTrip() throws {
        XCTAssertEqual(AppSettings().updateCheckMinute, 720)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).updateCheckMinute, 720)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"updateCheckMinute":1440}"#.utf8)).updateCheckMinute, 720)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"updateCheckMinute":-1}"#.utf8)).updateCheckMinute, 720)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"updateCheckMinute":0}"#.utf8)).updateCheckMinute, 0)
        var s = AppSettings()
        s.updateCheckMinute = 1439
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).updateCheckMinute, 1439)
    }

    func testMinuteDateConversion() {
        let cal = calendar()
        let d = SetupView.date(forMinute: 495, calendar: cal, now: date(2026, 3, 10, 22))
        XCTAssertEqual(d, date(2026, 3, 10, 8, 15))
        XCTAssertEqual(SetupView.minute(of: d, calendar: cal), 495)
    }
}
