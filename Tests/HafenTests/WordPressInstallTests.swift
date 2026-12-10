import XCTest
@testable import Hafen

final class WordPressInstallTests: XCTestCase {
    func testGeneratedPasswordIsStrong() {
        let pw = WordPressInstall.generatePassword()
        XCTAssertEqual(pw.count, 20)
        XCTAssertTrue(pw.contains { $0.isLowercase })
        XCTAssertTrue(pw.contains { $0.isUppercase })
        XCTAssertTrue(pw.contains { $0.isNumber })
        XCTAssertTrue(pw.contains { !$0.isLetter && !$0.isNumber })
        XCTAssertFalse(pw.contains { $0 == "'" || $0 == "\"" || $0 == "\\" || $0 == " " })
        XCTAssertNotEqual(pw, WordPressInstall.generatePassword())
        XCTAssertEqual(WordPressInstall.generatePassword(length: 32).count, 32)
        XCTAssertEqual(WordPressInstall.generatePassword(length: 2).count, 4, "mindestens ein Zeichen je Gruppe")
    }

    func testDefaultSetupHasPassword() {
        let setup = WordPressSetup()
        XCTAssertEqual(setup.adminUser, "admin")
        XCTAssertEqual(setup.locale, "en_US")
        XCTAssertEqual(setup.adminPassword.count, 20)
    }

    func testPHPCLIPath() {
        XCTAssertEqual(WordPressInstall.phpCLI(forFPM: "/opt/homebrew/opt/php@8.3/sbin/php-fpm"), "/opt/homebrew/opt/php@8.3/bin/php")
        XCTAssertEqual(WordPressInstall.phpCLI(forFPM: "/usr/local/opt/php/sbin/php-fpm"), "/usr/local/opt/php/bin/php")
        XCTAssertNil(WordPressInstall.phpCLI(forFPM: "/usr/local/bin/php-fpm"))
        XCTAssertNil(WordPressInstall.phpCLI(forFPM: "/usr/local/opt/php/sbin/php-cgi"))
    }

    func testDefaultEmail() {
        XCTAssertEqual(WordPressInstall.defaultEmail(domains: ["client.test", "www.client.test"]), "admin@client.test")
        XCTAssertEqual(WordPressInstall.defaultEmail(domains: []), "admin@example.test")
    }

    func testResolvedFillsOnlyEmptyFields() {
        var setup = WordPressSetup(title: "  ", adminUser: "", adminPassword: "x", adminEmail: "", locale: "xx_XX")
        var r = WordPressInstall.resolved(setup, projectName: "Kunde ", domains: ["kunde.test"])
        XCTAssertEqual(r.title, "Kunde")
        XCTAssertEqual(r.adminUser, "admin")
        XCTAssertEqual(r.adminEmail, "admin@kunde.test")
        XCTAssertEqual(r.locale, "en_US")
        XCTAssertEqual(r.adminPassword, "x")

        setup = WordPressSetup(title: "Mein Blog", adminUser: "chef", adminPassword: "y", adminEmail: "a@b.de", locale: "de_DE")
        r = WordPressInstall.resolved(setup, projectName: "Kunde", domains: ["kunde.test"])
        XCTAssertEqual(r, setup)
    }

    func testValidation() {
        let ok = WordPressSetup(title: "T", adminUser: "admin user.1@x", adminPassword: "pw", adminEmail: "a@b.test")
        XCTAssertNil(WordPressInstall.validationError(ok))
        var bad = ok; bad.adminUser = "ad<min>"
        XCTAssertNotNil(WordPressInstall.validationError(bad))
        bad = ok; bad.adminPassword = ""
        XCTAssertNotNil(WordPressInstall.validationError(bad))
        bad = ok; bad.adminEmail = "no-at-sign"
        XCTAssertNotNil(WordPressInstall.validationError(bad))
    }

