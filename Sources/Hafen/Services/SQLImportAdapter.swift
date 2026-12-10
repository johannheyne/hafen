import Foundation

// Anpassen eines einfachen SQL-Dumps beim Import in ein WordPress-Projekt:
// Tabellenpräfix des Dumps → `$table_prefix` des Projekts, alte Site-/Home-URL → Projekt-URL.
//
// Zwei Durchläufe über die Datei (beide streamend, Dumps können Hunderte MB groß sein):
// 1. `SQLImportAdapter.Analyzer` sammelt Tabellennamen (CREATE/DROP TABLE|VIEW, INSERT/REPLACE INTO) und
//    die Werte von `siteurl`/`home` aus allen `…options`-Tabellen. Präfix = `X`, für das `Xoptions` und
//    `Xposts` existieren.
// 2. `SQLImportAdapter.Rewriter` schreibt eine neue Datei: Bytes, die nicht angepasst werden, bleiben exakt
//    erhalten; ersetzt werden nur einzelne Token (Bezeichner bzw. Stringliterale).
//
// Heuristiken:
// - Tabellennamen werden nur als Bezeichner umbenannt (in Backticks oder unquotiert), nur in Statements, die
//   mit CREATE/DROP/ALTER/LOCK/INSERT/REPLACE/TRUNCATE/RENAME/UPDATE/DELETE beginnen (auch innerhalb von
//   ausführbaren Kommentaren `/*!40000 ALTER TABLE … */`), und nur, wenn der Name eine im Dump gefundene
//   Tabelle mit altem Präfix ist. Stringliterale (Daten) werden dabei nie verändert.
// - Daten, die vom Präfix abhängen: in `<alt>options` wird ein option_name, der genau `<alt>user_roles`
//   lautet, umbenannt; in `<alt>usermeta` jeder meta_key, der mit `<alt>` beginnt (capabilities, user_level,
//   user-settings …). Die Spalte ergibt sich aus der Spaltenliste des INSERT, sonst aus der Standardreihenfolge
//   von WordPress (option_name = 2., meta_key = 3. Spalte).
// - URLs werden in allen Stringliteralen von INSERT/REPLACE/UPDATE ersetzt – mit denselben Varianten wie der
//   .wpress-Import (www, http/https/ohne Schema, urlencoded, JSON-escaped, E-Mail-Domain) und serialisierungs-
//   sicher (s:LEN: wird neu berechnet). Unveränderte Literale bleiben byte-genau erhalten.
// - Transients werden nicht übersprungen (anders als beim .wpress-Import): der Dump soll vollständig ankommen.
// - Nicht unterstützte Kollationen in CREATE-Statements werden wie beim .wpress-Import ersetzt.

// MARK: - Lexer

struct SQLToken {
    enum Kind { case word, identifier, string, symbol }
    let kind: Kind
    /// Bereich im Statement, bei `identifier`/`string` inklusive Anführungszeichen.
    let start: Int
    let end: Int
}

/// Minimaler Lexer für Dump-Statements. Überspringt Leerraum und Kommentare (`#`, `-- `, `/* */`);
/// ausführbare Kommentare (`/*!40101 …*/`, `/*M!…*/`) werden wie normaler Code gelesen.
struct SQLLexer {
    let p: UnsafeBufferPointer<UInt8>
    private(set) var position = 0

    init(_ p: UnsafeBufferPointer<UInt8>) { self.p = p }

