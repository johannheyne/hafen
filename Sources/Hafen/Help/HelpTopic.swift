import Foundation

/// Ein Baustein eines Hilfeartikels. Texte dürfen Inline-Markdown enthalten (**fett**, `Code`).
enum HelpBlock: Hashable {
    case paragraph(String)
    case bullet(String)
    case heading(String)
    /// Befehle oder Dateiausschnitte: dicktengleich, unverändert (kein Markdown) und nicht übersetzt.
    /// `caption`: optional ein Dateiname bzw. Pfad über dem Block.
    case code(String, caption: String? = nil)

    /// Text für Suche und Prüfungen (bei Code: Bildunterschrift und Code).
    var text: String {
        switch self {
        case .paragraph(let t), .bullet(let t), .heading(let t): return t
        case .code(let code, let caption): return [caption, code].compactMap { $0 }.joined(separator: "\n")
        }
    }

    /// Code-Blöcke enthalten kein Markdown.
    var isCode: Bool {
        if case .code = self { return true }
        return false
    }
}

/// Ein Hilfethema: erscheint im Popover eines Info-Buttons und als Artikel im Hilfefenster.
/// Die Kennung (`HelpTopic.ID`) steht zusammen mit den Inhalten in HelpCatalog.swift.
struct HelpTopic: Identifiable, Hashable {
    let id: ID
    let title: String
    /// Kurzfassung (Anfang des Popovers und erster Absatz des Artikels).
    let summary: String
    /// Ausführliche Erklärung.
    let blocks: [HelpBlock]
    /// „Siehe auch“.
    let related: [ID]

    /// Gesamter Text für die Suche (Titel, Kurzfassung, alle Absätze und Code-Blöcke).
    var searchableText: String {
        ([title, summary] + blocks.map(\.text)).joined(separator: "\n")
    }
}

/// Ein Kapitel des Inhaltsverzeichnisses.
struct HelpChapter: Identifiable, Hashable {
    let id: String
    let title: String
    let topics: [HelpTopic]
}

/// Zentraler Katalog aller Hilfethemen (Inhalte in HelpCatalog.swift).
enum HelpCatalog {
    static let chapters: [HelpChapter] = makeChapters()

    private static let topicsByID: [HelpTopic.ID: HelpTopic] = {
        var result: [HelpTopic.ID: HelpTopic] = [:]
        for topic in chapters.flatMap(\.topics) where result[topic.id] == nil { result[topic.id] = topic }
        return result
    }()

    static func topic(_ id: HelpTopic.ID) -> HelpTopic? { topicsByID[id] }

    /// Kapitel, zu dem ein Thema gehört.
    static func chapter(of id: HelpTopic.ID) -> HelpChapter? {
        chapters.first { $0.topics.contains { $0.id == id } }
    }

    // MARK: Suche

    /// Vergleichsform: ohne Groß-/Kleinschreibung und Akzente („Über“ → „uber“).
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Passt der Text zur Suche? Mehrere Wörter: alle müssen vorkommen. Leere Suche passt immer.
    static func matches(_ query: String, in text: String) -> Bool {
        let terms = normalized(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let haystack = normalized(text)
        return terms.allSatisfy { haystack.contains($0) }
    }

    /// Kapitel mit den Themen, die zur Suche passen (Titel und Text); Kapitel ohne Treffer entfallen.
    static func search(_ query: String, in chapters: [HelpChapter] = chapters) -> [HelpChapter] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return chapters }
        return chapters.compactMap { chapter in
            let hits = chapter.topics.filter { matches(query, in: $0.searchableText) }
            return hits.isEmpty ? nil : HelpChapter(id: chapter.id, title: chapter.title, topics: hits)
        }
    }
}

/// Steuert das Hilfefenster: gewähltes Thema und Suchtext. Info-Buttons wählen hierüber ein Thema aus,
/// bevor sie das Fenster öffnen.
@MainActor
final class HelpNavigator: ObservableObject {
    @Published var selection: HelpTopic.ID? = .overview
    @Published var searchText = ""

    /// Zeigt ein Thema (eine laufende Suche wird verworfen, damit es im Inhaltsverzeichnis sichtbar ist).
    func show(_ id: HelpTopic.ID) {
        if !HelpCatalog.matches(searchText, in: HelpCatalog.topic(id)?.searchableText ?? "") { searchText = "" }
        selection = id
    }
}
