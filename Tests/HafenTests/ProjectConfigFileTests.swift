import XCTest
@testable import Hafen

/// Tests für die Einstellungsdatei im Projektordner (`.hafen/project.json`).
final class ProjectConfigFileTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func sample(root: String = "/tmp/kunde") -> Project {
        var php = PHPSettings()
        php.memoryLimit = "1G"
        php.maxInputVars = 3000
        php.displayErrors = false
        return Project(name: "Kunde", domains: ["kunde.test", "www.kunde.test"], documentRoot: root, phpVersion: "8.3",
                       https: false, enabled: false,
                       database: DatabaseInfo(name: "kunde", user: "kunde", password: "geheim"),
                       group: "Kunden/Agentur", php: php, startWithAll: false, rewriteMode: .multisiteSubdomain,
                       multisiteDomains: ["a.kunde.test"], backend: .apache)
    }

    func testRoundTripKeepsAllSettingsButIdAndFolder() throws {
        let project = sample()
        let decoded = try ProjectConfigFile.decode(ProjectConfigFile.encode(project))
        XCTAssertEqual(decoded, ProjectConfigFile(project: project))
        XCTAssertEqual(decoded.version, ProjectConfigFile.currentVersion)
        var restored = decoded.project(documentRoot: project.documentRoot)
        XCTAssertNotEqual(restored.id, project.id)
        restored.id = project.id
        XCTAssertEqual(restored, project)
    }

    func testOutputIsStableSortedAndWithoutIdOrFolder() throws {
        let project = sample()
        let data = try ProjectConfigFile.encode(project)
        var other = project
        other.id = UUID()
        other.documentRoot = "/anderswo"
        XCTAssertEqual(try ProjectConfigFile.encode(other), data)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"hafenConfigVersion\" : 1"))
        XCTAssertFalse(text.contains("\"id\""))
        XCTAssertFalse(text.contains("documentRoot"))
        XCTAssertFalse(text.contains("/tmp/kunde"))
        XCTAssertTrue(text.contains("\"group\" : \"Kunden/Agentur\""), "Schrägstriche nicht maskiert")
        XCTAssertTrue(text.hasSuffix("}\n"))
        // Schlüssel sortiert
        let keys = text.split(separator: "\n").filter { $0.hasPrefix("  \"") }.map { $0.split(separator: "\"")[1] }
        XCTAssertEqual(keys, keys.sorted())
    }

    func testTolerantDecoding() throws {
        let json = #"""
        {"name": "Alt", "domains": ["alt.test"], "php": {"memoryLimit": "2G"}, "https": "ja",
         "backend": "nginx", "rewriteMode": "zukunft", "group": " Kunden / A ", "zukunftsfeld": 42}
        """#
        let c = try ProjectConfigFile.decode(Data(json.utf8))
        XCTAssertEqual(c.name, "Alt")
        XCTAssertEqual(c.domains, ["alt.test"])
        XCTAssertEqual(c.php.memoryLimit, "2G")
        XCTAssertEqual(c.php.uploadMaxSize, PHPSettings().uploadMaxSize)
        XCTAssertTrue(c.https, "falscher Typ → Standardwert")
        XCTAssertEqual(c.backend, .caddy)
        XCTAssertEqual(c.rewriteMode, .automatic)
        XCTAssertEqual(c.group, "Kunden/A")
        XCTAssertEqual(c.version, ProjectConfigFile.currentVersion)
        XCTAssertNil(c.database)
        XCTAssertNil(c.startWithAll)
        XCTAssertTrue(c.enabled)
        XCTAssertEqual(c.phpVersion, "")

        let empty = try ProjectConfigFile.decode(Data("{}".utf8))
        XCTAssertEqual(empty, ProjectConfigFile())
        XCTAssertThrowsError(try ProjectConfigFile.decode(Data("[1]".utf8)))
    }

    func testWriteOnlyWhenChangedAndLoad() throws {
        let root = tmp.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var project = sample(root: root.path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .written)
        let url = ProjectConfigFile.fileURL(documentRoot: root.path)
        XCTAssertEqual(url.path, root.appendingPathComponent(".hafen/project.json").path)
        XCTAssertEqual(ProjectConfigFile.load(documentRoot: root.path), ProjectConfigFile(project: project))

        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .unchanged)
        let mtime = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        XCTAssertEqual(mtime, old)

        project.name = "Neu"
        XCTAssertEqual(try ProjectConfigFile.write(project), .written)
        XCTAssertEqual(ProjectConfigFile.load(documentRoot: root.path)?.name, "Neu")
    }

    func testWriteCreatesHtaccessGuard() throws {
        let root = tmp.appendingPathComponent("guard")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertEqual(try ProjectConfigFile.write(sample(root: root.path)), .written)
        let guardURL = root.appendingPathComponent(".hafen/.htaccess")
        let text = try String(contentsOf: guardURL, encoding: .utf8)
        XCTAssertTrue(text.contains("Require all denied"))
        XCTAssertTrue(text.contains("Deny from all"))
    }

    func testUnchangedStillEnsuresGuardAndDoesNotRewriteIt() throws {
        let root = tmp.appendingPathComponent("guard2")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let project = sample(root: root.path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .written)
        let guardURL = root.appendingPathComponent(".hafen/.htaccess")
        try FileManager.default.removeItem(at: guardURL)
        // Bestehendes Projekt ohne Schutzdatei: unverändert gemeldet, Schutz trotzdem angelegt.
        XCTAssertEqual(try ProjectConfigFile.write(project), .unchanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: guardURL.path))

        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: guardURL.path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .unchanged)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: guardURL.path)[.modificationDate] as? Date, old)

        // Abweichender Inhalt wird korrigiert.
        try Data("x".utf8).write(to: guardURL)
        try ProjectConfigFile.ensureFolder(documentRoot: root.path)
        XCTAssertEqual(try String(contentsOf: guardURL, encoding: .utf8), ProjectConfigFile.guardFileContent)
    }

    func testDisabledWritesNothingIntoDocumentRoot() throws {
        let root = tmp.appendingPathComponent("aus")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertEqual(try ProjectConfigFile.write(sample(root: root.path), enabled: false), .disabled)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        XCTAssertTrue(AppSettings().useHafenFolder)
    }

    func testDisabledLeavesExistingFolderUntouchedAndReadable() throws {
        let root = tmp.appendingPathComponent("aus2")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var project = sample(root: root.path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .written)
        let url = ProjectConfigFile.fileURL(documentRoot: root.path)
        let before = try Data(contentsOf: url)
        project.name = "Anders"
        XCTAssertEqual(try ProjectConfigFile.write(project, enabled: false), .disabled)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertNotNil(ProjectConfigFile.load(documentRoot: root.path))
    }

    func testFolderWithGuardFileCountsAsEmpty() throws {
        let root = tmp.appendingPathComponent("leer2")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ProjectConfigFile.ensureFolder(documentRoot: root.path)
        XCTAssertTrue(WPressImport.isFolderEmpty(root))
    }

    func testMissingFolderIsSkipped() throws {
        let project = sample(root: tmp.appendingPathComponent("gibtsnicht").path)
        XCTAssertEqual(try ProjectConfigFile.write(project), .noFolder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("gibtsnicht").path))
        XCTAssertNil(ProjectConfigFile.load(documentRoot: tmp.appendingPathComponent("gibtsnicht").path))
        XCTAssertNil(ProjectConfigFile.load(documentRoot: ""))
    }

    func testFolderWithOnlyHafenFolderCountsAsEmpty() throws {
        let root = tmp.appendingPathComponent("leer")
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".hafen"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent(".DS_Store"))
        XCTAssertTrue(WPressImport.isFolderEmpty(root))
        try Data().write(to: root.appendingPathComponent("index.php"))
        XCTAssertFalse(WPressImport.isFolderEmpty(root))
    }
}
