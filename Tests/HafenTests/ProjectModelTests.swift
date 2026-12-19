import XCTest
@testable import Hafen

/// Tests für ProjectRules, PHPSettings sowie das tolerante Decoding von Project und AppSettings.
final class ProjectRulesTests: XCTestCase {
    func testParseDomainsSplitsLowercasesAndDeduplicates() {
        XCTAssertEqual(ProjectRules.parseDomains("Kunde.test, www.kunde.test;kunde.test  foo.test\n\tBAR.test,,"),
                       ["kunde.test", "www.kunde.test", "foo.test", "bar.test"])
        XCTAssertEqual(ProjectRules.parseDomains(" , ; "), [])
    }

    func testIsValidDomain() {
        XCTAssertTrue(ProjectRules.isValidDomain("kunde.test"))
        XCTAssertTrue(ProjectRules.isValidDomain("www.kunde-2.test"))
        XCTAssertTrue(ProjectRules.isValidDomain("a.b"))
        XCTAssertFalse(ProjectRules.isValidDomain("localhost"))
        XCTAssertFalse(ProjectRules.isValidDomain("kunde"), "ohne Punkt")
        XCTAssertFalse(ProjectRules.isValidDomain("Kunde.test"), "Großbuchstaben (parseDomains wandelt vorher um)")
        XCTAssertFalse(ProjectRules.isValidDomain("mein_projekt.test"))
        XCTAssertFalse(ProjectRules.isValidDomain("-kunde.test"))
        XCTAssertFalse(ProjectRules.isValidDomain("kunde-.test"))
        XCTAssertFalse(ProjectRules.isValidDomain("kunde..test"))
        XCTAssertFalse(ProjectRules.isValidDomain(""))
        XCTAssertFalse(ProjectRules.isValidDomain("http://kunde.test"))
        let long = String(repeating: "a", count: 250) + ".test" // 255 Zeichen
        XCTAssertFalse(ProjectRules.isValidDomain(long))
    }

    func testIdentifier() {
        XCTAssertEqual(ProjectRules.identifier(from: "Mein Projekt!", maxLength: 64), "mein_projekt")
        XCTAssertEqual(ProjectRules.identifier(from: "  a -- b  ", maxLength: 64), "a_b")
        XCTAssertEqual(ProjectRules.identifier(from: "2024 Relaunch", maxLength: 64), "p_2024_relaunch")
        XCTAssertEqual(ProjectRules.identifier(from: "Müller & Söhne", maxLength: 64), "m_ller_s_hne")
        XCTAssertEqual(ProjectRules.identifier(from: "äöü", maxLength: 64), "projekt")
        XCTAssertEqual(ProjectRules.identifier(from: "", maxLength: 64), "projekt")
        XCTAssertEqual(ProjectRules.identifier(from: "abcdefghij", maxLength: 5), "abcde")
        XCTAssertEqual(ProjectRules.identifier(from: "123456", maxLength: 4), "p_12")
    }

    func testIdentifierContainsOnlyAllowedCharacters() {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
        for text in ["Ünïcødé ☕️ Test", "a\tb\nc", "DROP TABLE x;", "日本語"] {
            let id = ProjectRules.identifier(from: text, maxLength: 16)
            XCTAssertFalse(id.isEmpty)
            XCTAssertLessThanOrEqual(id.count, 16)
            XCTAssertTrue(id.allSatisfy(allowed.contains), id)
            XCTAssertFalse(id.first!.isNumber, id)
        }
    }

