import XCTest
@testable import Hafen

/// Tests für den Datenbank-Teil des .wpress-Imports. Erwartete Werte für die serialisierten Fälle
/// wurden mit dem Plugin-Code (Ai1wm_Database_Utility) unter PHP 8.3 ermittelt.
final class WPressDatabaseTests: XCTestCase {

    private func b(_ s: String) -> [UInt8] { Array(s.utf8) }
    private func s(_ b: [UInt8]) -> String { String(decoding: b, as: UTF8.self) }

    private func package(_ json: String) throws -> WPressPackage {
        try JSONDecoder().decode(WPressPackage.self, from: Data(json.utf8))
    }

    private func transformer(_ values: [(String, String)], raw: [(String, String)] = [],
                             collations: Set<String> = []) -> WPressSQLTransformer {
        WPressSQLTransformer(tablePrefix: "wp_", values: values, raw: raw, supportedCollations: collations)
    }

    private func run(_ t: WPressSQLTransformer, _ sql: String) -> String? {
        t.transformStatement(b(sql)).map(s)
    }

    // MARK: strtr

    func testReplacerLongestMatchFirst() {
        let r = ByteReplacer([("kunde", "K"), ("kunde.de", "kunde.test"), ("de", "DE")])
        XCTAssertEqual(r.replace("www.kunde.de kunde de"), "www.kunde.test K DE")
    }

    func testReplacerNoDoubleReplacementWhenNewContainsOld() {
        let r = ByteReplacer([("kunde.de", "kunde.de.test")])
        XCTAssertEqual(r.replace("kunde.de kunde.de.test"), "kunde.de.test kunde.de.test.test")
    }

    func testReplacerEmptyKeysDuplicatesAndMetadata() {
        let r = ByteReplacer([("", "x"), ("ab", "1"), ("ab", "2"), ("abc", "3")])
        XCTAssertEqual(r.replace("ab abc a"), "2 3 a")
        XCTAssertEqual(r.minLength, 2)
        XCTAssertFalse(r.isEmpty)
        XCTAssertTrue(r.containsMatch(b("xxabx")))
        XCTAssertFalse(r.containsMatch(b("a b")))
        XCTAssertTrue(ByteReplacer([]).isEmpty)
        XCTAssertEqual(ByteReplacer([]).replace(b("abc")), b("abc"))
        // Ein-Zeichen-Schlüssel
        XCTAssertEqual(ByteReplacer([("a", "ä"), ("ab", "X")]).replace("aab"), "äX")
    }

    func testReplacerWorksOnArbitraryBytes() {
        let r = ByteReplacer(bytePairs: [([0xFF, 0x00], [0x41])])
        XCTAssertEqual(r.replace([0x01, 0xFF, 0x00, 0xFF]), [0x01, 0x41, 0xFF])
    }

    // MARK: Serialisierung

    private let urlReplacer = ByteReplacer([("https://www.kunde.de", "https://kunde.test")])

    func testSerializedLengthsInBytesNestedAndObjects() {
        let input = #"a:4:{s:3:"url";s:26:"https://www.kunde.de/über";s:1:"n";s:42:"a:1:{s:1:"x";s:20:"https://www.kunde.de";}";s:1:"o";O:8:"stdClass":1:{s:1:"h";s:20:"https://www.kunde.de";}s:1:"c";s:1:"x";}"#
        let expected = #"a:4:{s:3:"url";s:24:"https://kunde.test/über";s:1:"n";s:40:"a:1:{s:1:"x";s:18:"https://kunde.test";}";s:1:"o";O:8:"stdClass":1:{s:1:"h";s:18:"https://kunde.test";}s:1:"c";s:1:"x";}"#
        XCTAssertEqual(s(WPressSerialized.replace(b(input), urlReplacer)), expected)
    }

