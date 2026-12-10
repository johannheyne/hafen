import XCTest
@testable import Hafen

/// Erkennung von WordPress/Multisite und Filter für Multisite-Domains.
final class WordPressSiteTests: XCTestCase {
    static let single = """
    # BEGIN WordPress
    <IfModule mod_rewrite.c>
    RewriteEngine On
    RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]
    RewriteBase /
    RewriteRule ^index\\.php$ - [L]
    RewriteCond %{REQUEST_FILENAME} !-f
    RewriteCond %{REQUEST_FILENAME} !-d
    RewriteRule . /index.php [L]
    </IfModule>
    # END WordPress
    """

    static let subdirectory = """
    RewriteEngine On
    RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]
    RewriteBase /
    RewriteRule ^index\\.php$ - [L]

    # add a trailing slash to /wp-admin
    RewriteRule ^([_0-9a-zA-Z-]+/)?wp-admin$ $1wp-admin/ [R=301,L]

    RewriteCond %{REQUEST_FILENAME} -f [OR]
    RewriteCond %{REQUEST_FILENAME} -d
    RewriteRule ^ - [L]
    RewriteRule ^([_0-9a-zA-Z-]+/)?(wp-(content|admin|includes).*) $2 [L]
    RewriteRule ^([_0-9a-zA-Z-]+/)?(.*\\.php)$ $2 [L]
    RewriteRule . index.php [L]
    """

    static let subdomain = """
    RewriteEngine On
    RewriteBase /
    RewriteRule ^index\\.php$ - [L]
    RewriteRule ^wp-admin$ wp-admin/ [R=301,L]
    RewriteCond %{REQUEST_FILENAME} -f [OR]
    RewriteCond %{REQUEST_FILENAME} -d
    RewriteRule ^ - [L]
    RewriteRule ^(wp-(content|admin|includes).*) $1 [L]
    RewriteRule ^(.*\\.php)$ $1 [L]
    RewriteRule . index.php [L]
    """

    func testDetectsFromHtaccess() {
        XCTAssertEqual(WordPressSite.detect(htaccess: Self.single, wpConfig: nil)?.mode, .wordpress)
        XCTAssertEqual(WordPressSite.detect(htaccess: Self.subdirectory, wpConfig: nil)?.mode, .multisiteSubdirectory)
        XCTAssertEqual(WordPressSite.detect(htaccess: Self.subdomain, wpConfig: nil)?.mode, .multisiteSubdomain)
        XCTAssertNil(WordPressSite.detect(htaccess: "Options -Indexes\n", wpConfig: nil))
        XCTAssertNil(WordPressSite.detect(htaccess: nil, wpConfig: nil))
    }

    func testRewriteBase() {
        let htaccess = Self.single.replacingOccurrences(of: "RewriteBase /", with: "RewriteBase /blog")
        XCTAssertEqual(WordPressSite.detect(htaccess: htaccess, wpConfig: nil)?.base, "/blog/")
        XCTAssertEqual(WordPressSite.normalizedBase("/"), "/")
        XCTAssertEqual(WordPressSite.normalizedBase("wp/sub/"), "/wp/sub/")
    }

    func testWpConfigWinsAndProvidesDatabase() {
        let config = """
        <?php
        define( 'DB_NAME', 'kunde_db' );
        $table_prefix = 'xy_';
        // define( 'SUBDOMAIN_INSTALL', true );
        define( 'WP_ALLOW_MULTISITE', true );
        define( 'MULTISITE', true );
        define('SUBDOMAIN_INSTALL', false);
        """
        let info = WordPressSite.detect(htaccess: Self.single, wpConfig: config)
        XCTAssertEqual(info, WordPressInfo(mode: .multisiteSubdirectory, base: "/", tablePrefix: "xy_", dbName: "kunde_db"))

        let sub = config.replacingOccurrences(of: "define('SUBDOMAIN_INSTALL', false);", with: "define(\"SUBDOMAIN_INSTALL\", true);")
        XCTAssertEqual(WordPressSite.detect(htaccess: nil, wpConfig: sub)?.mode, .multisiteSubdomain)

        // Nur WP_ALLOW_MULTISITE (Netzwerk noch nicht eingerichtet) = normale Installation.
        let plain = "<?php\ndefine( 'WP_ALLOW_MULTISITE', true );\n// define('MULTISITE', true);\n"
        XCTAssertEqual(WordPressSite.detect(htaccess: nil, wpConfig: plain), WordPressInfo(mode: .wordpress))
    }

    func testResolve() {
        let info = WordPressInfo(mode: .multisiteSubdomain, base: "/wp/")
        XCTAssertEqual(WordPressSite.resolve(mode: .automatic, info: info), RewriteRules(mode: .multisiteSubdomain, base: "/wp/"))
        XCTAssertNil(WordPressSite.resolve(mode: .automatic, info: nil))
        XCTAssertNil(WordPressSite.resolve(mode: .none, info: info))
        XCTAssertEqual(WordPressSite.resolve(mode: .multisiteSubdirectory, info: nil), RewriteRules(mode: .multisiteSubdirectory))
        XCTAssertEqual(WordPressSite.resolve(mode: .wordpress, info: info), RewriteRules(mode: .wordpress, base: "/wp/"))
    }