    func testNormalizedGroup() {
        XCTAssertNil(ProjectRules.normalizedGroup(nil, existing: ["Kunden"]))
        XCTAssertNil(ProjectRules.normalizedGroup("  \n", existing: []))
        XCTAssertEqual(ProjectRules.normalizedGroup("  Kunden ", existing: []), "Kunden")
        XCTAssertEqual(ProjectRules.normalizedGroup("kunden", existing: ["Privat", "Kunden"]), "Kunden")
        XCTAssertEqual(ProjectRules.normalizedGroup("Neu", existing: ["Kunden"]), "Neu")
        // Pfade: je Ebene case-insensitive zusammenführen
        XCTAssertEqual(ProjectRules.normalizedGroup("kunden/neu", existing: ["Kunden"]), "Kunden/neu")
        XCTAssertEqual(ProjectRules.normalizedGroup("kunden/agentur", existing: ["Kunden/Agentur"]), "Kunden/Agentur")
        XCTAssertEqual(ProjectRules.normalizedGroup(" a / b //c ", existing: []), "a/b/c")
        XCTAssertEqual(ProjectRules.normalizedGroup("///", existing: []), nil)
        // Gleicher Name auf anderer Ebene ist kein Treffer
        XCTAssertEqual(ProjectRules.normalizedGroup("agentur", existing: ["Kunden/Agentur"]), "agentur")
        XCTAssertEqual(ProjectRules.normalizedGroup("privat/agentur", existing: ["Kunden/Agentur", "Privat"]), "Privat/agentur")
    }

    func testGroupComponentsNameParentDepth() {
        XCTAssertEqual(ProjectRules.groupComponents("A//B"), ["A", "B"])
        XCTAssertEqual(ProjectRules.groupComponents(" A / B "), ["A", "B"])
        XCTAssertEqual(ProjectRules.groupComponents("/ /"), [])
        XCTAssertEqual(ProjectRules.groupComponents(""), [])
        XCTAssertEqual(ProjectRules.groupName("Kunden/Agentur"), "Agentur")
        XCTAssertEqual(ProjectRules.groupName("Kunden"), "Kunden")
        XCTAssertEqual(ProjectRules.groupName("A//B"), "B")
        XCTAssertNil(ProjectRules.parentGroup("Kunden"))
        XCTAssertEqual(ProjectRules.parentGroup("Kunden/Agentur"), "Kunden")
        XCTAssertEqual(ProjectRules.parentGroup("A/B/C"), "A/B")
        XCTAssertEqual(ProjectRules.parentGroup("A//B"), "A")
        XCTAssertEqual(ProjectRules.groupDepth("A"), 0)
        XCTAssertEqual(ProjectRules.groupDepth("A/B/C"), 2)
        XCTAssertEqual(ProjectRules.groupDepth(""), 0)
    }

    func testGroupPathWithAncestorsAndDisplayName() {
        XCTAssertEqual(ProjectRules.groupPathWithAncestors("A/B/C"), ["A", "A/B", "A/B/C"])
        XCTAssertEqual(ProjectRules.groupPathWithAncestors("A"), ["A"])
        XCTAssertEqual(ProjectRules.groupPathWithAncestors("A//B"), ["A", "A/B"])
        XCTAssertEqual(ProjectRules.groupPathWithAncestors(""), [])
        XCTAssertEqual(ProjectRules.groupDisplayName("Kunden/Agentur"), "Kunden › Agentur")
        XCTAssertEqual(ProjectRules.groupDisplayName("Kunden"), "Kunden")
    }

    func testIsGroupInside() {
        XCTAssertTrue(ProjectRules.isGroup("Kunden", inside: "Kunden"))
        XCTAssertTrue(ProjectRules.isGroup("Kunden/Agentur", inside: "Kunden"))
        XCTAssertTrue(ProjectRules.isGroup("Kunden/Agentur/X", inside: "Kunden/Agentur"))
        XCTAssertFalse(ProjectRules.isGroup("Kunden2", inside: "Kunden"))
        XCTAssertFalse(ProjectRules.isGroup("Kunden2/Agentur", inside: "Kunden"))
        XCTAssertFalse(ProjectRules.isGroup("Kunden", inside: "Kunden/Agentur"))
        XCTAssertFalse(ProjectRules.isGroup(nil, inside: "Kunden"))
    }