    @inline(__always)
    static func isWordByte(_ c: UInt8) -> Bool {
        (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c >= 0x80
    }

    mutating func next() -> SQLToken? {
        let n = p.count
        var i = position
        while i < n {
            let c = p[i]
            if c <= 0x20 { i += 1; continue }
            if c == UInt8(ascii: "#") { i = Self.lineEnd(p, i); continue }
            if c == UInt8(ascii: "-"), i + 1 < n, p[i + 1] == UInt8(ascii: "-"), i + 2 >= n || p[i + 2] <= 0x20 {
                i = Self.lineEnd(p, i); continue
            }
            if c == UInt8(ascii: "/"), i + 1 < n, p[i + 1] == UInt8(ascii: "*") {
                if let marker = Self.executableCommentMarker(p, i) { i += marker; continue }
                i = Self.blockCommentEnd(p, i + 2); continue
            }
            // Ende eines ausführbaren Kommentars.
            if c == UInt8(ascii: "*"), i + 1 < n, p[i + 1] == UInt8(ascii: "/") { i += 2; continue }

            let start = i
            let kind: SQLToken.Kind
            switch c {
            case 0x27, 0x22:
                i = Self.stringEnd(p, i, quote: c)
                kind = .string
            case 0x60:
                i = Self.backtickEnd(p, i)
                kind = .identifier
            default:
                if Self.isWordByte(c) {
                    i += 1
                    while i < n && Self.isWordByte(p[i]) { i += 1 }
                    kind = .word
                } else {
                    i += 1
                    kind = .symbol
                }
            }
            position = i
            return SQLToken(kind: kind, start: start, end: i)
        }
        position = n
        return nil
    }

    /// Länge von `/*!12345` bzw. `/*M!12345` ab `i`, sonst nil.
    static func executableCommentMarker(_ p: UnsafeBufferPointer<UInt8>, _ i: Int) -> Int? {
        let n = p.count
        var j = i + 2
        if j < n && p[j] == UInt8(ascii: "M") { j += 1 }
        guard j < n, p[j] == UInt8(ascii: "!") else { return nil }
        j += 1
        while j < n && p[j] >= 48 && p[j] <= 57 { j += 1 }
        return j - i
    }

    private static func lineEnd(_ p: UnsafeBufferPointer<UInt8>, _ i: Int) -> Int {
        guard let base = p.baseAddress, let hit = memchr(base + i, 0x0A, p.count - i) else { return p.count }
        return base.distance(to: hit.assumingMemoryBound(to: UInt8.self)) + 1
    }

    private static func blockCommentEnd(_ p: UnsafeBufferPointer<UInt8>, _ from: Int) -> Int {
        var j = from
        while j + 1 < p.count {
            if p[j] == UInt8(ascii: "*") && p[j + 1] == UInt8(ascii: "/") { return j + 2 }
            j += 1
        }
        return p.count
    }

    /// Ende (exklusiv) eines '…' bzw. "…"-Literals ab dem öffnenden Zeichen; `\x` und verdoppelte Quotes.
    static func stringEnd(_ p: UnsafeBufferPointer<UInt8>, _ i: Int, quote: UInt8) -> Int {
        let n = p.count
        var j = i + 1
        while j < n {
            let c = p[j]
            if c == 0x5C { j += 2; continue }
            if c == quote {
                if j + 1 < n && p[j + 1] == quote { j += 2; continue }
                return j + 1
            }
            j += 1
        }
        return n
    }

    /// In Backticks ist `\` kein Escape-Zeichen, nur ``` `` ```.
    static func backtickEnd(_ p: UnsafeBufferPointer<UInt8>, _ i: Int) -> Int {
        let n = p.count
        var j = i + 1
        while j < n {
            if p[j] == 0x60 {
                if j + 1 < n && p[j + 1] == 0x60 { j += 2; continue }
                return j + 1
            }
            j += 1
        }
        return n
    }
}

// MARK: - Statements aufteilen

/// Zerlegt einen Byte-Strom in Statements (bis einschließlich `;` außerhalb von Literalen und Kommentaren).
/// Die Teile ergeben aneinandergehängt wieder genau die Eingabe.
struct SQLStatementSplitter {
    private enum State { case normal, single, double, backtick, line, block }
    private var buffer: [UInt8] = []
    private var position = 0
    private var state = State.normal

    mutating func feed(_ data: UnsafeBufferPointer<UInt8>, _ emit: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        buffer.append(contentsOf: data)
        try scan(eof: false, emit)
    }

    /// Dateiende: Rest (auch ohne `;`) ausgeben.
    mutating func finish(_ emit: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        try scan(eof: true, emit)
        if !buffer.isEmpty { try buffer.withUnsafeBufferPointer { try emit($0) } }
        buffer.removeAll()
        position = 0
    }

