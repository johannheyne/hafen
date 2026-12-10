import Foundation

// Datenbank-Teil des .wpress-Imports: Port der Ersetzungslogik aus All-in-One WP Migration
// (class-ai1wm-import-database.php, class-ai1wm-database.php, class-ai1wm-database-utility.php).
// Alles arbeitet auf Bytes, weil Dumps beliebige Bytes enthalten und Hunderte MB groß sein können.

// MARK: - ByteReplacer (PHP strtr mit Array)

/// PHP-`strtr`-Semantik mit Array: an jeder Position wird der längste passende Schlüssel ersetzt,
/// danach geht es hinter dem Treffer weiter (ein Durchlauf, keine Mehrfachersetzung).
/// Leere Schlüssel werden wie in PHP 8 ignoriert; bei doppelten Schlüsseln gewinnt der letzte
/// (wie `array_combine`).
struct ByteReplacer {
    /// Alle Schlüssel hintereinander; `keyOffset`/`keyLength` adressieren sie.
    private let keyBytes: [UInt8]
    private let keyOffset: [Int]
    private let keyLength: [Int]
    private let valueBytes: [[UInt8]]
    /// Länge des kürzesten Schlüssels (0, wenn keine Schlüssel vorhanden sind).
    let minLength: Int
    /// 1 oder 2 – so viele Bytes bilden den Index in die Bucket-Tabelle.
    private let prefixLength: Int
    /// Bucket-Tabelle: Einträge `bucketStart[b]..<bucketStart[b+1]` in `bucketItems`,
    /// innerhalb eines Buckets nach Schlüssellänge absteigend sortiert.
    private let bucketStart: [Int32]
    private let bucketItems: [Int32]
    /// Schneller Vorfilter: Kann an einer Position mit diesem Byte überhaupt ein Schlüssel beginnen?
    private let firstByte: [Bool]

    var isEmpty: Bool { keyLength.isEmpty }

    init(_ pairs: [(String, String)]) {
        self.init(bytePairs: pairs.map { (Array($0.0.utf8), Array($0.1.utf8)) })
    }

    init(bytePairs: [([UInt8], [UInt8])]) {
        // array_combine: doppelte Schlüssel – der letzte Wert gewinnt, Position des ersten bleibt.
        var index: [[UInt8]: Int] = [:]
        var keys: [[UInt8]] = []
        var values: [[UInt8]] = []
        for (k, v) in bytePairs where !k.isEmpty {
            if let i = index[k] {
                values[i] = v
            } else {
                index[k] = keys.count
                keys.append(k)
                values.append(v)
            }
        }
        var bytes: [UInt8] = []
        var offsets: [Int] = []
        var lengths: [Int] = []
        for k in keys {
            offsets.append(bytes.count)
            lengths.append(k.count)
            bytes.append(contentsOf: k)
        }
        keyBytes = bytes
        keyOffset = offsets
        keyLength = lengths
        valueBytes = values
        let minLen = lengths.min() ?? 0
        minLength = minLen
        let pLen = minLen >= 2 ? 2 : 1
        prefixLength = pLen

        let bucketCount = pLen == 2 ? 65536 : 256
        var lists = [[Int32]](repeating: [], count: bucketCount)
        var first = [Bool](repeating: false, count: 256)
        for (i, k) in keys.enumerated() {
            let b = pLen == 2 ? (Int(k[0]) << 8 | Int(k[1])) : Int(k[0])
            lists[b].append(Int32(i))
            first[Int(k[0])] = true
        }
        var start = [Int32](repeating: 0, count: bucketCount + 1)
        var items: [Int32] = []
        items.reserveCapacity(keys.count)
        for b in 0..<bucketCount {
            start[b] = Int32(items.count)
            // Längster Treffer zuerst.
            items.append(contentsOf: lists[b].sorted { lengths[Int($0)] > lengths[Int($1)] })
        }
        start[bucketCount] = Int32(items.count)
        bucketStart = start
        bucketItems = items
        firstByte = first
    }

    /// Index des längsten Schlüssels, der an Position `i` beginnt, oder `nil`.
    @inline(__always)
    private func match(_ p: UnsafePointer<UInt8>, _ i: Int, _ n: Int,
                       _ kb: UnsafePointer<UInt8>, _ fb: UnsafePointer<Bool>,
                       _ bs: UnsafePointer<Int32>, _ bi: UnsafePointer<Int32>) -> Int? {
        let c = p[i]
        guard fb[Int(c)] else { return nil }
        let rest = n - i
        if rest < minLength { return nil }
        let b = prefixLength == 2 ? (Int(c) << 8 | Int(p[i + 1])) : Int(c)
        var j = Int(bs[b])
        let e = Int(bs[b + 1])
        while j < e {
            let k = Int(bi[j])
            let len = keyLength[k]
            if len <= rest && memcmp(p + i, kb + keyOffset[k], len) == 0 { return k }
            j += 1
        }
        return nil
    }

    /// Ruft `body` mit Zeigern auf die internen Tabellen auf.
    @inline(__always)
    private func withTables<R>(_ body: (UnsafePointer<UInt8>, UnsafePointer<Bool>,
                                        UnsafePointer<Int32>, UnsafePointer<Int32>) -> R) -> R {
        keyBytes.withUnsafeBufferPointer { kb in
            firstByte.withUnsafeBufferPointer { fb in
                bucketStart.withUnsafeBufferPointer { bs in
                    bucketItems.withUnsafeBufferPointer { bi in
                        // Leere Arrays können eine nil-Basisadresse haben – dann gibt es auch keine Treffer.
                        let dummy = UnsafePointer<UInt8>(bitPattern: 1)!
                        let dummyI = UnsafePointer<Int32>(bitPattern: 4)!
                        return body(kb.baseAddress ?? dummy, fb.baseAddress!,
                                    bs.baseAddress!, bi.baseAddress ?? dummyI)
                    }
                }
            }
        }
    }