    func testAllGroupsTreeOrder() {
        XCTAssertEqual(ProjectRules.allGroups([]), [])
        XCTAssertEqual(ProjectRules.allGroups([nil, nil]), [])
        // Übergeordnete Ordner werden ergänzt, jeder Ordner steht vor seinen Unterordnern
        XCTAssertEqual(
            ProjectRules.allGroups(["Kunden/Agentur/Web", "Archiv", nil, "Kunden/Privat", "Kunden/Agentur", "Archiv"]),
            ["Archiv", "Kunden", "Kunden/Agentur", "Kunden/Agentur/Web", "Kunden/Privat"]
        )
        // Unterordner eines Ordners stehen nicht zwischen anderen Ordnern der obersten Ebene
        XCTAssertEqual(
            ProjectRules.allGroups(["Kunden2", "Kunden/B", "Kunden"]),
            ["Kunden", "Kunden/B", "Kunden2"]
        )
    }

    func testAllGroupsWithOrder() {
        let groups: [String?] = ["Kunden/Agentur/Web", "Archiv", nil, "Kunden/Privat", "Kunden/Agentur", "Zeta"]
        // Leere Reihenfolge = alphabetisch
        XCTAssertEqual(ProjectRules.allGroups(groups, order: []), ProjectRules.allGroups(groups))
        // Geschwister nach ihrer Position, Unterordner bleiben direkt unter ihrem Ordner
        XCTAssertEqual(
            ProjectRules.allGroups(groups, order: ["Zeta", "Kunden", "Kunden/Privat", "Archiv"]),
            ["Zeta", "Kunden", "Kunden/Privat", "Kunden/Agentur", "Kunden/Agentur/Web", "Archiv"]
        )
        // Nicht aufgeführte Ordner alphabetisch hinter den aufgeführten; unbekannte Einträge werden ignoriert
        XCTAssertEqual(
            ProjectRules.allGroups(groups, order: ["Gibt/Es/Nicht", "Kunden", "Weg"]),
            ["Kunden", "Kunden/Agentur", "Kunden/Agentur/Web", "Kunden/Privat", "Archiv", "Zeta"]
        )
        // Doppelte Einträge: der erste zählt
        XCTAssertEqual(ProjectRules.allGroups(["A", "B"], order: ["B", "A", "B"]), ["B", "A"])
    }

    func testReorderedGroups() {
        let ordered = ["Archiv", "Kunden", "Kunden/Agentur", "Kunden/Privat", "Zeta"]
        let projects: [String?] = ordered
        // Davor / danach einordnen
        let up = ProjectRules.reorderedGroups(ordered, moving: "Zeta", relativeTo: "Archiv", after: false)
        XCTAssertEqual(ProjectRules.allGroups(projects, order: up), ["Zeta", "Archiv", "Kunden", "Kunden/Agentur", "Kunden/Privat"])
        let down = ProjectRules.reorderedGroups(ordered, moving: "Archiv", relativeTo: "Kunden", after: true)
        XCTAssertEqual(ProjectRules.allGroups(projects, order: down), ["Kunden", "Kunden/Agentur", "Kunden/Privat", "Archiv", "Zeta"])
        // Unterordner
        let sub = ProjectRules.reorderedGroups(ordered, moving: "Kunden/Privat", relativeTo: "Kunden/Agentur", after: false)
        XCTAssertEqual(ProjectRules.allGroups(projects, order: sub), ["Archiv", "Kunden", "Kunden/Privat", "Kunden/Agentur", "Zeta"])
        // Verschiedene Ebenen, sich selbst oder Unbekanntes: unverändert
        XCTAssertEqual(ProjectRules.reorderedGroups(ordered, moving: "Kunden/Privat", relativeTo: "Archiv", after: true), ordered)
        XCTAssertEqual(ProjectRules.reorderedGroups(ordered, moving: "Archiv", relativeTo: "Archiv", after: true), ordered)
        XCTAssertEqual(ProjectRules.reorderedGroups(ordered, moving: "X", relativeTo: "Archiv", after: true), ordered)
    }

