import XCTest
@testable import Hafen

/// Laden/Speichern der Projektliste – ausschließlich in einem frischen Temp-Verzeichnis
/// (über die URL-Varianten, nie über `Paths`).
final class ProjectStoreTests: XCTestCase {
    private var dir: URL!
    private var file: URL { dir.appendingPathComponent("projects.json") }
    private var backup: URL { dir.appendingPathComponent("projects.json.bak") }
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("HafenTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir { try? fm.removeItem(at: dir) }
        // Die URL-Varianten dürfen den globalen Zustand nie verändern.
        XCTAssertFalse(ProjectStore.savingBlocked)
    }

    private func sample(_ name: String) -> Project {
        Project(name: name, domains: ["\(name.lowercased()).test"], documentRoot: "/srv/\(name)", phpVersion: "8.3",
                database: DatabaseInfo(name: name, user: name, password: "pw"))
    }

    private func permissions(_ url: URL) throws -> Int {
        try XCTUnwrap(fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    private func brokenFiles() throws -> [URL] {
        try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("projects.broken-") && $0.pathExtension == "json" }
    }

    func testMissingFileReturnsEmptyList() {
        let r = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: dir)
        XCTAssertEqual(r.projects, [])
        XCTAssertNil(r.problem)
        XCTAssertFalse(r.blocksSaving)
    }

    func testSaveAndLoadRoundTripWithPermissions() throws {
        let projects = [sample("A"), sample("B")]
        try ProjectStore.save(projects, to: file, backup: backup)
        XCTAssertFalse(fm.fileExists(atPath: backup.path), "beim ersten Speichern gibt es keinen alten Stand")
        XCTAssertEqual(try permissions(file), 0o600)

        let r = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: dir)
        XCTAssertEqual(r.projects, projects)
        XCTAssertNil(r.problem)
    }

    func testLoadingRestrictsPermissions() throws {
        try ProjectStore.save([sample("A")], to: file, backup: backup)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        _ = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: dir)
        XCTAssertEqual(try permissions(file), 0o600)
    }

    func testSaveKeepsPreviousStateAsBackup() throws {
        try ProjectStore.save([sample("Alt")], to: file, backup: backup)
        let oldData = try Data(contentsOf: file)
        try ProjectStore.save([sample("Neu"), sample("Zwei")], to: file, backup: backup)

        XCTAssertEqual(try Data(contentsOf: backup), oldData)
        XCTAssertEqual(try permissions(file), 0o600)
        XCTAssertEqual(try permissions(backup), 0o600)
        let current = try JSONDecoder().decode([Project].self, from: Data(contentsOf: file))
        XCTAssertEqual(current.map(\.name), ["Neu", "Zwei"])
    }

    func testBrokenFileIsMovedAsideAndBackupLoaded() throws {
        try ProjectStore.save([sample("Gesichert")], to: file, backup: backup)
        try ProjectStore.save([sample("Aktuell")], to: file, backup: backup) // .bak = „Gesichert“
        let garbage = Data("{ kaputt".utf8)
        try garbage.write(to: file)

        let r = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: dir)
        XCTAssertEqual(r.projects.map(\.name), ["Gesichert"])
        XCTAssertFalse(r.blocksSaving)
        let problem = try XCTUnwrap(r.problem)
        XCTAssertTrue(problem.contains("could not be read"), problem)
        XCTAssertTrue(problem.contains("saved as"), problem)
        XCTAssertTrue(problem.contains("(1 projects) was loaded"), problem)

        XCTAssertFalse(fm.fileExists(atPath: file.path), "kaputte Datei wurde beiseitegelegt")
        let broken = try brokenFiles()
        XCTAssertEqual(broken.count, 1)
        XCTAssertEqual(try Data(contentsOf: broken[0]), garbage)
        XCTAssertTrue(problem.contains(broken[0].lastPathComponent), problem)
    }

    func testBrokenFileWithoutBackupReturnsEmptyListAndProblem() throws {
        try Data("nicht json".utf8).write(to: file)
        let r = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: dir)
        XCTAssertEqual(r.projects, [])
        XCTAssertFalse(r.blocksSaving)
        let problem = try XCTUnwrap(r.problem)
        XCTAssertTrue(problem.contains("could not be read"), problem)
        XCTAssertFalse(problem.contains("was loaded"), problem)
        XCTAssertEqual(try brokenFiles().count, 1)
    }

    func testBrokenFileThatCannotBeMovedBlocksSaving() throws {
        try Data("nicht json".utf8).write(to: file)
        let missingDir = dir.appendingPathComponent("gibt-es-nicht", isDirectory: true)
        let r = ProjectStore.loadProjects(file: file, backup: backup, brokenDirectory: missingDir)
        XCTAssertEqual(r.projects, [])
        XCTAssertTrue(r.blocksSaving)
        XCTAssertTrue(try XCTUnwrap(r.problem).contains("will not be saved"))
        XCTAssertTrue(fm.fileExists(atPath: file.path), "Datei bleibt unverändert liegen")
        // Der globale Zustand wird nur von `loadProjects()` (ohne Argumente) gesetzt – siehe tearDown.
    }
}