    /// Hängt das Ergebnis von strtr(p) an `out` an.
    func replace(_ p: UnsafeBufferPointer<UInt8>, into out: inout [UInt8]) {
        let n = p.count
        guard let base = p.baseAddress, n > 0 else { return }
        if isEmpty || n < minLength {
            out.append(contentsOf: p)
            return
        }
        withTables { kb, fb, bs, bi in
            var i = 0
            var copied = 0
            let last = n - minLength
            while i <= last {
                if let k = match(base, i, n, kb, fb, bs, bi) {
                    if copied < i { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: i - copied)) }
                    out.append(contentsOf: valueBytes[k])
                    i += keyLength[k]
                    copied = i
                } else {
                    i += 1
                }
            }
            if copied < n { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: n - copied)) }
        }
    }

    func replace(_ b: [UInt8]) -> [UInt8] {
        b.withUnsafeBufferPointer { p in
            guard containsMatch(p) else { return b }
            var out: [UInt8] = []
            out.reserveCapacity(b.count + 64)
            replace(p, into: &out)
            return out
        }
    }

    func replace(_ s: String) -> String {
        String(decoding: replace(Array(s.utf8)), as: UTF8.self)
    }

    /// Kommt irgendein Schlüssel in `p` vor?
    func containsMatch(_ p: UnsafeBufferPointer<UInt8>) -> Bool {
        let n = p.count
        guard let base = p.baseAddress, !isEmpty, n >= minLength, n > 0 else { return false }
        return withTables { kb, fb, bs, bi in
            var i = 0
            let last = n - minLength
            while i <= last {
                if match(base, i, n, kb, fb, bs, bi) != nil { return true }
                i += 1
            }
            return false
        }
    }

    func containsMatch(_ b: [UInt8]) -> Bool {
        b.withUnsafeBufferPointer { containsMatch($0) }
    }
}

// MARK: - Serialisierte PHP-Werte

/// Exakter Port von `Ai1wm_Database_Utility::replace_serialized_values` / `parse_serialized_values`.
/// Längenangaben sind Bytes. Kann der Wert nicht vollständig geparst werden, wird strtr auf den
/// ganzen String angewendet.
enum WPressSerialized {
    static func replace(_ data: [UInt8], _ r: ByteReplacer) -> [UInt8] {
        data.withUnsafeBufferPointer { p in
            var out: [UInt8] = []
            out.reserveCapacity(data.count + 64)
            replace(p, r, into: &out)
            return out
        }
    }

    /// Hängt das Ergebnis an `out` an.
    static func replace(_ p: UnsafeBufferPointer<UInt8>, _ r: ByteReplacer, into out: inout [UInt8]) {
        let mark = out.count
        var pos = 0
        if parse(p, p.count, &pos, r, &out) && pos == p.count {
            return
        }
        // Parsen fehlgeschlagen: strtr auf den ganzen String.
        out.removeSubrange(mark...)
        r.replace(p, into: &out)
    }

    private static let colon = UInt8(ascii: ":")
    private static let semicolon = UInt8(ascii: ";")
    private static let quote = UInt8(ascii: "\"")

    /// `strpos($data, $c, $pos)` innerhalb von `pos..<end`.
    @inline(__always)
    private static func find(_ p: UnsafeBufferPointer<UInt8>, _ c: UInt8, _ pos: Int, _ end: Int) -> Int? {
        guard pos < end, let base = p.baseAddress else { return nil }
        guard let hit = memchr(base + pos, Int32(c), end - pos) else { return nil }
        return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
    }

    /// `ctype_digit` + `(int)`: nur Ziffern, nicht leer; sehr große Zahlen werden gesättigt (wie PHP).
    @inline(__always)
    private static func digits(_ p: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int) -> Int? {
        guard from < to else { return nil }
        var v = 0
        for i in from..<to {
            let c = p[i]
            guard c >= 48 && c <= 57 else { return nil }
            let (m, o1) = v.multipliedReportingOverflow(by: 10)
            let (s, o2) = m.addingReportingOverflow(Int(c - 48))
            v = (o1 || o2) ? Int.max : s
        }
        return v
    }

    @inline(__always)
    private static func at(_ p: UnsafeBufferPointer<UInt8>, _ pos: Int, _ end: Int, _ c: UInt8) -> Bool {
        pos >= 0 && pos < end && p[pos] == c
    }

    @inline(__always)
    private static func appendInt(_ v: Int, _ out: inout [UInt8]) {
        out.append(contentsOf: String(v).utf8)
    }