    func testSiblingGroup() {
        let ordered = ["Archiv", "Kunden", "Kunden/Agentur", "Kunden/Privat", "Zeta"]
        XCTAssertNil(ProjectRules.siblingGroup(of: "Archiv", offset: -1, in: ordered))
        XCTAssertEqual(ProjectRules.siblingGroup(of: "Archiv", offset: 1, in: ordered), "Kunden")
        XCTAssertEqual(ProjectRules.siblingGroup(of: "Kunden", offset: 1, in: ordered), "Zeta")      // Unterordner übersprungen
        XCTAssertNil(ProjectRules.siblingGroup(of: "Zeta", offset: 1, in: ordered))
        XCTAssertEqual(ProjectRules.siblingGroup(of: "Kunden/Privat", offset: -1, in: ordered), "Kunden/Agentur")
        XCTAssertNil(ProjectRules.siblingGroup(of: "Kunden/Privat", offset: 1, in: ordered))
        XCTAssertNil(ProjectRules.siblingGroup(of: "Fehlt", offset: 1, in: ordered))
    }

    func testRekeyedGroupOrder() {
        let order = ["Zeta", "Kunden", "Kunden/Privat", "Kunden/Agentur", "Archiv"]
        // Umbenennen: Platz bleibt, Unterordner wandern mit
        XCTAssertEqual(ProjectRules.rekeyedGroupOrder(order) { ProjectRules.relocatedGroup($0, from: "Kunden", to: "Firmen") },
                       ["Zeta", "Firmen", "Firmen/Privat", "Firmen/Agentur", "Archiv"])
        // Auflösen: Inhalt rückt an die Stelle des Ordners
        XCTAssertEqual(ProjectRules.rekeyedGroupOrder(order) { $0 == "Kunden" ? nil : ProjectRules.groupAfterDissolving($0, "Kunden") },
                       ["Zeta", "Privat", "Agentur", "Archiv"])
        // Zusammenführen: der unveränderte Eintrag am Ziel behält seinen Platz
        XCTAssertEqual(ProjectRules.rekeyedGroupOrder(["Kunden/Archiv", "Zeta", "Archiv"]) {
                           ProjectRules.relocatedGroup($0, from: "Kunden/Archiv", to: "Archiv") },
                       ["Zeta", "Archiv"])
    }

    func testRelocatedGroup() {
        // Umbenennen: Kunden → Firmen, Unterordner wandern mit
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden", from: "Kunden", to: "Firmen"), "Firmen")
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden/Agentur", from: "Kunden", to: "Firmen"), "Firmen/Agentur")
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden/A/B", from: "Kunden", to: "Firmen"), "Firmen/A/B")
        // Verschieben eines Unterordners
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden/Agentur/Web", from: "Kunden/Agentur", to: "Privat/Agentur"), "Privat/Agentur/Web")
        // Auf oberste Ebene verschieben
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden/Agentur", from: "Kunden/Agentur", to: nil), nil)
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden/Agentur/Web", from: "Kunden/Agentur", to: nil), "Web")
        // Präfix-Falle und Fremdes bleibt unverändert
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden2", from: "Kunden", to: "X"), "Kunden2")
        XCTAssertEqual(ProjectRules.relocatedGroup("Kunden2/A", from: "Kunden", to: "X"), "Kunden2/A")
        XCTAssertEqual(ProjectRules.relocatedGroup("Privat", from: "Kunden", to: "X"), "Privat")
        XCTAssertNil(ProjectRules.relocatedGroup(nil, from: "Kunden", to: "X"))
    }