    func testTablePrefix() {
        var s = WordPressSetup(title: "T", adminUser: "admin", adminPassword: "pw", adminEmail: "a@b.test")
        XCTAssertEqual(s.tablePrefix, "wp_")
        s.tablePrefix = "  "
        XCTAssertEqual(WordPressInstall.resolved(s, projectName: "P", domains: []).tablePrefix, "wp_")
        s.tablePrefix = " site1_ "
        let r = WordPressInstall.resolved(s, projectName: "P", domains: [])
        XCTAssertEqual(r.tablePrefix, "site1_")
        XCTAssertNil(WordPressInstall.validationError(r))
        var bad = r; bad.tablePrefix = "wp-"
        XCTAssertNotNil(WordPressInstall.validationError(bad))
        bad.tablePrefix = "wp prefix_"
        XCTAssertNotNil(WordPressInstall.validationError(bad))
        bad.tablePrefix = String(repeating: "a", count: 21)
        XCTAssertNotNil(WordPressInstall.validationError(bad))
        bad.tablePrefix = String(repeating: "a", count: 20)
        XCTAssertNil(WordPressInstall.validationError(bad))
    }

    func testPHPArgumentsUseDatabaseSocket() {
        let socket = "/Users/x/Library/Application Support/Hafen/run/mysql.sock"
        let args = WordPressInstall.phpArguments(script: "/tmp/install.php", socket: socket)
        XCTAssertEqual(args.last, "/tmp/install.php")
        XCTAssertTrue(args.contains("mysqli.default_socket=\(socket)"))
        XCTAssertTrue(args.contains("pdo_mysql.default_socket=\(socket)"))
        // Dieselben Sockets wie in der php-fpm-Konfiguration.
        let fpm = PHPService.config(version: "8.3", sendmailPath: nil)
        XCTAssertTrue(fpm.contains("php_admin_value[mysqli.default_socket] = \"\(Paths.mysqlSocket.path)\""))
    }

    func testEnvironmentCarriesAllValues() {
        var project = Project(name: "Kunde", domains: ["kunde.test", "www.kunde.test"], documentRoot: "/x/kunde", phpVersion: "8.3")
        project.https = false
        let setup = WordPressSetup(title: "T'itle", adminUser: "u", adminPassword: "p$'\"", adminEmail: "e@x", locale: "de_DE")
        let env = WordPressInstall.environment(project: project, setup: setup)
        XCTAssertEqual(env["HAFEN_WP_ROOT"], "/x/kunde")
        XCTAssertEqual(env["HAFEN_WP_URL"], "http://kunde.test")
        XCTAssertEqual(env["HAFEN_WP_HOST"], "kunde.test")
        XCTAssertEqual(env["HAFEN_WP_HTTPS"], "0")
        XCTAssertEqual(env["HAFEN_WP_TITLE"], "T'itle")
        XCTAssertEqual(env["HAFEN_WP_PASSWORD"], "p$'\"")
        XCTAssertEqual(env["HAFEN_WP_LOCALE"], "de_DE")
        project.https = true
        XCTAssertEqual(WordPressInstall.environment(project: project, setup: setup)["HAFEN_WP_URL"], "https://kunde.test")
    }

    func testInstallerScript() {
        let s = WordPressInstall.installerScript
        XCTAssertTrue(s.hasPrefix("<?php"))
        for needle in ["define('WP_INSTALLING', true);", "wp-load.php", "wp-admin/includes/upgrade.php",
                       "wp_install($title, $user, $email, true, '', wp_slash($password), $loaded)",
                       "update_option('siteurl', $url);", "update_option('home', $url);",
                       "set_permalink_structure('/%postname%/')", "flush_rewrite_rules(",
                       "wp_download_language_pack($locale)", "update_option('WPLANG'",
                       WordPressInstall.successMarker, WordPressInstall.languageWarningMarker] {
            XCTAssertTrue(s.contains(needle), "fehlt: \(needle)")
        }
        // Alle Werte kommen aus der Umgebung.
        for key in WordPressInstall.environment(project: Project(name: "a", domains: ["a.test"], documentRoot: "/a", phpVersion: "8.3"),
                                                setup: WordPressSetup()).keys {
            XCTAssertTrue(s.contains("hafen_env('\(key)')"), "\(key) wird nicht gelesen")
        }
    }

    func testWPConfigCommentIsNeutral() {
        let c = WordPressCore.wpConfig(database: DatabaseInfo(name: "a", user: "a", password: "a"), tablePrefix: "wp_")
        XCTAssertFalse(c.contains("import"))
    }
}
