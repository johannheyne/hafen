import XCTest
@testable import Hafen

/// Gemerkte Auswahl im Hauptfenster (Projekt oder Übersicht).
final class SidebarSelectionTests: XCTestCase {
    private func sample(_ name: String) -> Project {
        Project(name: name, domains: ["\(name.lowercased()).test"], documentRoot: "/srv/\(name)", phpVersion: "8.3")
    }

    func testRestoresExistingProject() {
        let projects = [sample("A"), sample("B")]
        let stored = SidebarItem.storedValue(projects[1].id)
        XCTAssertEqual(SidebarItem.restoredSelection(stored, in: projects), projects[1].id)
    }

    func testMissingProjectFallsBackToOverview() {
        let stored = SidebarItem.storedValue(UUID())
        XCTAssertNil(SidebarItem.restoredSelection(stored, in: [sample("A")]))
    }

    func testOverviewIsRemembered() {
        XCTAssertEqual(SidebarItem.storedValue(nil), "")
        XCTAssertNil(SidebarItem.restoredSelection("", in: [sample("A")]))
        XCTAssertNil(SidebarItem.restoredSelection("kein-uuid", in: [sample("A")]))
    }
}