    /// Parst ab `pos` einen Wert in `p[..<end]` und hängt das Ergebnis an `out` an.
    /// `false` entspricht der Rückgabe '' im PHP-Original (Teilausgabe muss der Aufrufer verwerfen).
    private static func parse(_ p: UnsafeBufferPointer<UInt8>, _ end: Int, _ pos: inout Int,
                              _ r: ByteReplacer, _ out: inout [UInt8]) -> Bool {
        guard pos < end else { return false }
        let typePos = pos
        let type = p[pos]
        pos += 1

        switch type {
        case UInt8(ascii: "s"):
            guard at(p, pos, end, colon) else { return false }
            pos += 1
            guard let lenEnd = find(p, colon, pos, end),
                  let strLength = digits(p, pos, lenEnd) else { return false }
            pos = lenEnd + 1
            guard at(p, pos, end, quote) else { return false }
            pos += 1
            let strStart = pos
            guard strLength <= end - pos else { return false }
            pos += strLength
            guard at(p, pos, end, quote) else { return false }
            pos += 1
            guard at(p, pos, end, semicolon) else { return false }
            pos += 1
            let strEnd = strStart + strLength

            // Ein einzelnes Zeichen wird weder geparst noch ersetzt.
            // (Die Längenangabe wird dabei wie in PHP als Zahl neu geschrieben, z. B. "01" → "1".)
            if strLength == 1 {
                out.append(contentsOf: "s:1:\"".utf8)
                out.append(p[strStart])
                out.append(quote)
                out.append(semicolon)
                return true
            }

            // Versuchen, den Inhalt selbst als serialisierte Daten zu lesen.
            let mark = out.count
            var inner = strStart
            if !(parse(p, strEnd, &inner, r, &out) && inner == strEnd) {
                out.removeSubrange(mark...)
                r.replace(UnsafeBufferPointer(rebasing: p[strStart..<strEnd]), into: &out)
            }
            let newLength = out.count - mark
            out.insert(contentsOf: Array("s:\(newLength):\"".utf8), at: mark)
            out.append(quote)
            out.append(semicolon)
            return true

        case UInt8(ascii: "i"), UInt8(ascii: "d"), UInt8(ascii: "b"),
             UInt8(ascii: "R"), UInt8(ascii: "r"):
            guard at(p, pos, end, colon) else { return false }
            pos += 1
            guard let valueEnd = find(p, semicolon, pos, end) else { return false }
            pos = valueEnd + 1
            out.append(contentsOf: UnsafeBufferPointer(rebasing: p[typePos..<pos]))
            return true

        case UInt8(ascii: "N"):
            guard at(p, pos, end, semicolon) else { return false }
            pos += 1
            out.append(UInt8(ascii: "N"))
            out.append(semicolon)
            return true

        case UInt8(ascii: "a"):
            guard at(p, pos, end, colon) else { return false }
            pos += 1
            guard let lenEnd = find(p, colon, pos, end),
                  let count = digits(p, pos, lenEnd) else { return false }
            pos = lenEnd + 1
            guard at(p, pos, end, UInt8(ascii: "{")) else { return false }
            pos += 1
            out.append(contentsOf: "a:".utf8)
            appendInt(count, &out)
            out.append(contentsOf: ":{".utf8)
            let (elements, overflow) = count.multipliedReportingOverflow(by: 2)
            var i = 0
            while overflow || i < elements {
                guard parse(p, end, &pos, r, &out) else { return false }
                i += 1
            }
            guard at(p, pos, end, UInt8(ascii: "}")) else { return false }
            pos += 1
            out.append(UInt8(ascii: "}"))
            return true

        case UInt8(ascii: "O"):
            guard at(p, pos, end, colon) else { return false }
            pos += 1
            guard let classLenEnd = find(p, colon, pos, end),
                  let classLength = digits(p, pos, classLenEnd) else { return false }
            pos = classLenEnd + 1
            guard at(p, pos, end, quote) else { return false }
            pos += 1
            let classStart = pos
            // substr() liefert am Ende ggf. weniger Bytes; die folgende Prüfung schlägt dann fehl.
            guard classLength <= end - pos else { return false }
            pos += classLength
            guard at(p, pos, end, quote) else { return false }
            pos += 1
            guard at(p, pos, end, colon) else { return false }
            pos += 1
            guard let propLenEnd = find(p, colon, pos, end),
                  let propCount = digits(p, pos, propLenEnd) else { return false }
            pos = propLenEnd + 1
            guard at(p, pos, end, UInt8(ascii: "{")) else { return false }
            pos += 1
            out.append(contentsOf: "O:".utf8)
            appendInt(classLength, &out)
            out.append(contentsOf: ":\"".utf8)
            out.append(contentsOf: UnsafeBufferPointer(rebasing: p[classStart..<(classStart + classLength)]))
            out.append(contentsOf: "\":".utf8)
            appendInt(propCount, &out)
            out.append(contentsOf: ":{".utf8)
            let (elements, overflow) = propCount.multipliedReportingOverflow(by: 2)
            var i = 0
            while overflow || i < elements {
                guard parse(p, end, &pos, r, &out) else { return false }
                i += 1
            }
            guard at(p, pos, end, UInt8(ascii: "}")) else { return false }
            pos += 1
            out.append(UInt8(ascii: "}"))
            return true

        default:
            return false
        }
    }
}

// MARK: - MySQL-Escaping

/// Port von `escape_mysql` / `unescape_mysql` (strtr mit festen Paaren).
enum WPressMySQLEscape {
    /// "\0", "\n", "\r", "\\", "'", "\"", "\x1a" → mit Backslash.
    static func escape(_ p: UnsafeBufferPointer<UInt8>, into out: inout [UInt8]) {
        guard let base = p.baseAddress else { return }
        var copied = 0
        for i in 0..<p.count {
            let rep: UInt8
            switch base[i] {
            case 0x00: rep = UInt8(ascii: "0")
            case 0x0A: rep = UInt8(ascii: "n")
            case 0x0D: rep = UInt8(ascii: "r")
            case 0x5C: rep = 0x5C
            case 0x27: rep = 0x27
            case 0x22: rep = 0x22
            case 0x1A: rep = UInt8(ascii: "Z")
            default: continue
            }
            if copied < i { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: i - copied)) }
            out.append(0x5C)
            out.append(rep)
            copied = i + 1
        }
        if copied < p.count { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: p.count - copied)) }
    }

    /// Umkehrung; unbekannte Sequenzen (z. B. `\t`) bleiben wie in PHP unverändert.
    static func unescape(_ p: UnsafeBufferPointer<UInt8>, into out: inout [UInt8]) {
        guard let base = p.baseAddress else { return }
        let n = p.count
        var copied = 0
        var i = 0
        while i < n - 1 {
            guard base[i] == 0x5C else { i += 1; continue }
            let rep: UInt8
            switch base[i + 1] {
            case UInt8(ascii: "0"): rep = 0x00
            case UInt8(ascii: "n"): rep = 0x0A
            case UInt8(ascii: "r"): rep = 0x0D
            case 0x5C: rep = 0x5C
            case 0x27: rep = 0x27
            case 0x22: rep = 0x22
            case UInt8(ascii: "Z"): rep = 0x1A
            default: i += 1; continue
            }
            if copied < i { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: i - copied)) }
            out.append(rep)
            i += 2
            copied = i
        }
        if copied < n { out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: n - copied)) }
    }

    static func escape(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        b.withUnsafeBufferPointer { escape($0, into: &out) }
        return out
    }

    static func unescape(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        b.withUnsafeBufferPointer { unescape($0, into: &out) }
        return out
    }
}

// MARK: - Ersetzungspaare