    func testGroupAfterDissolving() {
        // Ordner der obersten Ebene: Inhalt rückt auf oberste Ebene
        XCTAssertNil(ProjectRules.groupAfterDissolving("Kunden", "Kunden"))
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden/Agentur", "Kunden"), "Agentur")
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden/Agentur/Web", "Kunden"), "Agentur/Web")
        // Unterordner: Inhalt rückt in den übergeordneten Ordner
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden/Agentur", "Kunden/Agentur"), "Kunden")
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden/Agentur/Web", "Kunden/Agentur"), "Kunden/Web")
        // Unbeteiligte bleiben
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden", "Kunden/Agentur"), "Kunden")
        XCTAssertEqual(ProjectRules.groupAfterDissolving("Kunden2", "Kunden"), "Kunden2")
        XCTAssertNil(ProjectRules.groupAfterDissolving(nil, "Kunden"))
    }

    func testRandomPassword() {
        let allowed = Set("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        XCTAssertEqual(ProjectRules.randomPassword().count, 20)
        XCTAssertEqual(ProjectRules.randomPassword(length: 32).count, 32)
        for _ in 0..<50 {
            let pw = ProjectRules.randomPassword()
            XCTAssertTrue(pw.allSatisfy(allowed.contains), pw)
            // Verwechselbare Zeichen sind ausgeschlossen.
            XCTAssertFalse(pw.contains { "lIO01".contains($0) }, pw)
        }
        XCTAssertNotEqual(ProjectRules.randomPassword(), ProjectRules.randomPassword())
    }
}

final class PHPSettingsTests: XCTestCase {
    func testIsValidSize() {
        for valid in ["512M", "1G", "64K", "100", "1"] {
            XCTAssertTrue(PHPSettings.isValidSize(valid), valid)
        }
        for invalid in ["", "0", "0M", "512MB", "512m", "1.5G", " 512M", "M", "-1", "-5"] {
            XCTAssertFalse(PHPSettings.isValidSize(invalid), invalid)
        }
        XCTAssertTrue(PHPSettings.isValidSize("-1", allowUnlimited: true))
        XCTAssertFalse(PHPSettings.isValidSize("-2", allowUnlimited: true))
    }

    func testValidationError() {
        var s = PHPSettings()
        XCTAssertNil(s.validationError)

        s.memoryLimit = "-1"
        XCTAssertNil(s.validationError)
        s.memoryLimit = "viel"
        XCTAssertEqual(s.validationError, "Invalid memory limit: viel (example: 512M, 1G or -1)")
        s.memoryLimit = "512M"

        s.uploadMaxSize = "-1"
        XCTAssertEqual(s.validationError, "Invalid upload size: -1 (example: 256M)")
        s.uploadMaxSize = "256M"

        for ok in [0, 86_400] {
            s.maxExecutionTime = ok
            XCTAssertNil(s.validationError, "\(ok)")
        }
        for bad in [-1, 86_401] {
            s.maxExecutionTime = bad
            XCTAssertEqual(s.validationError, "The maximum execution time must be between 0 and 86400 seconds.")
        }
        s.maxExecutionTime = 300

        for ok in [1, 1_000_000] {
            s.maxInputVars = ok
            XCTAssertNil(s.validationError, "\(ok)")
        }
        for bad in [0, -1, 1_000_001] {
            s.maxInputVars = bad
            XCTAssertEqual(s.validationError, "max_input_vars must be between 1 and 1000000.")
        }
    }

    func testIniLines() {
        XCTAssertEqual(PHPSettings().iniLines, [
            "memory_limit=512M",
            "upload_max_filesize=256M",
            "post_max_size=256M",
            "max_execution_time=300",
            "max_input_vars=5000",
            "display_errors=On",
        ])
        var s = PHPSettings()
        s.uploadMaxSize = "1G"
        s.displayErrors = false
        XCTAssertTrue(s.iniLines.contains("post_max_size=1G"))
        XCTAssertTrue(s.iniLines.contains("display_errors=Off"))
    }