    private mutating func scan(eof: Bool, _ emit: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        var st = state
        var stmtStart = 0
        var i = position
        try buffer.withUnsafeBufferPointer { b in
            let n = b.count
            scanning: while i < n {
                let c = b[i]
                switch st {
                case .normal:
                    switch c {
                    case UInt8(ascii: ";"):
                        try emit(UnsafeBufferPointer(rebasing: b[stmtStart...i]))
                        stmtStart = i + 1
                    case 0x27: st = .single
                    case 0x22: st = .double
                    case 0x60: st = .backtick
                    case UInt8(ascii: "#"): st = .line
                    case UInt8(ascii: "-"):
                        if i + 2 >= n && !eof { break scanning }
                        if i + 1 < n, b[i + 1] == UInt8(ascii: "-"), i + 2 >= n || b[i + 2] <= 0x20 {
                            st = .line
                            i += 2
                            continue scanning
                        }
                    case UInt8(ascii: "/"):
                        if i + 3 >= n && !eof { break scanning }
                        if i + 1 < n, b[i + 1] == UInt8(ascii: "*") {
                            if let marker = SQLLexer.executableCommentMarker(b, i) {
                                i += marker
                            } else {
                                st = .block
                                i += 2
                            }
                            continue scanning
                        }
                    default: break
                    }
                case .single, .double:
                    if c == 0x5C {
                        if i + 1 >= n && !eof { break scanning }
                        i += 2
                        continue scanning
                    }
                    if c == (st == .single ? 0x27 : 0x22) { st = .normal }
                case .backtick:
                    if c == 0x60 { st = .normal }
                case .line:
                    if c == 0x0A { st = .normal }
                case .block:
                    if c == UInt8(ascii: "*") {
                        if i + 1 >= n && !eof { break scanning }
                        if i + 1 < n && b[i + 1] == UInt8(ascii: "/") {
                            st = .normal
                            i += 2
                            continue scanning
                        }
                    }
                }
                i += 1
            }
        }
        state = st
        position = min(i, buffer.count)
        if stmtStart > 0 {
            buffer.removeFirst(stmtStart)
            position -= stmtStart
        }
    }

    /// Ruft `body` für jedes Statement der Datei auf.
    static func forEachStatement(in url: URL, progress: (Int64, Int64) -> Void,
                                 _ body: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        let input = open(url.path, O_RDONLY)
        guard input >= 0 else { throw HafenError(String(localized: "Couldn’t open the database file: \(url.path)")) }
        defer { close(input) }
        var st = stat()
        let total: Int64 = fstat(input, &st) == 0 ? Int64(st.st_size) : 0
        var splitter = SQLStatementSplitter()
        let chunkSize = 4 << 20
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        var bytesRead: Int64 = 0
        progress(0, total)
        while true {
            let n = chunk.withUnsafeMutableBytes { read(input, $0.baseAddress, chunkSize) }
            if n < 0 {
                if errno == EINTR { continue }
                throw HafenError(String(localized: "Error reading the database file (\(String(cString: strerror(errno))))."))
            }
            if n == 0 { break }
            bytesRead += Int64(n)
            try chunk.withUnsafeBufferPointer { try splitter.feed(UnsafeBufferPointer(rebasing: $0[0..<n]), body) }
            progress(bytesRead, total)
        }
        try splitter.finish(body)
    }
}

// MARK: - Adapter

enum SQLImportAdapter {
    /// Ergebnis des ersten Durchlaufs.
    struct Analysis: Equatable {
        /// Alle Tabellen (und Views), die der Dump anlegt, löscht oder befüllt.
        var tables: Set<String> = []
        /// Präfix der WordPress-Tabellen (`nil` = keine WordPress-Tabellen gefunden).
        var prefix: String?
        var siteURL: String?
        var homeURL: String?
    }

    /// Was beim Import geändert wird.
    struct Plan {
        var oldPrefix: String?
        var newPrefix: String
        /// Tabellen, die umbenannt werden (beginnen mit dem alten Präfix).
        var renamedTables: Set<String> = []
        /// Alte → neue URL (nur für das Log).
        var urls: [(old: String, new: String)] = []
        /// Ersetzungspaare (mit allen Varianten).
        var pairs: [(String, String)] = []