    func testAcceptedDomainsOnlySubdomainsOfProject() {
        let r = WordPressSite.acceptedDomains(
            found: ["kunde.test", "Shop.Kunde.test", "blog.kunde.test:8080", "kunde.de", "evilkunde.test", "a.b.kunde.test", " "],
            projectDomains: ["kunde.test"])
        XCTAssertEqual(r.accepted, ["a.b.kunde.test", "blog.kunde.test", "shop.kunde.test"])
        XCTAssertEqual(r.ignored, ["evilkunde.test", "kunde.de"])
    }

    func testLoadReadsFilesFromDocumentRoot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HafenWP-\(UUID().uuidString)")
        let root = dir.appendingPathComponent("public")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.subdirectory.write(to: root.appendingPathComponent(".htaccess"), atomically: true, encoding: .utf8)
        // wp-config.php eine Ebene über dem Document Root – zählt nur, wenn WordPress im Document Root liegt.
        try "<?php define('DB_NAME', 'oben');".write(to: dir.appendingPathComponent("wp-config.php"), atomically: true, encoding: .utf8)
        XCTAssertNil(WordPressSite.load(documentRoot: root.path)?.dbName)
        XCTAssertNil(WordPressSite.load(documentRoot: dir.appendingPathComponent("nachbar").path))
        try "<?php".write(to: root.appendingPathComponent("wp-settings.php"), atomically: true, encoding: .utf8)
        let info = WordPressSite.load(documentRoot: root.path)
        XCTAssertEqual(info?.mode, .multisiteSubdirectory)
        XCTAssertEqual(info?.dbName, "oben")
    }

    func testProjectDecodesWithoutNewKeysAndServedDomains() throws {
        let json = #"{"name":"P","domains":["p.test"],"documentRoot":"/tmp"}"#
        var p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(p.rewriteMode, .automatic)
        XCTAssertEqual(p.multisiteDomains, [])
        p.multisiteDomains = ["a.p.test", "p.test"]
        XCTAssertEqual(p.servedDomains, ["p.test", "a.p.test"])
        let roundTrip = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(roundTrip.multisiteDomains, ["a.p.test", "p.test"])
        let unknown = #"{"name":"P","documentRoot":"/tmp","rewriteMode":"futureMode"}"#
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: Data(unknown.utf8)).rewriteMode, .automatic)
    }

    // MARK: wp-config.php aktualisieren

    private let newDB = DatabaseInfo(name: "neu_db", user: "neu_user", password: "pw")

    func testUpdatesCredentialsInBothQuoteStyles() {
        let config = "<?php\ndefine('DB_NAME', 'alt');\ndefine( \"DB_USER\", \"root\" );\ndefine('DB_PASSWORD','x');\ndefine('DB_HOST', 'db.example.com');\n$table_prefix = 'wp_';\n"
        let out = WordPressSite.updatingDatabaseCredentials(in: config, database: newDB)
        XCTAssertEqual(out, "<?php\ndefine('DB_NAME', 'neu_db');\ndefine( \"DB_USER\", 'neu_user' );\ndefine('DB_PASSWORD','pw');\ndefine('DB_HOST', 'localhost');\n$table_prefix = 'wp_';\n")
    }

    func testUpdateHandlesWhitespaceVariants() {
        let config = "define(\t'DB_NAME' ,   'alt'  );\n  define('DB_USER',\"a\");"
        let out = WordPressSite.updatingDatabaseCredentials(in: config, database: newDB)
        XCTAssertEqual(out, "define(\t'DB_NAME' ,   'neu_db'  );\n  define('DB_USER','neu_user');")
    }

    func testUpdateLeavesCommentedLinesAlone() {
        let config = "// define('DB_NAME', 'kommentar');\n# define('DB_USER', 'kommentar');\n/* x */\ndefine('DB_NAME', 'alt');\n"
        let out = WordPressSite.updatingDatabaseCredentials(in: config, database: newDB)
        XCTAssertEqual(out, "// define('DB_NAME', 'kommentar');\n# define('DB_USER', 'kommentar');\n/* x */\ndefine('DB_NAME', 'neu_db');\n")
    }

    func testUpdateEscapesSpecialCharactersInPassword() {
        let db = DatabaseInfo(name: "n", user: "u", password: #"a'b\c"#)
        let out = WordPressSite.updatingDatabaseCredentials(in: "define('DB_NAME','alt');\ndefine('DB_PASSWORD', 'it\\'s');", database: db)
        XCTAssertEqual(out, #"define('DB_NAME','n');"# + "\n" + #"define('DB_PASSWORD', 'a\'b\\c');"#)
    }

    func testUpdateReturnsNilWithoutDBNameOrChange() {
        XCTAssertNil(WordPressSite.updatingDatabaseCredentials(in: "define('DB_USER', 'x');", database: newDB))
        XCTAssertNil(WordPressSite.updatingDatabaseCredentials(in: "// define('DB_NAME', 'x');", database: newDB))
        XCTAssertNil(WordPressSite.updatingDatabaseCredentials(
            in: "define('DB_NAME', 'neu_db');\ndefine('DB_USER', 'neu_user');\ndefine('DB_PASSWORD', 'pw');\ndefine('DB_HOST', 'localhost');", database: newDB))
    }

    func testUpdateKeepsRestOfFile() {
        let config = WordPressCore.wpConfig(database: DatabaseInfo(name: "a", user: "b", password: "c"), tablePrefix: "xy_")
        let out = WordPressSite.updatingDatabaseCredentials(in: config, database: newDB)
        XCTAssertNotNil(out)
        XCTAssertEqual(out?.replacingOccurrences(of: "neu_db", with: "a").replacingOccurrences(of: "neu_user", with: "b").replacingOccurrences(of: "'pw'", with: "'c'"), config)
    }
}