    func testDecodingPartialJSONUsesDefaults() throws {
        let s = try JSONDecoder().decode(PHPSettings.self, from: Data(#"{"memoryLimit":"1G"}"#.utf8))
        var expected = PHPSettings()
        expected.memoryLimit = "1G"
        XCTAssertEqual(s, expected)
        XCTAssertEqual(try JSONDecoder().decode(PHPSettings.self, from: Data("{}".utf8)), PHPSettings())
    }
}

final class CodableTests: XCTestCase {
    func testProjectFromOldJSONGetsDefaults() throws {
        let json = #"{"name":"Alt","domains":["alt.test"],"documentRoot":"/srv/alt","phpVersion":"7.4"}"#
        let p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(p.name, "Alt")
        XCTAssertEqual(p.domains, ["alt.test"])
        XCTAssertEqual(p.documentRoot, "/srv/alt")
        XCTAssertEqual(p.phpVersion, "7.4")
        XCTAssertTrue(p.https)
        XCTAssertTrue(p.enabled)
        XCTAssertNil(p.group)
        XCTAssertNil(p.database)
        XCTAssertEqual(p.php, PHPSettings())
    }

    func testProjectWithoutIdGetsFreshIds() throws {
        let json = #"[{"name":"A","documentRoot":"/a"},{"name":"B","documentRoot":"/b"}]"#
        let list = try JSONDecoder().decode([Project].self, from: Data(json.utf8))
        XCTAssertEqual(list.count, 2)
        XCTAssertNotEqual(list[0].id, list[1].id)
        XCTAssertEqual(list[0].domains, [], "fehlende domains → []")
        XCTAssertEqual(list[0].phpVersion, "", "fehlende phpVersion → leer")
    }

    func testProjectRequiresNameAndDocumentRoot() {
        XCTAssertThrowsError(try JSONDecoder().decode(Project.self, from: Data(#"{"documentRoot":"/a"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(Project.self, from: Data(#"{"name":"A"}"#.utf8)))
    }

    func testProjectRoundTrip() throws {
        var settings = PHPSettings()
        settings.maxExecutionTime = 60
        settings.maxInputVars = 10_000
        let p = Project(name: "Kunde", domains: ["kunde.test", "www.kunde.test"], documentRoot: "/srv/kunde",
                        phpVersion: "8.3", https: false, enabled: false,
                        database: DatabaseInfo(name: "kunde", user: "kunde", password: "geheim"),
                        group: "Kunden", php: settings)
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded, p)
    }

    func testThemeDefaultsAndRoundTrip() throws {
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).theme, .standard)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"unbekannt"}"#.utf8)).theme, .standard)
        var s = AppSettings()
        s.theme = .darkSlate
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded.theme, .darkSlate)
    }

