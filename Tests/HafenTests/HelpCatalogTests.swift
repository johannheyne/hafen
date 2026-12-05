import XCTest
@testable import Hafen

/// Hilfe: Katalog vollständig und konsistent, Suche, Einstellung für die Info-Buttons.
final class HelpCatalogTests: XCTestCase {
    private var allTopics: [HelpTopic] { HelpCatalog.chapters.flatMap(\.topics) }

    func testTopicIDsAreUnique() {
        let ids = allTopics.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Ein Thema steht mehrfach im Katalog")
        XCTAssertEqual(Set(HelpCatalog.chapters.map(\.id)).count, HelpCatalog.chapters.count, "Doppelte Kapitel-IDs")
    }

    func testEveryTopicIsInExactlyOneChapter() {
        for id in HelpTopic.ID.allCases {
            let count = HelpCatalog.chapters.filter { $0.topics.contains { $0.id == id } }.count
            XCTAssertEqual(count, 1, "\(id) steht in \(count) Kapiteln")
            XCTAssertNotNil(HelpCatalog.topic(id), "\(id) fehlt")
        }
    }

    func testTextsAreNotEmpty() {
        for chapter in HelpCatalog.chapters {
            XCTAssertFalse(chapter.title.trimmingCharacters(in: .whitespaces).isEmpty)
            XCTAssertFalse(chapter.topics.isEmpty, "Kapitel \(chapter.id) ist leer")
        }
        for topic in allTopics {
            XCTAssertFalse(topic.title.trimmingCharacters(in: .whitespaces).isEmpty, "\(topic.id): Titel leer")
            XCTAssertFalse(topic.summary.trimmingCharacters(in: .whitespaces).isEmpty, "\(topic.id): Kurzfassung leer")
            XCTAssertFalse(topic.blocks.isEmpty, "\(topic.id): kein ausführlicher Text")
            for block in topic.blocks {
                XCTAssertFalse(block.text.trimmingCharacters(in: .whitespaces).isEmpty, "\(topic.id): leerer Absatz")
            }
        }
    }

    func testCrossReferencesPointToOtherExistingTopics() {
        let ids = Set(allTopics.map(\.id))
        for topic in allTopics {
            for related in topic.related {
                XCTAssertTrue(ids.contains(related), "\(topic.id) verweist auf fehlendes \(related)")
                XCTAssertNotEqual(related, topic.id, "\(topic.id) verweist auf sich selbst")
            }
            XCTAssertEqual(topic.related.count, Set(topic.related).count, "\(topic.id): doppelter Verweis")
        }
    }

    func testGettingStartedComesFirst() {
        XCTAssertEqual(HelpCatalog.chapters.first?.topics.first?.id, .overview)
    }

    func testMarkdownParses() {
        for topic in allTopics {
            for text in [topic.summary] + topic.blocks.filter { !$0.isCode }.map(\.text) {
                XCTAssertNoThrow(try AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)),
                                 "\(topic.id): Markdown fehlerhaft")
            }
        }
    }

    // MARK: Suche

    func testEmptySearchReturnsEverything() {
        XCTAssertEqual(HelpCatalog.search("  "), HelpCatalog.chapters)
    }

    func testSearchFindsTopicByWordInBodyText() {
        // „sendmail“ steht nur im Text des Themas Mailpit, nicht im Titel.
        let body = HelpCatalog.search("sendmail").flatMap(\.topics).map(\.id)
        XCTAssertTrue(body.contains(.mailpit), "Wort aus dem Text von Mailpit nicht gefunden")
        let title = HelpCatalog.search("xdebug").flatMap(\.topics).map(\.id)
        XCTAssertTrue(title.contains(.xdebug))
    }

    func testSearchIsCaseInsensitiveAndNeedsAllTerms() {
        XCTAssertTrue(HelpCatalog.search("CADDY CERTIFICATE").flatMap(\.topics).contains { $0.id == .certificate })
        XCTAssertTrue(HelpCatalog.search("caddy zzzqqq").isEmpty)
        XCTAssertTrue(HelpCatalog.search("xyznotinthehelp").isEmpty)
    }

    func testSearchIsDiacriticInsensitive() {
        XCTAssertTrue(HelpCatalog.matches("uber", in: "Über die Größe"))
        XCTAssertTrue(HelpCatalog.matches("GROßE", in: "über die größe"))
        XCTAssertTrue(HelpCatalog.matches("cafe", in: "Café"))
        XCTAssertFalse(HelpCatalog.matches("tee", in: "Café"))

        let chapter = HelpChapter(id: "test", title: "Test", topics: [
            HelpTopic(id: .overview, title: "Zertifikat", summary: "Kurz",
                      blocks: [.paragraph("Für alle Geräte im Netzwerk")], related: []),
        ])
        XCTAssertEqual(HelpCatalog.search("fur gerate", in: [chapter]).first?.topics.map(\.id), [.overview])
        XCTAssertTrue(HelpCatalog.search("fur drucker", in: [chapter]).isEmpty)
    }

    func testSearchKeepsOnlyMatchingTopicsPerChapter() {
        let result = HelpCatalog.search("Adminer")
        XCTAssertFalse(result.isEmpty)
        for chapter in result {
            XCTAssertFalse(chapter.topics.isEmpty)
            for topic in chapter.topics { XCTAssertTrue(HelpCatalog.matches("adminer", in: topic.searchableText)) }
        }
    }

    // MARK: Einstellung

    func testSettingsWithoutHelpKeyDecodeWithDefault() throws {
        let json = #"{"mysqlPort": 3307, "lanAccess": true}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.showHelpButtons)
        XCTAssertEqual(settings.mysqlPort, 3307)
        XCTAssertTrue(settings.lanAccess)
        XCTAssertTrue(AppSettings().showHelpButtons)
    }

    func testHelpSettingRoundTrips() throws {
        var settings = AppSettings()
        settings.showHelpButtons = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(decoded.showHelpButtons)
    }

    @MainActor
    func testNavigatorClearsSearchThatHidesTopic() {
        let navigator = HelpNavigator()
        navigator.searchText = "xyznotinthehelp"
        navigator.show(.adminer)
        XCTAssertEqual(navigator.selection, .adminer)
        XCTAssertEqual(navigator.searchText, "")

        navigator.searchText = "adminer"
        navigator.show(.adminerPort)
        XCTAssertEqual(navigator.searchText, "adminer", "Passende Suche bleibt stehen")
    }
}