    func testSerializedBrokenFallsBackToStrtr() {
        // Falsche Länge → ganzer String per strtr, Länge bleibt (wie im Plugin) falsch.
        XCTAssertEqual(s(WPressSerialized.replace(b(#"s:99:"https://www.kunde.de";"#), urlReplacer)),
                       #"s:99:"https://kunde.test";"#)
        // Überzählige Daten am Ende
        XCTAssertEqual(s(WPressSerialized.replace(b(#"i:1;https://www.kunde.de"#), urlReplacer)), "i:1;https://kunde.test")
        // Kein serialisierter Wert
        XCTAssertEqual(s(WPressSerialized.replace(b("Text https://www.kunde.de"), urlReplacer)), "Text https://kunde.test")
    }

    func testSerializedScalarsAndSingleCharacters() {
        let r = ByteReplacer([("x", "yy")])
        XCTAssertEqual(s(WPressSerialized.replace(b(#"a:5:{i:0;s:1:"x";i:1;s:2:"xx";i:2;b:1;i:3;N;i:4;d:0.5;}"#), r)),
                       #"a:5:{i:0;s:1:"x";i:1;s:4:"yyyy";i:2;b:1;i:3;N;i:4;d:0.5;}"#)
        // Längen werden als Zahl neu geschrieben (PHP: (int) "01").
        XCTAssertEqual(s(WPressSerialized.replace(b(#"a:01:{s:01:"q";s:02:"ab";}"#), r)), #"a:1:{s:1:"q";s:2:"ab";}"#)
    }

    // MARK: Escaping

    func testMySQLEscapeRoundtrip() {
        let raw: [UInt8] = [0x00, 0x0A, 0x0D, 0x5C, 0x27, 0x22, 0x1A] + b("äöü abc")
        let escaped = WPressMySQLEscape.escape(raw)
        XCTAssertEqual(s(escaped), #"\0\n\r\\\'\"\Zäöü abc"#)
        XCTAssertEqual(WPressMySQLEscape.unescape(escaped), raw)
        // Unbekannte Sequenzen bleiben stehen.
        XCTAssertEqual(s(WPressMySQLEscape.unescape(b(#"a\tb\\n\"#))), #"a\tb\n\"#)
    }

    // MARK: Präfixe und übersprungene Statements

    func testPrefixReplacedOnlyInTableNameAndValueStarts() {
        let t = transformer([("nichts", "da")])
        XCTAssertEqual(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'SERVMASK_PREFIX_user_roles','Text SERVMASK_PREFIX_ mitten', 'servmask_prefix_x');"),
                       "INSERT INTO `wp_options` VALUES (1,'wp_user_roles','Text SERVMASK_PREFIX_ mitten', 'servmask_prefix_x');")
        XCTAssertEqual(run(t, "insert into `servmask_prefix_usermeta` VALUES ('SERVMASK_PREFIX_capabilities');"),
                       "insert into `wp_usermeta` VALUES ('wp_capabilities');")
        // Andere Statements: überall
        XCTAssertEqual(run(t, "DROP TABLE IF EXISTS `SERVMASK_PREFIX_posts`;"), "DROP TABLE IF EXISTS `wp_posts`;")
    }

    func testTransientsSessionsAndEmptyTablesAreSkipped() {
        let t = transformer([("a", "b")])
        XCTAssertNil(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'_transient_feed','x','no');"))
        XCTAssertNil(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'_site_transient_update','x','no');"))
        XCTAssertNil(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'_wc_session_1','x','no');"))
        XCTAssertNil(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'_wpallimport_session_1','x','no');"))
        XCTAssertNil(run(t, "INSERT INTO `SERVMASK_PREFIX_eum_logs` VALUES (1);"))
        XCTAssertNotNil(run(t, "INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'my_transient_x','x','no');"))
    }

    // MARK: Werte

    func testValuesReplacedInsideEscapedSerializedLiterals() {
        let t = transformer([("https://www.kunde.de", "https://kunde.test")])
        let sql = #"INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'w','a:1:{s:3:\"url\";s:26:\"https://www.kunde.de/über\";}','It\'s https://www.kunde.de\n');"#
        XCTAssertEqual(run(t, sql),
                       #"INSERT INTO `wp_options` VALUES (1,'w','a:1:{s:3:\"url\";s:24:\"https://kunde.test/über\";}','It\'s https://kunde.test\n');"#)
    }

    func testStatementWithoutOldValueIsUnchanged() {
        let t = transformer([("https://www.kunde.de", "https://kunde.test")])
        let sql = #"INSERT INTO `wp_x` VALUES ('a:1:{s:01:\"x\";}','\t');"#
        XCTAssertEqual(run(t, sql), sql)
    }

    func testRawValuesAppliedToWholeStatement() {
        let t = transformer([("x.invalid", "y")], raw: [("'www.kunde.de','/'", "'kunde.test','/'")])
        XCTAssertEqual(run(t, "INSERT INTO `SERVMASK_PREFIX_blogs` VALUES (1,'www.kunde.de','/');"),
                       "INSERT INTO `wp_blogs` VALUES (1,'kunde.test','/');")
    }

    // MARK: CREATE TABLE

    func testCreateTableCollationsAndOptions() {
        let supported: Set<String> = ["utf8mb4_unicode_ci", "utf8mb4_unicode_520_ci", "utf8mb4_general_ci",
                                      "utf8mb3_general_ci", "utf8mb3_unicode_ci"]
        let t = transformer([("a", "b")], collations: supported)
        let sql = """
        CREATE TABLE `SERVMASK_PREFIX_posts` (
          `ID` bigint(20) unsigned NOT NULL AUTO_INCREMENT,
          `title` text COLLATE utf8mb4_uca1400_ai_ci,
          `name` varchar(20) COLLATE utf8mb4_general_ci,
          `old` varchar(20) CHARACTER SET utf8 COLLATE utf8_general_ci,
          `x` varchar(20) CHARACTER SET utf8mb3 COLLATE utf8mb3_uca1400_ai_ci,
          `uid` UUID NOT NULL,
          PRIMARY KEY (`ID`)
        ) ENGINE=Aria DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci PAGE_CHECKSUM=1 /* Kommentar */;
        """
        let expected = """
        CREATE TABLE `wp_posts` (
          `ID` bigint(20) unsigned NOT NULL AUTO_INCREMENT,
          `title` text COLLATE utf8mb4_unicode_520_ci,
          `name` varchar(20) COLLATE utf8mb4_general_ci,
          `old` varchar(20) CHARACTER SET utf8 COLLATE utf8_general_ci,
          `x` varchar(20) CHARACTER SET utf8mb3 COLLATE utf8mb3_unicode_ci,
          `uid` CHAR(36) NOT NULL,
          PRIMARY KEY (`ID`)
        ) ENGINE=MyISAM DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_520_ci  ;
        """
        XCTAssertEqual(run(t, sql), expected)

        // Ohne 520-Kollation → utf8mb4_unicode_ci; leeres Set → unverändert.
        let t2 = transformer([("a", "b")], collations: ["utf8mb4_unicode_ci"])
        XCTAssertEqual(run(t2, "CREATE TABLE `t` (a int) DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;"),
                       "CREATE TABLE `t` (a int) DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;")
        XCTAssertEqual(run(transformer([("a", "b")]), "CREATE TABLE `t` (a int) COLLATE=utf8mb4_0900_ai_ci;"),
                       "CREATE TABLE `t` (a int) COLLATE=utf8mb4_0900_ai_ci;")
    }

    func testCreateTableKeepsNonUTF8Bytes() {
        let t = transformer([("a", "b")])
        let input: [UInt8] = b("CREATE TABLE `t` (a int COMMENT '") + [0xFF, 0x85, 0xE4] + b("');")
        XCTAssertEqual(t.transformStatement(input), input)
    }

    // MARK: Ersetzungspaare

    func testPairsForWWWSiteToLocalDomain() throws {
        let pkg = try package("""
        {"SiteURL":"https://www.kunde.de","HomeURL":"https://www.kunde.de",
         "WordPress":{"Absolute":"/var/www/html/","Content":"/var/www/html/wp-content","UploadsURL":"https://www.kunde.de/wp-content/uploads/"},
         "Replace":{"OldValues":["Alte Firma",""],"NewValues":["Neue Firma","x"]}}
        """)
        let p = WPressReplacements.pairs(package: pkg, newSiteURL: "https://kunde.test", newHomeURL: "https://kunde.test",
                                         newUploadsURL: "https://kunde.test/wp-content/uploads/",
                                         newAbsolutePath: "/Users/x/Sites/kunde", newContentDir: "/Users/x/Sites/kunde/wp-content")
        let values = Dictionary(p.values, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(values.count, p.values.count, "Alte Werte dürfen nur einmal vorkommen")

        XCTAssertEqual(p.values.first?.0, "/wp-content/uploads/")
        XCTAssertEqual(values["https://www.kunde.de"], "https://kunde.test")
        XCTAssertEqual(values["https://kunde.de"], "https://kunde.test")
        XCTAssertEqual(values["http://www.kunde.de"], "https://kunde.test")
        XCTAssertEqual(values["//www.kunde.de"], "//kunde.test")
        XCTAssertEqual(values["https%3A%2F%2Fwww.kunde.de"], "https%3A%2F%2Fkunde.test")
        XCTAssertEqual(values[#"https:\/\/www.kunde.de"#], #"https:\/\/kunde.test"#)
        XCTAssertEqual(values["='www.kunde.de"], "='kunde.test")
        XCTAssertEqual(values["=\"kunde.de"], "=\"kunde.test")
        XCTAssertEqual(values["@www.kunde.de"], "@kunde.test")
        XCTAssertEqual(values["@kunde.de"], "@kunde.test")
        XCTAssertEqual(values["https://www.kunde.de/wp-content/uploads/"], "https://kunde.test/wp-content/uploads/")
        XCTAssertEqual(values["/var/www/html/"], "/Users/x/Sites/kunde/")
        XCTAssertEqual(values["%2Fvar%2Fwww%2Fhtml%2Fwp-content"], "%2FUsers%2Fx%2FSites%2Fkunde%2Fwp-content")
        XCTAssertEqual(values["Alte Firma"], "Neue Firma")
        XCTAssertEqual(values["Alte+Firma"], "Neue+Firma")
        XCTAssertEqual(values["Alte%20Firma"], "Neue%20Firma")

        let raw = Dictionary(p.raw, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(raw["'www.kunde.de','/'"], "'kunde.test','/'")
        XCTAssertEqual(raw["'kunde.de','/'"], "'kunde.test','/'")
        XCTAssertEqual(p.raw.count, 2)
    }

    func testPairsWithoutEmailReplaceAndInternalURL() throws {
        let pkg = try package("""
        {"SiteURL":"http://kunde.de/blog","HomeURL":"http://kunde.de","InternalSiteURL":"ohne-schema/x","NoEmailReplace":true,
         "WordPress":{"Absolute":false,"Content":""}}
        """)
        let p = WPressReplacements.pairs(package: pkg, newSiteURL: "https://kunde.test", newHomeURL: "https://kunde.test",
                                         newUploadsURL: "https://kunde.test/wp-content/uploads",
                                         newAbsolutePath: "/a/", newContentDir: "/a/wp-content")
        XCTAssertFalse(p.values.contains { $0.0.hasPrefix("@") })
        XCTAssertFalse(p.values.contains { $0.0.contains("ohne-schema") })
        XCTAssertTrue(p.values.contains { $0 == ("http://kunde.de/blog", "https://kunde.test") })
        XCTAssertTrue(p.values.contains { $0 == ("='kunde.de/blog", "='kunde.test") })
        XCTAssertTrue(p.raw.contains { $0 == ("'kunde.de','/blog/'", "'kunde.test','/'") })
    }

    func testURLEncodingLikePHP() {
        // Vergleichswerte aus PHP 8.3 urlencode()/rawurlencode().
        XCTAssertEqual(WPressReplacements.urlencode("https://a b~c-_.ä*'"), "https%3A%2F%2Fa+b%7Ec-_.%C3%A4%2A%27")
        XCTAssertEqual(WPressReplacements.rawurlencode("https://a b~c-_.ä*'"), "https%3A%2F%2Fa%20b~c-_.%C3%A4%2A%27")
        XCTAssertEqual(WPressReplacements.urlScheme("https://kunde.de/x", ""), "//kunde.de/x")
        XCTAssertEqual(WPressReplacements.urlScheme("https://kunde.de/x", "http"), "http://kunde.de/x")
        XCTAssertEqual(WPressReplacements.wwwInversion("https://WWW.kunde.de"), "https://kunde.de")
        XCTAssertEqual(WPressReplacements.wwwInversion("https://kunde.de"), "https://www.kunde.de")
        let u = PHPURL("https://user:pw@www.Kunde.de:8080/sub/dir/?q=1#x")
        XCTAssertEqual(u.scheme, "https")
        XCTAssertEqual(u.host, "www.Kunde.de")
        XCTAssertEqual(u.path, "/sub/dir/")
    }

    // MARK: Datei

    func testStreamTransformOfSmallFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wpress-db-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("database.sql")
        let destination = dir.appendingPathComponent("out.sql")
        let dump = """
        -- All-in-One WP Migration SQL Dump
        --

        DROP TABLE IF EXISTS `SERVMASK_PREFIX_options`;
        CREATE TABLE `SERVMASK_PREFIX_options` (
          `option_id` bigint unsigned NOT NULL,
          `option_value` longtext
        ) ENGINE=InnoDB;
        INSERT INTO `SERVMASK_PREFIX_options` VALUES (1,'siteurl','https://www.kunde.de');
        INSERT INTO `SERVMASK_PREFIX_options` VALUES (2,'_transient_x','https://www.kunde.de');
        INSERT INTO `SERVMASK_PREFIX_options` VALUES (3,'mehrzeilig','Zeile 1
        Zeile 2 https://www.kunde.de');  \r
        INSERT INTO `SERVMASK_PREFIX_options` VALUES (4,'unvollständig'
        """
        try Data(dump.utf8).write(to: source)
        let t = transformer([("https://www.kunde.de", "https://kunde.test")])
        var calls: [(Int64, Int64)] = []
        let count = try t.transform(source: source, destination: destination) { calls.append(($0, $1)) }

        let output = try String(contentsOf: destination, encoding: .utf8)
        let expected = """
        SET SESSION sql_mode = '';
        -- All-in-One WP Migration SQL Dump
        --

        DROP TABLE IF EXISTS `wp_options`;
        CREATE TABLE `wp_options` (
          `option_id` bigint unsigned NOT NULL,
          `option_value` longtext
        ) ENGINE=InnoDB;
        INSERT INTO `wp_options` VALUES (1,'siteurl','https://kunde.test');
        INSERT INTO `wp_options` VALUES (3,'mehrzeilig','Zeile 1\\nZeile 2 https://kunde.test');

        """
        XCTAssertEqual(output, expected)
        XCTAssertEqual(count, 4)
        let size = Int64(dump.utf8.count)
        XCTAssertEqual(calls.last.map { [$0.0, $0.1] }, [size, size])
    }
}
