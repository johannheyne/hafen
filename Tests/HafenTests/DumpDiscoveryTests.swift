import XCTest
@testable import Hafen

/// Tests für das Auffinden von SQL-Dumps im Projektordner.
final class DumpDiscoveryTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dump-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    @discardableResult
    private func make(_ path: String, age: TimeInterval = 0) throws -> URL {
        let url = tmp.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    private func names(_ root: String) -> [String] {
        DumpDiscovery.candidates(documentRoot: tmp.appendingPathComponent(root).path).map(\.lastPathComponent)
    }

    func testFindsSQLAndGzipCaseInsensitive() throws {
        try make("site/a.sql", age: 30)
        try make("site/b.SQL.GZ", age: 20)
        try make("site/c.sql.gz", age: 10)
        XCTAssertEqual(Set(names("site")), ["a.sql", "b.SQL.GZ", "c.sql.gz"])
    }

    func testIgnoresOtherHiddenAndDirectories() throws {
        try make("site/a.txt")
        try make("site/.hidden.sql")
        try make("site/dump.zip")
        try make("site/sub/inner.sql")
        try make("site/folder.sql/inner.txt")
        XCTAssertEqual(names("site"), [])
    }

    func testParentLookupForWebFolders() throws {
        try make("proj/dump.sql", age: 10)
        try make("proj/public/own.sql", age: 20)
        XCTAssertEqual(names("proj/public"), ["dump.sql", "own.sql"])
        try make("proj2/dump.sql")
        try make("proj2/WWW/x.txt")
        XCTAssertEqual(names("proj2/WWW"), ["dump.sql"])
    }

    func testNoParentLookupForOtherNames() throws {
        try make("proj/dump.sql")
        try make("proj/app/own.sql")
        XCTAssertEqual(names("proj/app"), ["own.sql"])
    }

    func testFindsBackupsInHafenFolder() throws {
        try make("site/.hafen/site_db-2026-12-05-090703.sql", age: 10)
        try make("site/.hafen/project.json")
        try make("site/.hafen/.hidden.sql")
        try make("site/own.sql", age: 20)
        XCTAssertEqual(names("site"), ["site_db-2026-12-05-090703.sql", "own.sql"])
        // Über den übergeordneten Ordner eines Web-Ordners wird .hafen nicht gesucht.
        try make("proj/.hafen/parent.sql")
        try make("proj/public/.hafen/inner.sql")
        XCTAssertEqual(names("proj/public"), ["inner.sql"])
    }

    func testNewestFirst() throws {
        try make("site/old.sql", age: 300)
        try make("site/new.sql", age: 10)
        try make("site/mid.sql.gz", age: 100)
        XCTAssertEqual(names("site"), ["new.sql", "mid.sql.gz", "old.sql"])
    }

    func testMissingFolder() {
        XCTAssertEqual(names("gibtsnicht"), [])
        XCTAssertEqual(DumpDiscovery.candidates(documentRoot: ""), [])
    }
}