    func testAppSettingsFromEmptyJSON() throws {
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)), AppSettings())
        let d = AppSettings()
        XCTAssertEqual(d.mysqlPort, 3306)
        XCTAssertEqual(d.adminerPort, 8090)
        XCTAssertEqual(d.xdebugVersions, [])
        XCTAssertTrue(d.showMenuBarIcon)
        XCTAssertFalse(d.autoStartServers)
        XCTAssertFalse(d.autoInstallUpdates)
        XCTAssertTrue(d.startAllByDefault)
        XCTAssertEqual(d.groupStartWithAll, [:])
        XCTAssertEqual(d.groupOrder, [])
    }

    func testStartsWithAllPrecedence() {
        var s = AppSettings()
        var p = Project(name: "A", domains: ["a.test"], documentRoot: "/tmp", phpVersion: "8.4")
        XCTAssertTrue(s.startsWithAll(p))                 // Grundeinstellung: alle
        p.group = "Archiv"
        s.groupStartWithAll["Archiv"] = false
        XCTAssertFalse(s.startsWithAll(p))                // Ordner ausgeschlossen
        p.startWithAll = true
        XCTAssertTrue(s.startsWithAll(p))                 // Projekt schlägt Ordner
        p.enabled = false
        XCTAssertFalse(s.startsWithAll(p))                // inaktive Projekte nie

        // Nur ausgewählte
        var q = Project(name: "B", domains: ["b.test"], documentRoot: "/tmp", phpVersion: "8.4")
        s.startAllByDefault = false
        XCTAssertFalse(s.startsWithAll(q))
        q.group = "Aktuell"
        s.groupStartWithAll["Aktuell"] = true
        XCTAssertTrue(s.startsWithAll(q))
        q.startWithAll = false
        XCTAssertFalse(s.startsWithAll(q))
    }

    func testGroupStartInheritsAcrossLevels() {
        var s = AppSettings()
        s.startAllByDefault = true
        XCTAssertNil(s.groupStartSource(nil))
        XCTAssertNil(s.groupStartSource("Kunden/Agentur"))
        XCTAssertEqual(s.groupStartSourceLabel("Kunden/Agentur"), "Default setting")
        XCTAssertTrue(s.groupStartsWithAll("Kunden/Agentur"))

        s.groupStartWithAll["Kunden"] = false
        XCTAssertEqual(s.groupStartSource("Kunden/Agentur/Web"), "Kunden")
        XCTAssertFalse(s.groupStartsWithAll("Kunden/Agentur/Web"))
        XCTAssertEqual(s.groupStartSourceLabel("Kunden/Agentur"), "Folder “Kunden”")
        XCTAssertTrue(s.groupStartsWithAll("Kunden2"))     // Präfix-Falle
        XCTAssertNil(s.groupStartSource("Kunden2"))

        // Innerster Ordner mit Festlegung gewinnt
        s.groupStartWithAll["Kunden/Agentur"] = true
        XCTAssertEqual(s.groupStartSource("Kunden/Agentur/Web"), "Kunden/Agentur")
        XCTAssertTrue(s.groupStartsWithAll("Kunden/Agentur/Web"))
        XCTAssertEqual(s.groupStartSourceLabel("Kunden/Agentur/Web"), "Folder “Kunden › Agentur”")
        XCTAssertFalse(s.groupStartsWithAll("Kunden/Privat"))

        // Projekt schlägt Ordner
        var p = Project(name: "A", domains: ["a.test"], documentRoot: "/tmp", phpVersion: "8.4")
        p.group = "Kunden/Privat"
        XCTAssertFalse(s.startsWithAll(p))
        p.startWithAll = true
        XCTAssertTrue(s.startsWithAll(p))
    }

    func testProjectGroupPathIsCleanedOnDecoding() throws {
        func group(_ raw: String) throws -> String? {
            let json = #"{"name":"A","domains":[],"documentRoot":"/tmp","group":"\#(raw)"}"#
            return try JSONDecoder().decode(Project.self, from: Data(json.utf8)).group
        }
        XCTAssertEqual(try group(" Kunden / Agentur "), "Kunden/Agentur")
        XCTAssertEqual(try group("A//B/"), "A/B")
        XCTAssertEqual(try group("Kunden"), "Kunden")
        XCTAssertNil(try group("  "))
        XCTAssertNil(try group("/ /"))
        let none = #"{"name":"A","domains":[],"documentRoot":"/tmp"}"#
        XCTAssertNil(try JSONDecoder().decode(Project.self, from: Data(none.utf8)).group)
    }

    func testProjectStartWithAllDecodesMissingAsNil() throws {
        let json = #"{"name":"A","domains":["a.test"],"documentRoot":"/tmp","phpVersion":"8.4"}"#
        XCTAssertNil(try JSONDecoder().decode(Project.self, from: Data(json.utf8)).startWithAll)
    }

    func testProjectBackendDefaultsToCaddy() throws {
        let json = #"{"name":"A","domains":[],"documentRoot":"/tmp"}"#
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: Data(json.utf8)).backend, .caddy)
    }

    func testProjectBackendUnknownValueFallsBackToCaddy() throws {
        let json = #"{"name":"A","domains":[],"documentRoot":"/tmp","backend":"nginx"}"#
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: Data(json.utf8)).backend, .caddy)
    }

    func testProjectBackendRoundTrip() throws {
        var p = Project(name: "A", domains: ["a.test"], documentRoot: "/tmp", phpVersion: "8.4")
        p.backend = .apache
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)).backend, .apache)
    }

    func testAppSettingsDecodesGroupOrder() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"groupOrder":["B","A/C","A"]}"#.utf8))
        XCTAssertEqual(s.groupOrder, ["B", "A/C", "A"])
    }

    func testAppSettingsFromPartialJSON() throws {
        let s = try JSONDecoder().decode(AppSettings.self,
                                         from: Data(#"{"mysqlPort":3307,"xdebugVersions":["8.3"]}"#.utf8))
        var expected = AppSettings()
        expected.mysqlPort = 3307
        expected.xdebugVersions = ["8.3"]
        XCTAssertEqual(s, expected)
    }

    func testAutoInstallUpdatesMissingKeyIsFalse() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"mysqlPort":3310}"#.utf8))
        XCTAssertFalse(s.autoInstallUpdates)
    }

    @MainActor
    func testShouldAutoInstallDecision() {
        func decide(ran: Bool = true, on: Bool = true, updates: Bool = true, busy: Bool = false,
                    task: Bool = false, quitting: Bool = false) -> Bool {
            Engine.shouldAutoInstall(checkRan: ran, autoInstall: on, hasUpdates: updates,
                                     busy: busy, setupTaskActive: task, quitting: quitting)
        }
        XCTAssertTrue(decide())
        XCTAssertFalse(decide(ran: false))
        XCTAssertFalse(decide(on: false))
        XCTAssertFalse(decide(updates: false))
        XCTAssertFalse(decide(busy: true))
        XCTAssertFalse(decide(task: true))
        XCTAssertFalse(decide(quitting: true))
    }

    func testAppSettingsRoundTrip() throws {
        var s = AppSettings()
        s.mysqlPort = 3310
        s.adminerPort = 9999
        s.xdebugVersions = ["7.4", "8.4"]
        s.showMenuBarIcon = false
        s.autoStartServers = true
        s.autoInstallUpdates = true
        s.startAllByDefault = false
        s.groupStartWithAll = ["Kunden": true]
        s.groupOrder = ["Kunden", "Archiv", "Kunden/B"]
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)), s)
    }
}