        var changesPrefix: Bool { oldPrefix != nil && oldPrefix != newPrefix }
        var isEmpty: Bool { !changesPrefix && pairs.isEmpty }

        /// - Parameter newURL: URL des Projekts, z. B. `https://kunde.test`.
        init(analysis: Analysis, newPrefix: String, newURL: String) {
            self.newPrefix = newPrefix
            if let old = analysis.prefix, old != newPrefix {
                oldPrefix = old
                renamedTables = analysis.tables.filter { $0.hasPrefix(old) }
            } else {
                oldPrefix = analysis.prefix
            }

            let site = analysis.siteURL.flatMap(Self.nonEmpty) ?? analysis.homeURL.flatMap(Self.nonEmpty)
            let home = analysis.homeURL.flatMap(Self.nonEmpty) ?? site
            guard let site, let home else { return }
            let newHome = WPressReplacements.untrailingslashit(newURL)
            // WordPress in einem Unterordner (siteurl = home + "/wp"): Unterordner beibehalten.
            var newSite = newHome
            let siteBase = WPressReplacements.untrailingslashit(site), homeBase = WPressReplacements.untrailingslashit(home)
            if siteBase.lowercased().hasPrefix(homeBase.lowercased() + "/") {
                newSite = newHome + siteBase.dropFirst(homeBase.count)
            }
            let siteChanged = siteBase != newSite
            let homeChanged = homeBase != newHome
            if siteChanged { urls.append((site, newSite)) }
            if homeChanged && homeBase != siteBase { urls.append((home, newHome)) }
            guard siteChanged || homeChanged else { return }
            pairs = WPressReplacements.urlPairs(siteURLs: siteChanged ? [site] : [], newSiteURL: newSite,
                                                homeURLs: homeChanged ? [home] : [], newHomeURL: newHome)
        }

        private static func nonEmpty(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return WPressReplacements.phpEmpty(t) ? nil : t
        }
    }

    // MARK: Datei

    static func analyze(file: URL, progress: (Int64, Int64) -> Void = { _, _ in }) throws -> Analysis {
        var analyzer = Analyzer()
        try SQLStatementSplitter.forEachStatement(in: file, progress: progress) { analyzer.add($0) }
        return analyzer.result()
    }