/// Port der Ersetzungspaare aus class-ai1wm-import-database.php (nur Single-Site: blogs.json ist leer).
enum WPressReplacements {
    /// - Parameters:
    ///   - newSiteURL: `site_url()` der neuen Installation.
    ///   - newHomeURL: `home_url()` der neuen Installation.
    ///   - newUploadsURL: Basis-URL der Uploads (`ai1wm_get_uploads_url()`, bekommt einen „/“ am Ende).
    ///   - newAbsolutePath: `ABSPATH` (bekommt einen „/“ am Ende).
    ///   - newContentDir: `WP_CONTENT_DIR` (ohne „/“ am Ende).
    static func pairs(package: WPressPackage, newSiteURL: String, newHomeURL: String, newUploadsURL: String,
                      newAbsolutePath: String, newContentDir: String) -> (values: [(String, String)], raw: [(String, String)]) {
        var values = PairList()
        var raw = PairList()

        let absPath = trailingslashit(newAbsolutePath)
        let uploadsURL = trailingslashit(newUploadsURL)
        // ai1wm_get_uploads_path(): Upload-Verzeichnis relativ zu ABSPATH.
        let uploadsBaseDir = untrailingslashit(newContentDir) + "/uploads"
        let uploadsPath = uploadsBaseDir.replacingOccurrences(of: absPath, with: "")

        // Sites-Pfad (ai1wm_blog_sites_url() → ai1wm_blog_uploads_url()).
        values.addVariants("/wp-content/uploads/", "/\(uploadsPath)/")

        var siteURLs: [String] = []
        if let s = package.siteURL, !phpEmpty(s) { siteURLs.append(s) }
        if let s = package.internalSiteURL, !phpEmpty(s), isAbsoluteURL(s) { siteURLs.append(s) }
        addURLs(siteURLs, newURL: newSiteURL, emailReplace: !package.noEmailReplace, values: &values, raw: &raw)

        var homeURLs: [String] = []
        if let s = package.homeURL, !phpEmpty(s) { homeURLs.append(s) }
        if let s = package.internalHomeURL, !phpEmpty(s), isAbsoluteURL(s) { homeURLs.append(s) }
        addURLs(homeURLs, newURL: newHomeURL, emailReplace: !package.noEmailReplace, values: &values, raw: &raw)

        // Uploads-URL.
        if let uploads = package.uploadsURL, !phpEmpty(uploads) {
            for url in [uploads, wwwInversion(uploads)] {
                let oldPath = PHPURL(url).path ?? ""
                let new = PHPURL(uploadsURL)
                let newPath = new.path ?? ""
                let newScheme = new.scheme ?? ""

                if !phpEmpty(phpBasename(oldPath)) {
                    values.add("='\(trailingslashit(oldPath))", "='\(trailingslashit(newPath))")
                    values.add("=\"\(trailingslashit(oldPath))", "=\"\(trailingslashit(newPath))")
                }

                let oldSchemes = ["http", "https", ""]
                let newSchemes = [newScheme, newScheme, ""]
                for i in 0..<oldSchemes.count {
                    values.addVariants(urlScheme(url, oldSchemes[i]), urlScheme(uploadsURL, newSchemes[i]))
                }
            }
        }

        // WordPress-Pfad und wp-content-Verzeichnis.
        if let abs = package.absolutePath, !phpEmpty(abs) {
            values.addVariants(abs, absPath)
        }
        if let content = package.contentDir, !phpEmpty(content) {
            values.addVariants(content, newContentDir)
        }

        // Benutzerdefinierte Ersetzungen aus dem Export.
        for i in 0..<package.replaceOld.count {
            let old = package.replaceOld[i]
            let new = i < package.replaceNew.count ? package.replaceNew[i] : ""
            if !phpEmpty(old) && !phpEmpty(new) {
                values.addVariants(old, new)
            }
        }

        return (values.pairs, raw.pairs)
    }

    /// Nur die URL-Paare (alte Site-/Home-URLs → neue URL, mit allen Varianten) – z. B. für den Import
    /// eines einfachen SQL-Dumps, zu dem es kein Paket gibt. Gleicher Aufbau wie in `pairs(package:…)`.
    static func urlPairs(siteURLs: [String], newSiteURL: String, homeURLs: [String], newHomeURL: String,
                         emailReplace: Bool = true) -> [(String, String)] {
        var values = PairList()
        var raw = PairList()
        addURLs(siteURLs.filter { !phpEmpty($0) }, newURL: newSiteURL, emailReplace: emailReplace, values: &values, raw: &raw)
        addURLs(homeURLs.filter { !phpEmpty($0) }, newURL: newHomeURL, emailReplace: emailReplace, values: &values, raw: &raw)
        return values.pairs
    }

    /// Site-URL und Home-URL (gleicher Aufbau).
    private static func addURLs(_ urls: [String], newURL: String, emailReplace: Bool,
                                values: inout PairList, raw: inout PairList) {
        for baseURL in urls {
            for url in [baseURL, wwwInversion(baseURL)] {
                let old = PHPURL(url)
                let new = PHPURL(newURL)
                let oldDomain = old.host ?? ""
                let newDomain = new.host ?? ""
                let oldPath = old.path ?? ""
                let newPath = new.path ?? ""
                let newScheme = new.scheme ?? ""

                raw.add("'\(oldDomain)','\(trailingslashit(oldPath))'", "'\(newDomain)','\(trailingslashit(newPath))'")
                values.add("='\(oldDomain)\(untrailingslashit(oldPath))", "='\(newDomain)\(untrailingslashit(newPath))")
                values.add("=\"\(oldDomain)\(untrailingslashit(oldPath))", "=\"\(newDomain)\(untrailingslashit(newPath))")

                let oldSchemes = ["http", "https", ""]
                let newSchemes = [newScheme, newScheme, ""]
                for i in 0..<oldSchemes.count {
                    values.addVariants(urlScheme(untrailingslashit(url), oldSchemes[i]),
                                       urlScheme(untrailingslashit(newURL), newSchemes[i]))
                }

                if emailReplace {
                    values.add("@\(oldDomain)", ireplace("@\(newDomain)", "@www.", "@"))
                }
            }
        }
    }

    /// Liste mit `in_array`-Prüfung: ein alter Wert wird nur beim ersten Mal übernommen.
    private struct PairList {
        var pairs: [(String, String)] = []
        var seen: Set<String> = []

        mutating func add(_ old: String, _ new: String) {
            guard !seen.contains(old) else { return }
            seen.insert(old)
            pairs.append((old, new))
        }

