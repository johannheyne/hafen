import XCTest
@testable import Hafen

/// Kapitel „Unter der Haube“: Die Code-Ausschnitte müssen zu den echten Generatoren passen,
/// damit die Hilfe nicht vom tatsächlichen Verhalten abweicht.
final class HelpInternalsTests: XCTestCase {
    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private let exampleHafen = "/Users/you/Library/Application Support/Hafen"

    private func topic(_ id: HelpTopic.ID) throws -> HelpTopic {
        try XCTUnwrap(HelpCatalog.topic(id))
    }

    /// Alle Code-Blöcke eines Themas.
    private func codeBlocks(_ id: HelpTopic.ID) throws -> [(code: String, caption: String?)] {
        try topic(id).blocks.compactMap { block in
            if case .code(let code, let caption) = block { return (code, caption) }
            return nil
        }
    }

    private func codeBlock(_ id: HelpTopic.ID, caption: String) throws -> String {
        try XCTUnwrap(codeBlocks(id).first { $0.caption == caption }?.code, "\(id): kein Block \(caption)")
    }

    /// Zeilen ohne Einrückung (Hilfe: Leerzeichen, Generator: Tabs).
    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Jede Zeile des Ausschnitts (außer gekürzten „…“-Zeilen) kommt in der erzeugten Datei vor – in derselben Reihenfolge.
    private func assertExcerpt(_ excerpt: String, matches generated: String, file: StaticString = #filePath, line: UInt = #line) {
        let actual = lines(generated)
        var index = 0
        for expected in lines(excerpt) where !expected.contains("…") {
            guard let found = actual[index...].firstIndex(of: expected) else {
                XCTFail("Zeile fehlt bzw. steht an anderer Stelle in der erzeugten Datei: \(expected)", file: file, line: line)
                return
            }
            index = found + 1
        }
    }

    private func exampleProjects() -> (client: Project, shop: Project) {
        let client = Project(name: "Client", domains: ["client.test", "www.client.test"],
                             documentRoot: "/Users/you/Sites/client/public", phpVersion: "8.3")
        var shop = Project(name: "Shop", domains: ["shop.test", "www.shop.test"],
                           documentRoot: "/Users/you/Sites/shop", phpVersion: "8.3")
        shop.backend = .apache
        return (client, shop)
    }

    // MARK: Struktur

    func testChapterIsLastAndEveryTopicShowsCode() throws {
        let chapter = try XCTUnwrap(HelpCatalog.chapters.last)
        XCTAssertEqual(chapter.id, "internals")
        XCTAssertEqual(chapter.topics.count, 12)
        for topic in chapter.topics {
            XCTAssertTrue(topic.blocks.contains(where: \.isCode), "\(topic.id): kein Code-Block")
        }
    }

