import XCTest
@testable import Hafen

/// Tests für das Anpassen einfacher SQL-Dumps an ein WordPress-Projekt (Präfix + URLs).
final class SQLImportAdapterTests: XCTestCase {

    /// PHP-`serialize` eines Strings (Länge in Bytes).
    private func ser(_ s: String) -> String { "s:\(s.utf8.count):\"\(s)\";" }

    /// Wie mysqldump: \0 \n \r \\ ' " \Z mit Backslash.
    private func esc(_ s: String) -> String {
        String(decoding: WPressMySQLEscape.escape(Array(s.utf8)), as: UTF8.self)
    }

    private func options(_ prefix: String = "wp_", site: String = "https://kunde.de", home: String = "https://kunde.de") -> String {
        """
        DROP TABLE IF EXISTS `\(prefix)options`;
        CREATE TABLE `\(prefix)options` (
          `option_id` bigint(20) unsigned NOT NULL AUTO_INCREMENT,
          `option_name` varchar(191) NOT NULL DEFAULT '',
          `option_value` longtext NOT NULL,
          `autoload` varchar(20) NOT NULL DEFAULT 'yes',
          PRIMARY KEY (`option_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
        INSERT INTO `\(prefix)options` VALUES (1,'siteurl','\(site)','yes'),(2,'home','\(home)','yes'),(3,'blogname','Kunde','yes');
        CREATE TABLE `\(prefix)posts` (`ID` bigint(20));
        CREATE TABLE `\(prefix)users` (`ID` bigint(20));

        """
    }

    private func adapt(_ dump: String, prefix: String = "wp_", url: String = "https://kunde.test") -> String {
        let plan = SQLImportAdapter.Plan(analysis: SQLImportAdapter.analyze(dump), newPrefix: prefix, newURL: url)
        return SQLImportAdapter.rewrite(dump, plan: plan)
    }

    // MARK: Erkennung

    func testDetectsPrefixAndURLs() {
        let a = SQLImportAdapter.analyze(options("abc_", site: "https://www.kunde.de/wp", home: "https://www.kunde.de"))
        XCTAssertEqual(a.prefix, "abc_")
        XCTAssertEqual(a.siteURL, "https://www.kunde.de/wp")
        XCTAssertEqual(a.homeURL, "https://www.kunde.de")
        XCTAssertTrue(a.tables.isSuperset(of: ["abc_options", "abc_posts", "abc_users"]))
    }

    func testNoWordPressTables() {
        let a = SQLImportAdapter.analyze("""
        CREATE TABLE `kunden` (`id` int);
        INSERT INTO `kunden` VALUES (1,'siteurl','https://x.de');
        CREATE TABLE `options` (`id` int);
        """)
        XCTAssertNil(a.prefix)
        XCTAssertNil(a.siteURL)
        let plan = SQLImportAdapter.Plan(analysis: a, newPrefix: "wp_", newURL: "https://kunde.test")
        XCTAssertTrue(plan.isEmpty)
    }

    func testPrefixPrefersInstallationWithUsersTable() {
        let a = SQLImportAdapter.analyze("""
        CREATE TABLE wp_2_options (id int); CREATE TABLE wp_2_posts (id int);
        CREATE TABLE wp_options (id int); CREATE TABLE wp_posts (id int); CREATE TABLE wp_users (id int);
        """)
        XCTAssertEqual(a.prefix, "wp_")
    }

    func testURLsFromColumnListAndOtherOrder() {
        let a = SQLImportAdapter.analyze("""
        CREATE TABLE `x_posts` (`ID` int);
        INSERT INTO `x_options` (`option_value`, `option_name`, `autoload`) VALUES
        ('Blog','blogname','yes'),
        ('http://alt.de/','home','yes'),
        ('http://alt.de','siteurl','yes');
        """)
        XCTAssertEqual(a.prefix, "x_")
        XCTAssertEqual(a.siteURL, "http://alt.de")
        XCTAssertEqual(a.homeURL, "http://alt.de/")
    }