        /// Klartext, urlencode, rawurlencode und JSON-escaped (addcslashes(…, '/')).
        mutating func addVariants(_ old: String, _ new: String) {
            add(old, new)
            add(urlencode(old), urlencode(new))
            add(rawurlencode(old), rawurlencode(new))
            add(addcslashes(old), addcslashes(new))
        }
    }

    // MARK: PHP-Hilfsfunktionen

    /// PHP `empty()` für Strings.
    static func phpEmpty(_ s: String) -> Bool { s.isEmpty || s == "0" }

    /// `untrailingslashit`: entfernt „/“ und „\“ am Ende.
    static func untrailingslashit(_ s: String) -> String {
        var b = Array(s.utf8)
        while let last = b.last, last == UInt8(ascii: "/") || last == UInt8(ascii: "\\") { b.removeLast() }
        return String(decoding: b, as: UTF8.self)
    }

    static func trailingslashit(_ s: String) -> String { untrailingslashit(s) + "/" }

    /// `ai1wm_url_scheme`: ersetzt `^\w+://` durch `scheme://` bzw. `//`.
    static func urlScheme(_ url: String, _ scheme: String) -> String {
        let b = Array(url.utf8)
        var i = 0
        while i < b.count, isWordByte(b[i]) { i += 1 }
        guard i > 0, i + 3 <= b.count, b[i] == UInt8(ascii: ":"),
              b[i + 1] == UInt8(ascii: "/"), b[i + 2] == UInt8(ascii: "/") else { return url }
        let rest = String(decoding: b[(i + 3)...], as: UTF8.self)
        return (scheme.isEmpty ? "//" : scheme + "://") + rest
    }

    /// www-Variante: `//www.` ↔ `//` (str_ireplace, alle Vorkommen).
    static func wwwInversion(_ url: String) -> String {
        if url.range(of: "//www.", options: .caseInsensitive) != nil {
            return ireplace(url, "//www.", "//")
        }
        return ireplace(url, "//", "//www.")
    }