    /// Schreibt den angepassten Dump. - Returns: Anzahl geänderter Statements.
    static func rewrite(source: URL, destination: URL, plan: Plan, supportedCollations: Set<String>,
                        progress: (Int64, Int64) -> Void = { _, _ in }) throws -> Int {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw HafenError(String(localized: "Couldn’t create the file \(destination.path)."))
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        let rewriter = Rewriter(plan: plan, supportedCollations: supportedCollations)
        var buffer: [UInt8] = []
        buffer.reserveCapacity(8 << 20)
        var changed = 0
        try SQLStatementSplitter.forEachStatement(in: source, progress: progress) { stmt in
            if let new = rewriter.rewrite(stmt) {
                buffer.append(contentsOf: new)
                changed += 1
            } else {
                buffer.append(contentsOf: stmt)
            }
            if buffer.count >= (4 << 20) {
                try output.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty { try output.write(contentsOf: buffer) }
        return changed
    }

    // MARK: Im Speicher (Tests)

    static func analyze(_ dump: String) -> Analysis {
        var analyzer = Analyzer()
        var splitter = SQLStatementSplitter()
        let bytes = Array(dump.utf8)
        bytes.withUnsafeBufferPointer { b in
            try? splitter.feed(b) { analyzer.add($0) }
            try? splitter.finish { analyzer.add($0) }
        }
        return analyzer.result()
    }

    static func rewrite(_ dump: String, plan: Plan, supportedCollations: Set<String> = []) -> String {
        let rewriter = Rewriter(plan: plan, supportedCollations: supportedCollations)
        var splitter = SQLStatementSplitter()
        var out: [UInt8] = []
        let bytes = Array(dump.utf8)
        bytes.withUnsafeBufferPointer { b in
            let emit: (UnsafeBufferPointer<UInt8>) -> Void = { out.append(contentsOf: rewriter.rewrite($0) ?? Array($0)) }
            try? splitter.feed(b, emit)
            try? splitter.finish(emit)
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Gemeinsame Hilfen

    /// Kopf eines INSERT/REPLACE: Tabelle, Spaltenliste, Beginn der Werte.
    struct InsertHead {
        var table: String
        var columns: [String]?
        /// Position direkt hinter VALUES (nil = keine VALUES-Liste, z. B. INSERT … SELECT/SET).
        var valuesStart: Int?
    }

    static func upper(_ p: UnsafeBufferPointer<UInt8>, _ t: SQLToken) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: p[t.start..<t.end]), as: UTF8.self).uppercased()
    }

    /// Inhalt eines Bezeichners (ohne Backticks).
    static func nameRange(_ t: SQLToken) -> Range<Int>? {
        switch t.kind {
        case .word: return t.start..<t.end
        case .identifier: return (t.start + 1)..<max(t.start + 1, t.end - 1)
        default: return nil
        }
    }

    static func name(_ p: UnsafeBufferPointer<UInt8>, _ t: SQLToken) -> String? {
        nameRange(t).map { String(decoding: UnsafeBufferPointer(rebasing: p[$0]), as: UTF8.self) }
    }

    static func isSymbol(_ p: UnsafeBufferPointer<UInt8>, _ t: SQLToken?, _ c: Character) -> Bool {
        guard let t, t.kind == .symbol else { return false }
        return p[t.start] == c.asciiValue!
    }

    /// Tabellenname an der aktuellen Position (auch `db`.`tabelle`).
    static func tableName(_ p: UnsafeBufferPointer<UInt8>, _ lx: inout SQLLexer, first: SQLToken? = nil) -> String? {
        guard let t = first ?? lx.next(), var result = name(p, t) else { return nil }
        var peek = lx
        if isSymbol(p, peek.next(), ".") {
            lx = peek
            guard let t2 = lx.next(), let n2 = name(p, t2) else { return nil }
            result = n2
        }
        return result
    }

    /// Liest den Kopf ab dem Token nach INSERT/REPLACE.
    static func insertHead(_ p: UnsafeBufferPointer<UInt8>, _ lx: inout SQLLexer) -> InsertHead? {
        let modifiers: Set<String> = ["LOW_PRIORITY", "DELAYED", "HIGH_PRIORITY", "IGNORE", "INTO"]
        var tableToken: SQLToken?
        while let t = lx.next() {
            if t.kind == .word, modifiers.contains(upper(p, t)) { continue }
            guard t.kind == .word || t.kind == .identifier else { return nil }
            tableToken = t
            break
        }
        guard let tableToken, let table = tableName(p, &lx, first: tableToken) else { return nil }
        var head = InsertHead(table: table)
        var peek = lx
        if isSymbol(p, peek.next(), "(") {
            lx = peek
            var columns: [String] = []
            while let t = lx.next(), !isSymbol(p, t, ")") {
                if let n = name(p, t) { columns.append(n.lowercased()) }
            }
            head.columns = columns
        }
        peek = lx
        if let t = peek.next(), t.kind == .word, ["VALUES", "VALUE"].contains(upper(p, t)) {
            lx = peek
            head.valuesStart = t.end
        }
        return head
    }

    /// MySQL-Literalinhalt entescapen (`\x`-Sequenzen wie MySQL, verdoppelte Quotes).
    static func unescape(_ p: UnsafeBufferPointer<UInt8>, quote: UInt8, into out: inout [UInt8]) {
        let n = p.count
        var i = 0
        while i < n {
            let c = p[i]
            if c == 0x5C && i + 1 < n {
                let e = p[i + 1]
                switch e {
                case UInt8(ascii: "0"): out.append(0)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "Z"): out.append(0x1A)
                case UInt8(ascii: "%"), UInt8(ascii: "_"): out.append(0x5C); out.append(e)
                default: out.append(e)
                }
                i += 2
            } else if c == quote && i + 1 < n && p[i + 1] == quote {
                out.append(quote)
                i += 2
            } else {
                out.append(c)
                i += 1
            }
        }
    }