    func testStatementSplitterIgnoresSemicolonsInLiteralsAndComments() {
        let dump = "-- a; comment\nINSERT INTO t VALUES ('a;b','c\\';d'); /* x; y */ SELECT 1;\n# z;\nSELECT 2"
        var parts: [String] = []
        var splitter = SQLStatementSplitter()
        Array(dump.utf8).withUnsafeBufferPointer { b in
            // In kleinen Stücken füttern, damit Grenzfälle an Blockgrenzen geprüft werden.
            for start in stride(from: 0, to: b.count, by: 3) {
                try? splitter.feed(UnsafeBufferPointer(rebasing: b[start..<min(start + 3, b.count)])) {
                    parts.append(String(decoding: $0, as: UTF8.self))
                }
            }
            try? splitter.finish { parts.append(String(decoding: $0, as: UTF8.self)) }
        }
        XCTAssertEqual(parts.joined(), dump)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[2], "\n# z;\nSELECT 2")
        XCTAssertEqual(parts[0], "-- a; comment\nINSERT INTO t VALUES ('a;b','c\\';d');")
    }

    // MARK: Präfix

    func testRenamesTablesInStatements() {
        let dump = options("old_") + """
        /*!40000 ALTER TABLE `old_posts` DISABLE KEYS */;
        LOCK TABLES `old_posts` WRITE, old_users READ;
        INSERT INTO `old_posts` VALUES (1,'old_posts are great','old_options');
        UNLOCK TABLES;
        DROP TABLE IF EXISTS `old_users`, `other_table`;
        CREATE TABLE `other_table` (`old_posts_id` int);

        """
        let out = adapt(dump, prefix: "wp_", url: "https://kunde.de")
        XCTAssertTrue(out.contains("DROP TABLE IF EXISTS `wp_options`;"))
        XCTAssertTrue(out.contains("CREATE TABLE `wp_options` ("))
        XCTAssertTrue(out.contains("INSERT INTO `wp_options` VALUES (1,'siteurl'"))
        XCTAssertTrue(out.contains("/*!40000 ALTER TABLE `wp_posts` DISABLE KEYS */;"))
        XCTAssertTrue(out.contains("LOCK TABLES `wp_posts` WRITE, wp_users READ;"))
        // Daten bleiben unverändert.
        XCTAssertTrue(out.contains("INSERT INTO `wp_posts` VALUES (1,'old_posts are great','old_options');"))
        XCTAssertTrue(out.contains("DROP TABLE IF EXISTS `wp_users`, `other_table`;"))
        // Fremde Tabellen und Spalten bleiben.
        XCTAssertTrue(out.contains("CREATE TABLE `other_table` (`old_posts_id` int);"))
        XCTAssertFalse(out.contains("`old_options`") || out.contains("`old_posts`") || out.contains("`old_users`"))
    }

    func testRenamesUserRolesAndUsermetaKeys() {
        let dump = options("old_") + """
        INSERT INTO `old_options` VALUES (4,'old_user_roles','a:0:{}','yes'),(5,'old_user_roles_backup','x','yes'),(6,'blog','old_user_roles','yes');
        INSERT INTO `old_usermeta` VALUES (1,1,'old_capabilities','a:1:{s:13:\\"administrator\\";b:1;}'),(2,1,'old_user_level','10'),(3,1,'nickname','old_user_level'),(4,1,'old_user-settings','x');
        INSERT INTO `old_usermeta` (`user_id`, `meta_value`, `meta_key`) VALUES (2,'old_foo','old_dashboard_quick_press_last_post_id');

        """
        let out = adapt(dump, prefix: "neu_", url: "https://kunde.de")
        XCTAssertTrue(out.contains("INSERT INTO `neu_options` VALUES (4,'neu_user_roles','a:0:{}','yes'),(5,'old_user_roles_backup','x','yes'),(6,'blog','old_user_roles','yes');"))
        XCTAssertTrue(out.contains("INSERT INTO `neu_usermeta` VALUES (1,1,'neu_capabilities','a:1:{s:13:\\\"administrator\\\";b:1;}'),(2,1,'neu_user_level','10'),(3,1,'nickname','old_user_level'),(4,1,'neu_user-settings','x');"))
        XCTAssertTrue(out.contains("VALUES (2,'old_foo','neu_dashboard_quick_press_last_post_id');"))
    }

    // MARK: URLs

    func testReplacesURLVariants() {
        let dump = options() + """
        INSERT INTO `wp_posts` VALUES (1,'<a href=\\"https://kunde.de/seite\\">x</a> http://www.kunde.de/ //kunde.de/bild.jpg https%3A%2F%2Fkunde.de info@kunde.de');

        """
        let out = adapt(dump)
        XCTAssertTrue(out.contains("(1,'siteurl','https://kunde.test','yes'),(2,'home','https://kunde.test','yes')"))
        XCTAssertTrue(out.contains("<a href=\\\"https://kunde.test/seite\\\">x</a> https://kunde.test/ //kunde.test/bild.jpg https%3A%2F%2Fkunde.test info@kunde.test"))
    }

    func testSerializedLengthsAreRecalculated() {
        // Neue URL kürzer (https://kunde.de → http://k.test) …
        let value = "a:2:{s:3:\"url\";\(ser("https://kunde.de/x"))s:4:\"logo\";\(ser("https://kunde.de/logo.png"))}"
        let dump = options() + "INSERT INTO `wp_options` VALUES (9,'theme','\(esc(value))','yes');\n"
        let expected = "a:2:{s:3:\"url\";\(ser("http://k.test/x"))s:4:\"logo\";\(ser("http://k.test/logo.png"))}"
        XCTAssertTrue(adapt(dump, url: "http://k.test").contains("(9,'theme','\(esc(expected))','yes')"))
        // … und länger (http → https mit längerer Domain).
        let dump2 = options(site: "http://a.de", home: "http://a.de")
            + "INSERT INTO `wp_options` VALUES (9,'theme','\(esc("a:1:{i:0;\(ser("http://a.de/"))}"))','yes');\n"
        XCTAssertTrue(adapt(dump2, url: "https://lange-domain.test")
            .contains("'\(esc("a:1:{i:0;\(ser("https://lange-domain.test/"))}"))'"))
    }

    func testSerializedWithEscapedQuotesAndMultibyte() {
        // Inhalt mit ' und " und Umlauten direkt neben der URL; im Dump MySQL-escaped.
        let inner = "Größe \"groß\" l'été→https://kunde.de/ü"
        let value = "a:1:{s:4:\"text\";\(ser(inner))}"
        let dump = options() + "INSERT INTO `wp_options` VALUES (9,'x','\(esc(value))','yes');\n"
        XCTAssertTrue(esc(value).contains("\\'") && esc(value).contains("\\\""))
        let newInner = "Größe \"groß\" l'été→https://kunde.test/ü"
        let expected = "a:1:{s:4:\"text\";\(ser(newInner))}"
        XCTAssertTrue(adapt(dump).contains("(9,'x','\(esc(expected))','yes')"))
        XCTAssertEqual(newInner.utf8.count, inner.utf8.count + 2)
    }

    func testNestedSerializedWidgetOption() {
        let widget = "a:2:{i:2;a:3:{s:5:\"title\";\(ser("Über uns"))s:4:\"text\";\(ser("<img src=\"https://www.kunde.de/a.jpg\">"))s:6:\"nested\";O:8:\"stdClass\":1:{s:3:\"url\";\(ser("https://kunde.de"))}}s:12:\"_multiwidget\";i:1;}"
        let mods = "a:1:{s:11:\"custom_logo\";\(ser(widget))}"   // serialisiert im serialisierten String
        let dump = options() + "INSERT INTO `wp_options` VALUES (9,'widget_text','\(esc(widget))','yes'),(10,'theme_mods_x','\(esc(mods))','yes');\n"
        let newWidget = "a:2:{i:2;a:3:{s:5:\"title\";\(ser("Über uns"))s:4:\"text\";\(ser("<img src=\"https://kunde.test/a.jpg\">"))s:6:\"nested\";O:8:\"stdClass\":1:{s:3:\"url\";\(ser("https://kunde.test"))}}s:12:\"_multiwidget\";i:1;}"
        let newMods = "a:1:{s:11:\"custom_logo\";\(ser(newWidget))}"
        let out = adapt(dump)
        XCTAssertTrue(out.contains("(9,'widget_text','\(esc(newWidget))','yes')"))
        XCTAssertTrue(out.contains("(10,'theme_mods_x','\(esc(newMods))','yes')"))
    }

    func testJSONEscapedAndURLEncodedInsideSerialized() {
        let json = "{\"url\":\"https:\\/\\/kunde.de\\/x\",\"enc\":\"https%3A%2F%2Fkunde.de%2Fy\"}"
        let value = "a:1:{s:4:\"data\";\(ser(json))}"
        let dump = options() + "INSERT INTO `wp_postmeta` VALUES (1,1,'_elementor_data','\(esc(value))');\n"
        let newJSON = "{\"url\":\"https:\\/\\/kunde.test\\/x\",\"enc\":\"https%3A%2F%2Fkunde.test%2Fy\"}"
        let expected = "a:1:{s:4:\"data\";\(ser(newJSON))}"
        // Im Dump werden die JSON-Backslashes MySQL-escaped (\\/).
        XCTAssertTrue(esc(value).contains("\\\\/"))
        XCTAssertTrue(adapt(dump).contains("'_elementor_data','\(esc(expected))');"))
    }

    func testSerializedValuesInMultiRowInsertWithPrefixChange() {
        let v1 = "a:1:{i:0;\(ser("https://kunde.de/a"))}"
        let v2 = "a:1:{i:0;\(ser("kein Link"))}"
        let v3 = "a:1:{s:1:\"u\";\(ser("https://www.kunde.de/b?x='1'"))}"
        let dump = options("alt_") + "INSERT INTO `alt_postmeta` VALUES (1,1,'a','\(esc(v1))'),(2,1,'b','\(esc(v2))'),\n(3,1,'c','\(esc(v3))');\n"
        let out = adapt(dump, prefix: "wp_", url: "http://kunde.test")
        let n1 = "a:1:{i:0;\(ser("http://kunde.test/a"))}"
        let n3 = "a:1:{s:1:\"u\";\(ser("http://kunde.test/b?x='1'"))}"
        XCTAssertTrue(out.contains("INSERT INTO `wp_postmeta` VALUES (1,1,'a','\(esc(n1))'),(2,1,'b','\(esc(v2))'),\n(3,1,'c','\(esc(n3))');"))
    }

    func testSubdirectorySiteURLKeepsSubfolder() {
        let a = SQLImportAdapter.analyze(options(site: "https://kunde.de/wp", home: "https://kunde.de"))
        let plan = SQLImportAdapter.Plan(analysis: a, newPrefix: "wp_", newURL: "https://kunde.test")
        XCTAssertEqual(plan.urls.map(\.new), ["https://kunde.test/wp", "https://kunde.test"])
    }

    // MARK: Nichts zu tun

    func testNoOpWhenPrefixAndURLMatch() {
        let dump = options() + "INSERT INTO `wp_posts` VALUES (1,'https://kunde.test/x','a\\tb');\n"
        let plan = SQLImportAdapter.Plan(analysis: SQLImportAdapter.analyze(dump), newPrefix: "wp_", newURL: "https://kunde.de/")
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(SQLImportAdapter.rewrite(dump, plan: plan), dump)
    }

    func testUnchangedLiteralsKeepTheirOriginalBytes() {
        // Escape-Varianten anderer Tools (\t, '') bleiben byte-genau, wenn nichts ersetzt wird.
        let dump = options() + "INSERT INTO `wp_posts` VALUES (1,'a\\tb','it''s','\\_x');\n"
        let out = adapt(dump)
        XCTAssertTrue(out.contains("VALUES (1,'a\\tb','it''s','\\_x');"))
    }

    func testFileRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sqladapter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("in.sql"), dest = dir.appendingPathComponent("out.sql")
        let dump = options("old_")
        try dump.write(to: source, atomically: true, encoding: .utf8)
        let analysis = try SQLImportAdapter.analyze(file: source)
        let plan = SQLImportAdapter.Plan(analysis: analysis, newPrefix: "wp_", newURL: "https://kunde.test")
        // Der Server kennt utf8mb4_unicode_ci nicht → Kollation wird wie beim .wpress-Import ersetzt.
        let changed = try SQLImportAdapter.rewrite(source: source, destination: dest, plan: plan,
                                                   supportedCollations: ["utf8mb4_unicode_520_ci"])
        let out = try String(contentsOf: dest, encoding: .utf8)
        let expected = adapt(dump, prefix: "wp_")
            .replacingOccurrences(of: "COLLATE=utf8mb4_unicode_ci", with: "COLLATE=utf8mb4_unicode_520_ci")
        XCTAssertEqual(out, expected)
        XCTAssertTrue(out.contains("CREATE TABLE `wp_options`"))
        XCTAssertTrue(out.contains("'siteurl','https://kunde.test'"))
        XCTAssertGreaterThan(changed, 0)
    }

    func testConfiguredTablePrefix() {
        XCTAssertEqual(WordPressSite.tablePrefix(wpConfig: "<?php\n$table_prefix = 'abc_';\n"), "abc_")
        XCTAssertNil(WordPressSite.tablePrefix(wpConfig: "<?php\n// $table_prefix = 'abc_';\n"))
    }
}