    /// `str_ireplace` (ASCII, alle Vorkommen, links nach rechts ohne Überlappung).
    static func ireplace(_ s: String, _ search: String, _ replacement: String) -> String {
        let b = Array(s.utf8), k = Array(search.utf8)
        guard !k.isEmpty, b.count >= k.count else { return s }
        var out: [UInt8] = []
        var i = 0
        while i < b.count {
            if i + k.count <= b.count && asciiEqualCI(b[i..<(i + k.count)], k) {
                out.append(contentsOf: replacement.utf8)
                i += k.count
            } else {
                out.append(b[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// PHP `urlencode`: alphanumerisch und `-_.` bleiben, Leerzeichen → `+`, sonst `%XX`.
    static func urlencode(_ s: String) -> String { percentEncode(s, unreserved: "-_.", spaceAsPlus: true) }

    /// PHP `rawurlencode` (RFC 3986): alphanumerisch und `-_.~` bleiben, sonst `%XX`.
    static func rawurlencode(_ s: String) -> String { percentEncode(s, unreserved: "-_.~", spaceAsPlus: false) }

    /// PHP `addcslashes($s, '/')`.
    static func addcslashes(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "\\/") }

    /// PHP `basename` für „/“-Pfade (Endung wird nicht entfernt).
    static func phpBasename(_ path: String) -> String {
        var b = Array(path.utf8)
        while let last = b.last, last == UInt8(ascii: "/") { b.removeLast() }
        if let slash = b.lastIndex(of: UInt8(ascii: "/")) { b = Array(b[(slash + 1)...]) }
        return String(decoding: b, as: UTF8.self)
    }

    /// `parse_url($u, PHP_URL_SCHEME) && parse_url($u, PHP_URL_HOST)`.
    static func isAbsoluteURL(_ s: String) -> Bool {
        let u = PHPURL(s)
        return !phpEmpty(u.scheme ?? "") && !phpEmpty(u.host ?? "")
    }

    private static func percentEncode(_ s: String, unreserved: String, spaceAsPlus: Bool) -> String {
        let keep = Set(unreserved.utf8)
        let hex = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(s.utf8.count * 3)
        for c in s.utf8 {
            if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || keep.contains(c) {
                out.append(c)
            } else if c == 0x20 && spaceAsPlus {
                out.append(UInt8(ascii: "+"))
            } else {
                out.append(UInt8(ascii: "%"))
                out.append(hex[Int(c >> 4)])
                out.append(hex[Int(c & 15)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isWordByte(_ c: UInt8) -> Bool {
        (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
    }

    private static func asciiEqualCI(_ a: ArraySlice<UInt8>, _ b: [UInt8]) -> Bool {
        var j = 0
        for c in a {
            if asciiLower(c) != asciiLower(b[j]) { return false }
            j += 1
        }
        return true
    }

    @inline(__always)
    static func asciiLower(_ c: UInt8) -> UInt8 { (c >= 65 && c <= 90) ? c + 32 : c }
}

/// Vereinfachtes `parse_url` für die Teile, die der Import braucht (Schema, Host, Pfad).
/// Host ohne Benutzerdaten und Port, Pfad ohne Query und Fragment – wie PHP.
struct PHPURL {
    var scheme: String?
    var host: String?
    var path: String?

    init(_ url: String) {
        var rest = Substring(url)
        if let r = rest.range(of: "://") {
            let candidate = rest[rest.startIndex..<r.lowerBound]
            if let first = candidate.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic,
               candidate.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0)) }) {
                scheme = String(candidate)
                rest = rest[r.lowerBound...].dropFirst(1)   // beginnt jetzt mit "//"
            }
        }
        if rest.hasPrefix("//") {
            rest = rest.dropFirst(2)
            let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
            var authority = rest[rest.startIndex..<authorityEnd]
            rest = rest[authorityEnd...]
            if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
            if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
                authority = authority[authority.startIndex...close]
            } else if let colon = authority.lastIndex(of: ":"),
                      authority[authority.index(after: colon)...].allSatisfy({ $0.isASCII && $0.isNumber }) {
                authority = authority[authority.startIndex..<colon]
            }
            host = authority.isEmpty ? nil : String(authority)
        }
        let pathEnd = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let p = rest[rest.startIndex..<pathEnd]
        path = p.isEmpty ? nil : String(p)
    }
}

// MARK: - SQL-Transformation

/// Port von `Ai1wm_Database::import()` – statt die Statements auszuführen, wird eine bereinigte
/// SQL-Datei geschrieben, die anschließend mit dem mysql-Client importiert werden kann.
struct WPressSQLTransformer {
    static let servmaskPrefix = Array("SERVMASK_PREFIX_".utf8)

    let tablePrefix: [UInt8]
    let values: ByteReplacer
    let raw: ByteReplacer
    /// Alte Werte in MySQL-escapter Form – Vorprüfung wie `strpos($input, $this->escape($old_value))`.
    private let escapedOld: ByteReplacer
    /// Ein leerer alter Wert passt in PHP (strpos mit leerer Nadel) auf jedes Statement.
    private let hasEmptyOldValue: Bool
    /// `get_old_replace_values_min_length()`.
    private let minLength: Int
    private let supportedCollations: Set<String>
    private let emptyTableInsert: [UInt8]

    init(tablePrefix: String, values: [(String, String)], raw: [(String, String)], supportedCollations: Set<String>) {
        self.tablePrefix = Array(tablePrefix.utf8)
        self.values = ByteReplacer(values)
        self.raw = ByteReplacer(raw)
        self.escapedOld = ByteReplacer(bytePairs: values.map { (WPressMySQLEscape.escape(Array($0.0.utf8)), []) })
        self.hasEmptyOldValue = values.contains { $0.0.isEmpty }
        self.minLength = values.map { $0.0.utf8.count }.min() ?? 0
        self.supportedCollations = Set(supportedCollations.map { $0.lowercased() })
        // set_empty_tables( array( ai1wm_table_prefix() . 'eum_logs' ) )
        self.emptyTableInsert = Array("INSERT INTO `\(tablePrefix)eum_logs`".utf8)
    }

    // MARK: Datei

    /// Liest database.sql zeilenweise, setzt Statements zusammen (Zeilen bis /;\s*$/), schreibt das Ergebnis nach `destination`.
    /// Erste Zeile der Ausgabe: "SET SESSION sql_mode = '';"
    /// - Returns: Anzahl der geschriebenen Statements.
    func transform(source: URL, destination: URL, progress: (Int64, Int64) -> Void) throws -> Int {
        let input = open(source.path, O_RDONLY)
        guard input >= 0 else { throw HafenError(String(localized: "Couldn’t open the database file: \(source.path)")) }
        defer { close(input) }
        var st = stat()
        let total: Int64 = fstat(input, &st) == 0 ? Int64(st.st_size) : 0

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw HafenError(String(localized: "Couldn’t create the file \(destination.path)."))
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var outBuffer: [UInt8] = []
        outBuffer.reserveCapacity(8 << 20)
        outBuffer.append(contentsOf: "SET SESSION sql_mode = '';\n".utf8)

        func flush(force: Bool) throws {
            if outBuffer.count >= (4 << 20) || (force && !outBuffer.isEmpty) {
                try output.write(contentsOf: outBuffer)
                outBuffer.removeAll(keepingCapacity: true)
            }
        }

        var statements = 0
        var query: [UInt8] = []
        query.reserveCapacity(1 << 20)

        func finishQueryIfComplete() throws {
            guard Self.endsWithSemicolon(query) else { return }
            if let result = query.withUnsafeBufferPointer({ transformStatement(Self.trim($0)) }) {
                outBuffer.append(contentsOf: result)
                outBuffer.append(0x0A)
                statements += 1
                try flush(force: false)
            }
            query.removeAll(keepingCapacity: true)
        }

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
            try chunk.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                var lineStart = 0
                while lineStart < n {
                    // fgets: Zeile inklusive "\n".
                    if let nl = memchr(base + lineStart, 0x0A, n - lineStart) {
                        let lineEnd = base.distance(to: nl.assumingMemoryBound(to: UInt8.self)) + 1
                        query.append(contentsOf: UnsafeBufferPointer(start: base + lineStart, count: lineEnd - lineStart))
                        lineStart = lineEnd
                        try finishQueryIfComplete()
                    } else {
                        // Rest der Zeile kommt im nächsten Block.
                        query.append(contentsOf: UnsafeBufferPointer(start: base + lineStart, count: n - lineStart))
                        lineStart = n
                    }
                }
            }
            progress(bytesRead, total)
        }
        // Letzte Zeile ohne "\n" am Dateiende.
        if !query.isEmpty { try finishQueryIfComplete() }
        try flush(force: true)
        return statements
    }

    // MARK: Statement

    /// Port des Schleifenrumpfs von `import()`. `nil` = Statement überspringen.
    func transformStatement(_ stmt: [UInt8]) -> [UInt8]? {
        stmt.withUnsafeBufferPointer { transformStatement(Self.trim($0)) }
    }

    private func transformStatement(_ trimmed: UnsafeBufferPointer<UInt8>) -> [UInt8]? {
        guard trimmed.count > 0 else { return nil }
        // 1. Tabellenpräfixe
        var query = replaceTablePrefixes(trimmed)

        // 2. Zu überspringende Statements
        if shouldIgnore(query) { return nil }

        // 3. CREATE TABLE
        if Self.hasPrefix(query, Array("CREATE TABLE".utf8), caseInsensitive: false) {
            return Self.rewriteCreateTable(query, supportedCollations: supportedCollations)
        }

        // 4. Werte ersetzen, danach Rohwerte
        query = replaceTableValues(query)
        if !raw.isEmpty {
            query = raw.replace(query)
        }
        return query
    }

    // MARK: Präfixe

    /// `replace_table_prefixes_in_query`: bei INSERT nur Tabellenname und Werteanfänge, sonst überall.
    func replaceTablePrefixes(_ p: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        let old = Self.servmaskPrefix
        guard let base = p.baseAddress else { return [] }
        let n = p.count
        var out: [UInt8] = []
        out.reserveCapacity(n + 32)

        if Self.hasPrefix(p, Array("INSERT INTO".utf8), caseInsensitive: true) {
            // Tabellenname steht direkt nach "INSERT INTO `".
            let namePos = 13
            var i = 0
            if n >= namePos + old.count && Self.equalCI(base + namePos, old) {
                out.append(contentsOf: UnsafeBufferPointer(start: base, count: namePos))
                out.append(contentsOf: tablePrefix)
                i = namePos + old.count
            }
            // "('" bzw. ",'" + Präfix am Anfang eines Werts.
            var copied = i
            while i + 2 + old.count <= n {
                let c = base[i]
                if (c == UInt8(ascii: "(") || c == UInt8(ascii: ",")) && base[i + 1] == 0x27 && Self.equalCI(base + i + 2, old) {
                    out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: i + 2 - copied))
                    out.append(contentsOf: tablePrefix)
                    i += 2 + old.count
                    copied = i
                } else {
                    i += 1
                }
            }
            out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: n - copied))
            return out
        }