    /// Inhalt eines Stringliterals – ohne Kopie, wenn nichts zu entescapen ist.
    static func literalContent<R>(_ p: UnsafeBufferPointer<UInt8>, _ t: SQLToken, scratch: inout [UInt8],
                                  _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        let quote = p[t.start]
        let end = max(t.start + 1, t.end - 1)
        let raw = UnsafeBufferPointer(rebasing: p[(t.start + 1)..<end])
        if let base = raw.baseAddress, raw.count > 0,
           memchr(base, 0x5C, raw.count) != nil || memchr(base, Int32(quote), raw.count) != nil {
            scratch.removeAll(keepingCapacity: true)
            unescape(raw, quote: quote, into: &scratch)
            return scratch.withUnsafeBufferPointer(body)
        }
        return body(raw)
    }

    // MARK: Erster Durchlauf

    struct Analyzer {
        private var tables = Set<String>()
        private var siteURLs: [String: String] = [:]
        private var homeURLs: [String: String] = [:]
        private var scratch: [UInt8] = []

        mutating func add(_ p: UnsafeBufferPointer<UInt8>) {
            var lx = SQLLexer(p)
            guard let first = lx.next(), first.kind == .word else { return }
            switch SQLImportAdapter.upper(p, first) {
            case "CREATE":
                // CREATE [TEMPORARY] TABLE [IF NOT EXISTS] name / CREATE [ALGORITHM=…] VIEW name
                var count = 0
                while let t = lx.next(), count < 40, !isSymbol(p, t, "(") {
                    count += 1
                    guard t.kind == .word, ["TABLE", "VIEW"].contains(upper(p, t)) else { continue }
                    if let name = namesAfterKeyword(p, &lx).first { tables.insert(name) }
                    break
                }
            case "DROP":
                while let t = lx.next() {
                    guard t.kind == .word, ["TABLE", "TABLES", "VIEW"].contains(upper(p, t)) else { continue }
                    tables.formUnion(namesAfterKeyword(p, &lx))
                    break
                }
            case "INSERT", "REPLACE":
                guard let head = insertHead(p, &lx) else { return }
                tables.insert(head.table)
                if head.table.hasSuffix("options"), head.valuesStart != nil {
                    readOptions(p, &lx, table: head.table, columns: head.columns)
                }
            default:
                return
            }
        }

        /// Namen nach TABLE/VIEW: `IF [NOT] EXISTS` überspringen, durch Komma getrennte Liste.
        private func namesAfterKeyword(_ p: UnsafeBufferPointer<UInt8>, _ lx: inout SQLLexer) -> [String] {
            var names: [String] = []
            var pending: SQLToken?
            while let t = lx.next() {
                if t.kind == .word, ["IF", "NOT", "EXISTS"].contains(upper(p, t)) { continue }
                pending = t
                break
            }
            while let t = pending, let name = tableName(p, &lx, first: t) {
                names.append(name)
                guard isSymbol(p, lx.next(), ",") else { break }
                pending = lx.next()
            }
            return names
        }

        /// siteurl/home aus den Zeilen eines INSERT in eine options-Tabelle.
        private mutating func readOptions(_ p: UnsafeBufferPointer<UInt8>, _ lx: inout SQLLexer,
                                          table: String, columns: [String]?) {
            let nameColumn = columns?.firstIndex(of: "option_name") ?? (columns == nil ? 1 : -1)
            let valueColumn = columns?.firstIndex(of: "option_value") ?? (columns == nil ? 2 : -1)
            guard nameColumn >= 0, valueColumn >= 0 else { return }
            var depth = 0, column = 0
            var nameToken: SQLToken?, valueToken: SQLToken?
            while let t = lx.next() {
                switch t.kind {
                case .symbol:
                    switch p[t.start] {
                    case UInt8(ascii: "("):
                        depth += 1
                        if depth == 1 { column = 0; nameToken = nil; valueToken = nil }
                    case UInt8(ascii: ")"):
                        if depth == 1, let nt = nameToken, let vt = valueToken { record(p, table, nt, vt) }
                        depth = max(0, depth - 1)
                    case UInt8(ascii: ","):
                        if depth == 1 { column += 1 }
                    default: break
                    }
                case .string where depth == 1:
                    if column == nameColumn { nameToken = t } else if column == valueColumn { valueToken = t }
                default: break
                }
            }
        }