    func testCodeBlocksAreNotEmptyAndUseSpacesForIndentation() throws {
        for topic in HelpCatalog.chapters.flatMap(\.topics) {
            for block in topic.blocks {
                guard case .code(let code, let caption) = block else { continue }
                XCTAssertFalse(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(topic.id): leerer Code")
                XCTAssertFalse(code.contains("\t"), "\(topic.id): Tabulator im Code-Block")
                XCTAssertFalse(code.hasSuffix("\n"), "\(topic.id): Leerzeile am Ende des Code-Blocks")
                if let caption { XCTAssertFalse(caption.isEmpty) }
            }
        }
    }

    func testRelatedTopicsLinkBothWays() throws {
        let pairs: [(HelpTopic.ID, HelpTopic.ID)] = [
            (.overview, .internalsOverview), (.caddy, .internalsCaddy), (.apache, .internalsApache),
            (.phpVersions, .internalsPHP), (.databaseServer, .internalsDatabase), (.hostsFile, .internalsHosts),
            (.certificate, .internalsCertificates), (.logs, .internalsLogs), (.uninstallComponents, .internalsOwnSetup),
        ]
        for (existing, inner) in pairs {
            XCTAssertTrue(try topic(existing).related.contains(inner), "\(existing) → \(inner) fehlt")
        }
        XCTAssertTrue(try topic(.internalsCaddy).related.contains(.caddy))
        XCTAssertTrue(try topic(.internalsDatabase).related.contains(.databaseServer))
    }

    // MARK: Suche

    func testSearchFindsTextThatOnlyAppearsInCode() {
        // „max_spare_servers“ steht nur im php-fpm.conf-Ausschnitt.
        let hits = HelpCatalog.search("max_spare_servers").flatMap(\.topics).map(\.id)
        XCTAssertEqual(hits, [.internalsPHP])
        XCTAssertTrue(HelpCatalog.search("add-trusted-cert").flatMap(\.topics).contains { $0.id == .internalsCertificates })
        XCTAssertTrue(HelpCatalog.search("mysqladmin shutdown").flatMap(\.topics).contains { $0.id == .internalsDatabase })
    }

    func testSearchFindsCaption() {
        let chapter = HelpChapter(id: "t", title: "T", topics: [
            HelpTopic(id: .overview, title: "A", summary: "B", blocks: [.code("x", caption: "zzcaption.conf")], related: []),
        ])
        XCTAssertEqual(HelpCatalog.search("zzcaption", in: [chapter]).first?.topics.map(\.id), [.overview])
    }

    // MARK: Ausschnitte gegen die Generatoren

    func testCaddyfileExcerptMatchesGenerator() throws {
        let (client, shop) = exampleProjects()
        let generated = CaddyService.caddyfile(projects: [client, shop], phpInstalled: ["8.3": "8.3.14"],
                                               adminer: AdminerSite(port: 8090, phpVersion: "8.3"),
                                               apacheInstalled: true, lanAccess: false)
            .replacingOccurrences(of: home, with: "/Users/you")
        assertExcerpt(try codeBlock(.internalsCaddy, caption: "~/Library/Application Support/Hafen/Caddyfile"),
                      matches: generated)
    }

    func testPHPFPMExcerptMatchesGenerator() throws {
        let generated = PHPService.config(version: "8.3", sendmailPath: "/opt/homebrew/bin/mailpit sendmail -S 127.0.0.1:1025")
            .replacingOccurrences(of: home, with: "/Users/you")
        let excerpt = try codeBlock(.internalsPHP, caption: "~/Library/Application Support/Hafen/php/8.3/php-fpm.conf")
        assertExcerpt(excerpt, matches: generated)
        XCTAssertEqual(lines(excerpt), lines(generated), "php-fpm.conf wird vollständig gezeigt")
        XCTAssertTrue(MailpitService.sendmailPath.hasSuffix("/bin/mailpit sendmail -S 127.0.0.1:1025"))
    }

    func testPHPFPMWithoutMailpitHasNoSendmailPath() {
        XCTAssertFalse(PHPService.config(version: "8.3", sendmailPath: nil).contains("sendmail_path"))
    }

    func testApacheExcerptMatchesGenerator() throws {
        let (_, shop) = exampleProjects()
        let generated = ApacheService.config(projects: [shop], phpInstalled: ["8.3": "8.3.14"],
                                             serverRoot: "/opt/homebrew/opt/httpd",
                                             mimeTypes: "/opt/homebrew/etc/httpd/mime.types",
                                             runDir: exampleHafen + "/run", errorLog: exampleHafen + "/logs/apache-error.log")
        assertExcerpt(try codeBlock(.internalsApache, caption: "~/Library/Application Support/Hafen/apache/httpd.conf"),
                      matches: generated)
    }

    func testHostsExcerptMatchesGenerator() throws {
        let generated = HostsService.render(current: "", domains: ["client.test", "www.client.test"])
        let normalize: (String) -> String = { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let excerpt = Set(lines(try codeBlock(.internalsHosts, caption: "/etc/hosts")).map(normalize))
        for line in lines(generated) {
            XCTAssertTrue(excerpt.contains(normalize(line)), "Zeile fehlt im hosts-Ausschnitt: \(line)")
        }
    }

    func testStartCommandsMatchArguments() throws {
        let code = try codeBlocks(.internalsDatabase).map(\.code).joined(separator: "\n")
            .replacingOccurrences(of: "\"", with: "")
        let mysql = DatabaseServer.mysql
        for arg in mysql.serverArguments(port: 3306) {
            let shown = arg.replacingOccurrences(of: mysql.home, with: "$H/mysql-dist/8.4.13.1")
                .replacingOccurrences(of: Paths.base.path, with: "$H")
            XCTAssertTrue(code.contains(shown), "Datenbank-Argument fehlt in der Hilfe: \(shown)")
        }

        let run = try codeBlocks(.internalsRunWithoutHafen).map(\.code).joined(separator: "\n")
        XCTAssertTrue(run.contains(MailpitService.runArguments.joined(separator: " ")))
        XCTAssertTrue(run.contains("-F -y \"$H/php/8.3/php-fpm.conf\" " + PHPService.fpmArguments(
            config: URL(fileURLWithPath: "/x"), xdebug: false).dropFirst(3).joined(separator: " ")))
        XCTAssertTrue(run.contains("--config \"$H/Caddyfile\" --adapter caddyfile"))
        XCTAssertEqual(CaddyService.runArguments.dropFirst(3).last, "caddyfile")
        XCTAssertTrue(run.contains("-f \"$H/apache/httpd.conf\""))

        let xdebug = try codeBlocks(.internalsPHP).map(\.code).joined(separator: "\n")
        let options = PHPService.fpmArguments(config: URL(fileURLWithPath: "/x"), xdebug: true).dropFirst(3)
        for pair in stride(from: options.startIndex, to: options.endIndex, by: 2) {
            XCTAssertTrue(xdebug.contains("-d \(options[pair + 1])"), "Xdebug-Option fehlt: \(options[pair + 1])")
        }
    }

    func testDatabaseSQLMatchesGenerator() throws {
        // createDatabase verwendet für MySQL mysql_native_password; die Hilfe zeigt dieselben Zeilen.
        let code = try codeBlocks(.internalsDatabase).map(\.code).joined(separator: "\n")
        XCTAssertTrue(code.contains("CREATE DATABASE IF NOT EXISTS `client` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"))
        XCTAssertTrue(code.contains("IDENTIFIED WITH mysql_native_password BY"))
        XCTAssertTrue(code.contains("--single-transaction --routines --triggers --events"))
    }
}