        // Kein INSERT: alle Vorkommen (str_ireplace).
        var i = 0
        var copied = 0
        while i + old.count <= n {
            if Self.equalCI(base + i, old) {
                out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: i - copied))
                out.append(contentsOf: tablePrefix)
                i += old.count
                copied = i
            } else {
                i += 1
            }
        }
        out.append(contentsOf: UnsafeBufferPointer(start: base + copied, count: n - copied))
        return out
    }

    // MARK: Überspringen

    private static let ignoreMarkers: [[UInt8]] = [
        "'_transient_", "'_site_transient_", "'_wc_session_", "'_wpallimport_session_",
    ].map { Array($0.utf8) }

    /// `should_ignore_query`.
    func shouldIgnore(_ q: [UInt8]) -> Bool {
        q.withUnsafeBufferPointer { p in
            for m in Self.ignoreMarkers where Self.contains(p, m) { return true }
            return Self.hasPrefix(p, emptyTableInsert, caseInsensitive: true)
        }
    }

    // MARK: Werte

    /// `replace_table_values`: alle '…'-Literale entescapen, serialisiert ersetzen, wieder escapen –
    /// aber nur, wenn überhaupt ein alter Wert (escaped) im Statement vorkommt.
    func replaceTableValues(_ q: [UInt8]) -> [UInt8] {
        q.withUnsafeBufferPointer { p -> [UInt8] in
            guard hasEmptyOldValue || escapedOld.containsMatch(p), let base = p.baseAddress else { return q }
            let n = p.count
            var out: [UInt8] = []
            out.reserveCapacity(n + n / 8)
            var unescaped: [UInt8] = []
            var replaced: [UInt8] = []
            var i = 0
            // Regex '((?:[^'\\]++|\\.)*+)' mit /s, als Byte-Scanner.
            while i < n {
                guard let qp = memchr(base + i, 0x27, n - i) else { break }
                let start = base.distance(to: qp.assumingMemoryBound(to: UInt8.self))
                var j = start + 1
                var closed = false
                while j < n {
                    let c = base[j]
                    if c == 0x27 { closed = true; break }
                    if c == 0x5C {
                        if j + 1 >= n { break }   // Backslash am Ende: kein Treffer
                        j += 2
                    } else {
                        j += 1
                    }
                }
                // Ohne schließendes Hochkomma gibt es auch ab späteren Positionen keinen Treffer mehr.
                guard closed else { break }
                out.append(contentsOf: UnsafeBufferPointer(start: base + i, count: start + 1 - i))
                let literal = UnsafeBufferPointer(start: base + start + 1, count: j - start - 1)
                unescaped.removeAll(keepingCapacity: true)
                WPressMySQLEscape.unescape(literal, into: &unescaped)
                if unescaped.count >= minLength {
                    replaced.removeAll(keepingCapacity: true)
                    unescaped.withUnsafeBufferPointer { WPressSerialized.replace($0, values, into: &replaced) }
                    replaced.withUnsafeBufferPointer { WPressMySQLEscape.escape($0, into: &out) }
                } else {
                    unescaped.withUnsafeBufferPointer { WPressMySQLEscape.escape($0, into: &out) }
                }
                out.append(0x27)
                i = j + 1
            }
            if i < n { out.append(contentsOf: UnsafeBufferPointer(start: base + i, count: n - i)) }
            return out
        }
    }

    // MARK: CREATE TABLE

    private struct Rule {
        let regex: NSRegularExpression
        let template: String
        init(_ pattern: String, _ template: String, caseInsensitive: Bool = true, dotAll: Bool = false) {
            var options: NSRegularExpression.Options = []
            if caseInsensitive { options.insert(.caseInsensitive) }
            if dotAll { options.insert(.dotMatchesLineSeparators) }
            regex = try! NSRegularExpression(pattern: pattern, options: options)
            self.template = template
        }
    }

    // PCRE ohne /u arbeitet auf Bytes mit ASCII-Klassen; daher \w, \s, \b und . explizit ausgeschrieben.
    private static let W = "[A-Za-z0-9_]"
    private static let S = "[ \\t\\n\\x0B\\f\\r]"

    private static let createRules: [Rule] = {
        let W = Self.W, S = Self.S
        let nw = "(?![A-Za-z0-9_])"
        let lb = "(?<![`A-Za-z0-9_])"
        let end = "(?=\\n?\\z)"
        return [
            // replace_column_types
            Rule("\(lb)INET4\(nw)(?!\(S)*\\()", "VARCHAR(15)"),
            Rule("\(lb)INET6\(nw)(?!\(S)*\\()", "VARCHAR(45)"),
            Rule("\(lb)UUID\(nw)(?!\(S)*\\()", "CHAR(36)"),
            Rule("\(lb)XMLTYPE\(nw)(?!\(S)*\\()", "LONGTEXT"),
            Rule("\(lb)VECTOR\(S)*\\(\(S)*[0-9]+\(S)*\\)", "BLOB"),
            // replace_column_options
            Rule("AUTOINCREMENT", "AUTO_INCREMENT"),
            Rule("ON\(S)+CONFLICT\(S)+(ROLLBACK|ABORT|FAIL|IGNORE|REPLACE)", ""),
            Rule("COLLATE\(S)+(BINARY|NOCASE|RTRIM)", ""),
            // replace_table_comments
            Rule("/\\*(.+?)\\*/", "", caseInsensitive: false, dotAll: true),
            // replace_table_options
            Rule("`?TYPE`?\(S)*=\(S)*'?(\(W)+)'?", "ENGINE=$1"),
            Rule("`?ENGINE`?\(S)*=\(S)*'?Aria'?", "ENGINE=MyISAM"),
            Rule("`?TRANSACTIONAL`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?PAGE_CHECKSUM`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?TABLE_CHECKSUM`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?ROW_FORMAT`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?PAGE_COMPRESSED`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?PAGE_COMPRESSION_LEVEL`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?ENCRYPTED`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("`?ENCRYPTION_KEY_ID`?\(S)*=\(S)*'?\(W)+'?", ""),
            Rule("(WITH|WITHOUT)\(S)+SYSTEM\(S)+VERSIONING", ""),
            Rule(",?\(S)*WITHOUT\(S)+ROWID", ""),
            Rule(",?\(S)*(?<![A-Za-z0-9_])STRICT\(nw)(?=(?:\(S)*--[^\\n]*)*\(S)*;?\(S)*\(end))", ""),
            // replace_table_constraints
            Rule("\(S)+CONSTRAINT([^\\n]+)REFERENCES([^\\n]+),", ""),
            Rule(",\(S)+CONSTRAINT([^\\n]+)REFERENCES([^\\n]+)", ""),
        ]
    }()

    /// Kollationen nach `COLLATE` (auch `COLLATE=` und in Anführungszeichen).
    private static let collationRegex = try! NSRegularExpression(
        pattern: "(COLLATE\(S)*=?\(S)*['\"]?)((?:utf8mb4|utf8mb3|utf8)_[A-Za-z0-9_]+)",
        options: [.caseInsensitive])

    /// CREATE-Statements werden als ISO-Latin-1 gelesen: jedes Byte ist genau ein Zeichen,
    /// dadurch bleiben beliebige Bytes erhalten und die Regexe wirken wie PCRE ohne /u.
    static func rewriteCreateTable(_ q: [UInt8], supportedCollations: Set<String>) -> [UInt8] {
        guard var s = String(bytes: q, encoding: .isoLatin1) else { return q }
        for rule in createRules {
            s = rule.regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length),
                                                    withTemplate: rule.template)
        }
        if !supportedCollations.isEmpty {
            s = replaceCollations(s, supported: supportedCollations)
        }
        guard let data = s.data(using: .isoLatin1) else { return q }
        return [UInt8](data)
    }

    /// Nicht unterstützte Kollationen ersetzen (statt der versionsabhängigen Liste des Plugins).
    static func replaceCollations(_ s: String, supported: Set<String>) -> String {
        let ns = s as NSString
        let matches = collationRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var result = ""
        var last = 0
        for m in matches {
            let r = m.range(at: 2)
            let name = ns.substring(with: r)
            guard let replacement = collationReplacement(name.lowercased(), supported: supported) else { continue }
            result += ns.substring(with: NSRange(location: last, length: r.location - last))
            result += replacement
            last = r.location + r.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// `nil` = Kollation unverändert lassen.
    static func collationReplacement(_ name: String, supported: Set<String>) -> String? {
        if supported.contains(name) { return nil }
        if name.hasPrefix("utf8mb4_") {
            return supported.contains("utf8mb4_unicode_520_ci") ? "utf8mb4_unicode_520_ci" : "utf8mb4_unicode_ci"
        }
        // utf8 und utf8mb3 sind Aliase; utf8mb4-Kollationen passen nicht zum Zeichensatz utf8mb3.
        let suffix = name.hasPrefix("utf8mb3_") ? String(name.dropFirst(8)) : String(name.dropFirst(5))
        if supported.contains("utf8_" + suffix) || supported.contains("utf8mb3_" + suffix) { return nil }
        for candidate in ["utf8mb3_unicode_520_ci", "utf8_unicode_520_ci", "utf8mb3_unicode_ci", "utf8_unicode_ci",
                          "utf8mb3_general_ci", "utf8_general_ci"] where supported.contains(candidate) {
            return candidate
        }
        return nil
    }

    // MARK: Byte-Hilfen

    /// PHP `trim`: " \t\n\r\0\x0B" an beiden Enden.
    static func trim(_ p: UnsafeBufferPointer<UInt8>) -> UnsafeBufferPointer<UInt8> {
        func isTrim(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x00 || c == 0x0B }
        var s = 0, e = p.count
        while s < e && isTrim(p[s]) { s += 1 }
        while e > s && isTrim(p[e - 1]) { e -= 1 }
        return UnsafeBufferPointer(rebasing: p[s..<e])
    }

    /// `preg_match('/;\s*$/', $query)`.
    static func endsWithSemicolon(_ q: [UInt8]) -> Bool {
        var i = q.count - 1
        while i >= 0 {
            let c = q[i]
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0B || c == 0x0C || c == 0x0D { i -= 1; continue }
            return c == UInt8(ascii: ";")
        }
        return false
    }

    @inline(__always)
    private static func equalCI(_ p: UnsafePointer<UInt8>, _ k: [UInt8]) -> Bool {
        for j in 0..<k.count where WPressReplacements.asciiLower(p[j]) != WPressReplacements.asciiLower(k[j]) {
            return false
        }
        return true
    }

    private static func hasPrefix(_ p: UnsafeBufferPointer<UInt8>, _ k: [UInt8], caseInsensitive: Bool) -> Bool {
        guard p.count >= k.count, let base = p.baseAddress else { return k.isEmpty }
        if caseInsensitive { return equalCI(base, k) }
        return memcmp(base, k, k.count) == 0
    }

    private static func hasPrefix(_ q: [UInt8], _ k: [UInt8], caseInsensitive: Bool) -> Bool {
        q.withUnsafeBufferPointer { hasPrefix($0, k, caseInsensitive: caseInsensitive) }
    }

    private static func contains(_ p: UnsafeBufferPointer<UInt8>, _ k: [UInt8]) -> Bool {
        guard let base = p.baseAddress, p.count >= k.count else { return false }
        return k.withUnsafeBufferPointer { kp in memmem(base, p.count, kp.baseAddress, k.count) != nil }
    }
}