        private mutating func record(_ p: UnsafeBufferPointer<UInt8>, _ table: String, _ nameToken: SQLToken, _ valueToken: SQLToken) {
            let name = literalContent(p, nameToken, scratch: &scratch) { String(decoding: $0, as: UTF8.self) }
            guard name == "siteurl" || name == "home" else { return }
            let value = literalContent(p, valueToken, scratch: &scratch) { String(decoding: $0, as: UTF8.self) }
            if name == "siteurl" {
                if siteURLs[table] == nil { siteURLs[table] = value }
            } else if homeURLs[table] == nil {
                homeURLs[table] = value
            }
        }

        func result() -> Analysis {
            var analysis = Analysis(tables: tables)
            // Präfix X: Xoptions und Xposts existieren. Mehrere Kandidaten (z. B. Multisite wp_ und wp_2_):
            // bevorzugt der mit Xusers, dann der kürzeste.
            let candidates = tables.filter { $0.hasSuffix("options") }
                .map { String($0.dropLast("options".count)) }
                .filter { !$0.isEmpty && tables.contains($0 + "posts") }
                .sorted {
                    let u0 = tables.contains($0 + "users"), u1 = tables.contains($1 + "users")
                    if u0 != u1 { return u0 }
                    return $0.count != $1.count ? $0.count < $1.count : $0 < $1
                }
            guard let prefix = candidates.first else { return analysis }
            analysis.prefix = prefix
            analysis.siteURL = siteURLs[prefix + "options"]
            analysis.homeURL = homeURLs[prefix + "options"]
            return analysis
        }
    }

    // MARK: Zweiter Durchlauf

    struct Rewriter {
        private enum DataRule { case optionName, metaKey }
        private static let renameStatements: Set<String> = [
            "CREATE", "DROP", "ALTER", "LOCK", "INSERT", "REPLACE", "TRUNCATE", "RENAME", "UPDATE", "DELETE",
        ]
        private static let valueStatements: Set<String> = ["INSERT", "REPLACE", "UPDATE"]

        private let oldPrefix: [UInt8]?
        private let oldPrefixString: String
        private let newPrefix: [UInt8]
        private let tables: Set<[UInt8]>
        private let replacer: ByteReplacer?
        private let supportedCollations: Set<String>

        init(plan: Plan, supportedCollations: Set<String>) {
            if plan.changesPrefix, let old = plan.oldPrefix {
                oldPrefix = Array(old.utf8)
                oldPrefixString = old
            } else {
                oldPrefix = nil
                oldPrefixString = ""
            }
            newPrefix = Array(plan.newPrefix.utf8)
            tables = Set(plan.renamedTables.map { Array($0.utf8) })
            replacer = plan.pairs.isEmpty ? nil : ByteReplacer(plan.pairs)
            self.supportedCollations = Set(supportedCollations.map { $0.lowercased() })
        }