final class DatabaseBackupURLTests: XCTestCase {
    func testBackupURLUsesProjectFolderAndTimestamp() throws {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 5
        comps.hour = 9; comps.minute = 7; comps.second = 3
        let date = try XCTUnwrap(Calendar.current.date(from: comps))
        let project = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"Kunde","documentRoot":"/tmp/kunde"}"#.utf8))
        let url = Engine.databaseBackupURL(for: project, database: "kunde_db", date: date)
        XCTAssertEqual(url.path, "/tmp/kunde/.hafen/kunde_db-2026-12-05-090703.sql")
    }

    func testBackupURLWithoutHafenFolderUsesDataFolder() throws {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 5
        comps.hour = 9; comps.minute = 7; comps.second = 3
        let date = try XCTUnwrap(Calendar.current.date(from: comps))
        let project = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"Kunde/A:B","documentRoot":"/tmp/kunde"}"#.utf8))
        let base = URL(fileURLWithPath: "/tmp/hafen-backups", isDirectory: true)
        let url = Engine.databaseBackupURL(for: project, database: "kunde_db", date: date, useHafenFolder: false, backupsFolder: base)
        XCTAssertEqual(url.path, "/tmp/hafen-backups/Kunde-A-B/kunde_db-2026-12-05-090703.sql")
    }
}
