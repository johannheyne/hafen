import XCTest
@testable import Hafen

final class WPressImportTests: XCTestCase {
    func testWPConfig() {
        let salts = Dictionary(uniqueKeysWithValues: WordPressCore.saltKeys.map { ($0, "salt-\($0)") })
        let db = DatabaseInfo(name: "kunde", user: "kunde", password: "pa'ss\\word")
        let c = WordPressCore.wpConfig(database: db, tablePrefix: "wp_", salts: salts)
        XCTAssertTrue(c.hasPrefix("<?php"))
        XCTAssertTrue(c.contains("define( 'DB_NAME', 'kunde' );"))
        XCTAssertTrue(c.contains("define( 'DB_PASSWORD', 'pa\\'ss\\\\word' );"))
        XCTAssertTrue(c.contains("define( 'DB_HOST', 'localhost' );"))
        XCTAssertTrue(c.contains("define( 'DB_CHARSET', 'utf8mb4' );"))
        XCTAssertTrue(c.contains("define( 'AUTH_KEY', 'salt-AUTH_KEY' );"))
        XCTAssertTrue(c.contains("$table_prefix = 'wp_';"))
        XCTAssertTrue(c.contains("require_once ABSPATH . 'wp-settings.php';"))
    }

    func testRandomSalt() {
        let s = WordPressCore.randomSalt()
        XCTAssertEqual(s.count, 64)
        XCTAssertFalse(s.contains("'"))
        XCTAssertFalse(s.contains("\\"))
        XCTAssertNotEqual(s, WordPressCore.randomSalt())
    }

    func testVersionValidation() {
        XCTAssertEqual(WordPressCore.validVersion("6.4.3"), "6.4.3")
        XCTAssertEqual(WordPressCore.validVersion("6.5"), "6.5")
        XCTAssertEqual(WordPressCore.validVersion("6.5-beta1"), "6.5-beta1")
        XCTAssertEqual(WordPressCore.validVersion("7.2-RC4"), "7.2-RC4")
        XCTAssertNil(WordPressCore.validVersion("7.3-alpha-61234"))
        XCTAssertNil(WordPressCore.validVersion("../x"))
        XCTAssertNil(WordPressCore.validVersion(nil))
    }

    func testSerializedArray() {
        XCTAssertEqual(WPressImport.serializedStringArray([]), "a:0:{}")
        XCTAssertEqual(WPressImport.serializedStringArray(["a/b.php", "c.php"]),
                       "a:2:{i:0;s:7:\"a/b.php\";i:1;s:5:\"c.php\";}")
        // Länge in Bytes (Umlaut = 2 Bytes)
        XCTAssertEqual(WPressImport.serializedStringArray(["ü/x.php"]), "a:1:{i:0;s:8:\"ü/x.php\";}")
    }

    func testPluginFiltering() {
        let existing: Set<String> = ["a/a.php", "wps-hide-login/wps-hide-login.php",
                                     "really-simple-ssl/rlrsssl-really-simple-ssl.php", "single.php"]
        let input = ["a/a.php", "gone/gone.php", "wps-hide-login/wps-hide-login.php",
                     "really-simple-ssl/rlrsssl-really-simple-ssl.php", "single.php", "a/a.php"]
        XCTAssertEqual(WPressImport.activePlugins(input, https: true, exists: existing.contains),
                       ["a/a.php", "really-simple-ssl/rlrsssl-really-simple-ssl.php", "single.php"])
        XCTAssertEqual(WPressImport.activePlugins(input, https: false, exists: existing.contains),
                       ["a/a.php", "single.php"])
    }

    func testFolderEmpty() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("wpress-empty-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        XCTAssertTrue(WPressImport.isFolderEmpty(dir))   // existiert nicht
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertTrue(WPressImport.isFolderEmpty(dir))
        fm.createFile(atPath: dir.appendingPathComponent(".DS_Store").path, contents: Data())
        XCTAssertTrue(WPressImport.isFolderEmpty(dir))
        fm.createFile(atPath: dir.appendingPathComponent("x.txt").path, contents: Data())
        XCTAssertFalse(WPressImport.isFolderEmpty(dir))
    }

    func testTablePrefixAndMajorMinor() {
        XCTAssertEqual(WPressImport.tablePrefix("wp_"), "wp_")
        XCTAssertEqual(WPressImport.tablePrefix("abc9_"), "abc9_")
        XCTAssertEqual(WPressImport.tablePrefix("wp-`;"), "wp_")
        XCTAssertEqual(WPressImport.tablePrefix(nil), "wp_")
        XCTAssertEqual(WPressImport.majorMinor("8.2.10"), "8.2")
        XCTAssertNil(WPressImport.majorMinor("8"))
    }

    func testPostImportStatements() {
        let s = WPressImport.postImportStatements(database: "db", prefix: "wp_", plugins: ["a/a.php"],
                                                  template: "t", stylesheet: "it's")
        XCTAssertTrue(s[0].contains("`db`.`wp_options`"))
        XCTAssertTrue(s[0].contains("'a:1:{i:0;s:7:\\\"a/a.php\\\";}'") == false)  // keine Doppel-Maskierung des Inhalts
        XCTAssertTrue(s[2].contains("'it\\'s'"))
        XCTAssertTrue(s.last!.contains("rewrite_rules"))
        XCTAssertEqual(s.count, 5)
    }
}