        /// Angepasstes Statement oder nil, wenn es unverändert bleibt.
        func rewrite(_ p: UnsafeBufferPointer<UInt8>) -> [UInt8]? {
            var lx = SQLLexer(p)
            guard let first = lx.next(), first.kind == .word else { return nil }
            let keyword = upper(p, first)
            let renames = oldPrefix != nil && Self.renameStatements.contains(keyword)
            let values = replacer != nil && Self.valueStatements.contains(keyword)
            let collations = keyword == "CREATE" && !supportedCollations.isEmpty
            guard renames || values || collations else { return nil }

            // Präfixabhängige Daten in options/usermeta.
            var rule: (column: Int, kind: DataRule)?
            var valuesStart = Int.max
            if keyword == "INSERT" || keyword == "REPLACE" {
                var headLexer = lx
                if let head = insertHead(p, &headLexer) {
                    valuesStart = head.valuesStart ?? Int.max
                    if oldPrefix != nil, head.valuesStart != nil {
                        if head.table == oldPrefixString + "usermeta" {
                            rule = (head.columns.map { $0.firstIndex(of: "meta_key") ?? -1 } ?? 2, .metaKey)
                        } else if head.table == oldPrefixString + "options" {
                            rule = (head.columns.map { $0.firstIndex(of: "option_name") ?? -1 } ?? 1, .optionName)
                        }
                    }
                }
            }

            var out: [UInt8] = []
            var copied = 0
            var changed = false
            var scratch: [UInt8] = []
            var replaced: [UInt8] = []
            var depth = 0, column = 0

            func emit(_ t: SQLToken, _ body: (inout [UInt8]) -> Void) {
                if out.isEmpty { out.reserveCapacity(p.count + 256) }
                out.append(contentsOf: UnsafeBufferPointer(rebasing: p[copied..<t.start]))
                body(&out)
                copied = t.end
                changed = true
            }

            lx = SQLLexer(p)
            while let t = lx.next() {
                switch t.kind {
                case .word, .identifier:
                    guard renames, t.start < valuesStart, let old = oldPrefix, let r = nameRange(t),
                          r.count >= old.count else { continue }
                    let name = UnsafeBufferPointer(rebasing: p[r])
                    guard memcmp(name.baseAddress!, old, old.count) == 0, tables.contains(Array(name)) else { continue }
                    let rest = UnsafeBufferPointer(rebasing: p[(r.lowerBound + old.count)..<r.upperBound])
                    let quoted = t.kind == .identifier
                    emit(t) { o in
                        if quoted { o.append(0x60) }
                        o.append(contentsOf: newPrefix)
                        o.append(contentsOf: rest)
                        if quoted { o.append(0x60) }
                    }
                case .symbol:
                    guard t.start >= valuesStart else { continue }
                    switch p[t.start] {
                    case UInt8(ascii: "("):
                        depth += 1
                        if depth == 1 { column = 0 }
                    case UInt8(ascii: ")"): depth = max(0, depth - 1)
                    case UInt8(ascii: ","): if depth == 1 { column += 1 }
                    default: break
                    }
                case .string:
                    let quote = p[t.start]
                    if let rule, t.start >= valuesStart, depth == 1, column == rule.column,
                       let renamed = literalContent(p, t, scratch: &scratch, { renameKey($0, rule.kind) }) {
                        emit(t) { o in
                            o.append(quote)
                            renamed.withUnsafeBufferPointer { WPressMySQLEscape.escape($0, into: &o) }
                            o.append(quote)
                        }
                        continue
                    }
                    guard values, let replacer else { continue }
                    let hit = literalContent(p, t, scratch: &scratch) { content -> Bool in
                        guard replacer.containsMatch(content) else { return false }
                        replaced.removeAll(keepingCapacity: true)
                        WPressSerialized.replace(content, replacer, into: &replaced)
                        return true
                    }
                    if hit {
                        emit(t) { o in
                            o.append(quote)
                            replaced.withUnsafeBufferPointer { WPressMySQLEscape.escape($0, into: &o) }
                            o.append(quote)
                        }
                    }
                }
            }

            var result: [UInt8]
            if changed {
                out.append(contentsOf: UnsafeBufferPointer(rebasing: p[copied...]))
                result = out
            } else {
                result = Array(p)
            }
            if collations, let s = String(bytes: result, encoding: .isoLatin1) {
                let fixed = WPressSQLTransformer.replaceCollations(s, supported: supportedCollations)
                if fixed != s, let data = fixed.data(using: .isoLatin1) {
                    result = [UInt8](data)
                    changed = true
                }
            }
            return changed ? result : nil
        }

        private func renameKey(_ content: UnsafeBufferPointer<UInt8>, _ kind: DataRule) -> [UInt8]? {
            guard let old = oldPrefix, content.count >= old.count,
                  memcmp(content.baseAddress!, old, old.count) == 0 else { return nil }
            let rest = Array(content[old.count...])
            if kind == .optionName && rest != Array("user_roles".utf8) { return nil }
            return newPrefix + rest
        }
    }
}
