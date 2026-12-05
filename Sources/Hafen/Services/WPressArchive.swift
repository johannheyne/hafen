import Foundation

// Leser für .wpress-Archive (All-in-One WP Migration). Format siehe
// lib/vendor/servmask/archiver/*.php des Plugins: pro Datei ein Header mit 4377 Bytes
// (name 255 | size 14 | mtime 12 | path 4088 | crc32 8), danach der Inhalt.

/// Inhalt von `package.json`. Alle Felder sind tolerant dekodiert: fehlende Schlüssel oder
/// Werte mit unerwartetem Typ (z. B. `false`) ergeben `nil`, leere Liste bzw. `false`.
struct WPressPackage: Decodable, Equatable {
    var siteURL: String?
    var homeURL: String?
    var internalSiteURL: String?
    var internalHomeURL: String?
    var replaceOld: [String] = []
    var replaceNew: [String] = []
    var noEmailReplace: Bool = false
    var pluginVersion: String?
    var wordPressVersion: String?
    var absolutePath: String?
    var contentDir: String?
    var uploadsURL: String?
    var databasePrefix: String?
    var phpVersion: String?
    var plugins: [String] = []
    var template: String?
    var stylesheet: String?
    var isEncrypted: Bool = false
    /// "gzip" / "bzip2"; `nil`, wenn die Kompression nicht aktiv ist.
    var compression: String?

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Key.self)

        func string(_ c: KeyedDecodingContainer<Key>, _ k: String) -> String? {
            try? c.decode(String.self, forKey: Key(k))
        }
        func strings(_ c: KeyedDecodingContainer<Key>, _ k: String) -> [String] {
            (try? c.decode([String].self, forKey: Key(k))) ?? []
        }
        func nested(_ c: KeyedDecodingContainer<Key>, _ k: String) -> KeyedDecodingContainer<Key>? {
            try? c.nestedContainer(keyedBy: Key.self, forKey: Key(k))
        }

        siteURL = string(root, "SiteURL")
        homeURL = string(root, "HomeURL")
        internalSiteURL = string(root, "InternalSiteURL")
        internalHomeURL = string(root, "InternalHomeURL")
        if let r = nested(root, "Replace") {
            replaceOld = strings(r, "OldValues")
            replaceNew = strings(r, "NewValues")
        }
        // Im Plugin genügt das Vorhandensein des Schlüssels.
        noEmailReplace = root.contains(Key("NoEmailReplace"))
        if let p = nested(root, "Plugin") { pluginVersion = string(p, "Version") }
        if let w = nested(root, "WordPress") {
            wordPressVersion = string(w, "Version")
            absolutePath = string(w, "Absolute")
            contentDir = string(w, "Content")
            uploadsURL = string(w, "UploadsURL")
        }
        if let d = nested(root, "Database") { databasePrefix = string(d, "Prefix") }
        if let p = nested(root, "PHP") { phpVersion = string(p, "Version") }
        plugins = strings(root, "Plugins")
        template = string(root, "Template")
        stylesheet = string(root, "Stylesheet")
        isEncrypted = (try? root.decode(Bool.self, forKey: Key("Encrypted"))) ?? false
        if let c = nested(root, "Compression"),
           (try? c.decode(Bool.self, forKey: Key("Enabled"))) == true {
            compression = string(c, "Type") ?? "gzip"
        }
    }
}

struct WPressEntry: Equatable {
    /// Relativ zu wp-content, mit „/“ als Trenner.
    let path: String
    let size: Int64
    let mtime: Int
    let dataOffset: UInt64
}

struct WPressExtractionResult {
    var files: Int
    var skipped: [String]
}

enum WPressRules {
    enum Destination: Equatable {
        /// Datei nach wp-content (bereinigter relativer Pfad).
        case content(String)
        case database
        case skip
    }

    private static let dropIns: Set<String> = [
        "advanced-cache.php", "db.php", "db-error.php", "install.php", "maintenance.php",
        "object-cache.php", "php-error.php", "fatal-error-handler.php", "sunrise.php",
        "blog-deleted.php", "blog-inactive.php", "blog-suspended.php",
    ]

    private static let skipPrefixes = [
        "uploads/elementor/css", "uploads/civicrm/civicrm.settings.php", "uploads/civicrm/templates_c",
        "uploads/civicrm/ConfigAndLog", "uploads/civicrm/upload", "uploads/civicrm/dynamic",
        "database/db-path.php",
    ]

    private static let muPlugins = [
        "endurance-page-cache.php", "endurance-php-edge.php", "endurance-browser-cache.php",
        "gd-system-plugin.php", "wp-stack-cache.php", "wpcomsh-loader.php", "wpcomsh",
        "mu-plugin.php", "wpe-wp-sign-on-plugin.php", "wpengine-security-auditor.php",
        "aaa-wp-cerber.php", "sqlite-database-integration", "0-sqlite.php", "eos-deactivate-plugins.php",
    ]

    private static let skipSuffixes = [".less.cache", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".sqlite-journal"]

    static func destination(for path: String) -> Destination {
        guard let p = safeRelativePath(path) else { return .skip }
        if p == "package.json" || p == "multisite.json" { return .skip }
        if p == "database.sql" { return .database }
        if !p.contains("/"), dropIns.contains(p) { return .skip }
        if p == "themes/functions.php" { return .skip }
        for x in skipPrefixes where (p + "/").hasPrefix(x + "/") { return .skip }
        for x in muPlugins where (p + "/").hasPrefix("mu-plugins/" + x + "/") { return .skip }
        for s in skipSuffixes where p.hasSuffix(s) { return .skip }
        return .content(p)
    }

    /// Bereinigt einen Archivpfad. `nil` bei absolutem Pfad, „..“-Komponente oder leerem Ergebnis;
    /// „.“-Komponenten und doppelte Schrägstriche werden entfernt.
    static func safeRelativePath(_ s: String) -> String? {
        let n = s.replacingOccurrences(of: "\\", with: "/")
        if n.hasPrefix("/") { return nil }
        if n.utf8.count >= 2, let f = n.unicodeScalars.first, f.isASCII, f.properties.isAlphabetic,
           n.unicodeScalars.dropFirst().first == ":" { return nil }
        if n.contains("\0") { return nil }
        var parts: [Substring] = []
        for c in n.split(separator: "/", omittingEmptySubsequences: true) {
            if c == "." { continue }
            if c == ".." { return nil }
            parts.append(c)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }
}

final class WPressArchive {
    static let headerSize = 4377
    private static let chunkLimit = 512_000 + 1024

    let url: URL
    let fileSize: UInt64
    private let handle: FileHandle

    init(url: URL) throws {
        self.url = url
        guard let h = try? FileHandle(forReadingFrom: url) else {
            throw HafenError(String(localized: "The archive can’t be opened: \(url.lastPathComponent)"))
        }
        handle = h
        guard let end = try? h.seekToEnd() else {
            try? h.close()
            throw HafenError(String(localized: "The archive can’t be read: \(url.lastPathComponent)"))
        }
        fileSize = end
        let invalid = HafenError(String(localized: "Archive incomplete or not a .wpress file"))
        guard end >= UInt64(Self.headerSize) else { try? h.close(); throw invalid }
        let block = try? Self.read(h, at: end - UInt64(Self.headerSize), count: Self.headerSize)
        guard let block, Self.isEOF(block) else { try? h.close(); throw invalid }
    }

    deinit { try? handle.close() }

    // MARK: Low-Level

    private static func read(_ h: FileHandle, at offset: UInt64, count: Int) throws -> [UInt8] {
        try h.seek(toOffset: offset)
        guard let d = try h.read(upToCount: count), d.count == count else {
            throw HafenError(String(localized: "Archive incomplete: file ends unexpectedly."))
        }
        return [UInt8](d)
    }

    /// v1: alles Nullbytes. v2: Namensfeld und Bytes 269..<4369 leer, Größenfeld Ziffern, CRC 8 Hex-Zeichen.
    private static func isEOF(_ b: [UInt8]) -> Bool {
        guard b.count == headerSize, b[0..<255].allSatisfy({ $0 == 0 }),
              b[269..<4369].allSatisfy({ $0 == 0 }) else { return false }
        let crc = b[4369..<4377]
        if crc.allSatisfy({ $0 == 0 }) { return b[255..<269].allSatisfy { $0 == 0 } }
        let hex = crc.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) || ($0 >= 0x41 && $0 <= 0x46) }
        let sizeOK = b[255..<269].allSatisfy { $0 == 0 || ($0 >= 0x30 && $0 <= 0x39) }
        return hex && sizeOK
    }

    /// Wie PHP `trim()`: NUL und Leerraum an beiden Enden entfernen.
    private static func trimmed(_ s: ArraySlice<UInt8>) -> String {
        let junk: Set<UInt8> = [0, 0x20, 0x09, 0x0A, 0x0D, 0x0B]
        var lo = s.startIndex, hi = s.endIndex
        while lo < hi, junk.contains(s[lo]) { lo += 1 }
        while hi > lo, junk.contains(s[hi - 1]) { hi -= 1 }
        return String(decoding: s[lo..<hi], as: UTF8.self)
    }

    // MARK: Einträge

    func entries() throws -> [WPressEntry] {
        var result: [WPressEntry] = []
        var offset: UInt64 = 0
        while true {
            guard offset + UInt64(Self.headerSize) <= fileSize else {
                throw HafenError(String(localized: "Archive incomplete: end block is missing."))
            }
            let b = try Self.read(handle, at: offset, count: Self.headerSize)
            let name = Self.trimmed(b[0..<255])
            if name.isEmpty { break }
            let size = Int64(Self.trimmed(b[255..<269])) ?? 0
            let mtime = Int(Self.trimmed(b[269..<281])) ?? 0
            let dir = Self.trimmed(b[281..<4369])
            let joined = (dir.isEmpty || dir == ".") ? name : dir + "/" + name
            let path = joined.replacingOccurrences(of: "\\", with: "/")
            let dataOffset = offset + UInt64(Self.headerSize)
            guard size >= 0, dataOffset + UInt64(size) <= fileSize else {
                throw HafenError(String(localized: "Archive incomplete: “\(path)” is truncated."))
            }
            result.append(WPressEntry(path: path, size: size, mtime: mtime, dataOffset: dataOffset))
            offset = dataOffset + UInt64(size)
        }
        return result
    }

    func hasEntry(_ path: String) throws -> Bool {
        try entries().contains { $0.path == path }
    }

    func readPackage() throws -> WPressPackage {
        guard let e = try entries().first(where: { $0.path == "package.json" }) else {
            throw HafenError(String(localized: "The archive is missing package.json – not a valid WordPress backup."))
        }
        guard e.size < 16_000_000 else { throw HafenError(String(localized: "package.json is implausibly large.")) }
        try handle.seek(toOffset: e.dataOffset)
        let data = try handle.read(upToCount: Int(e.size)) ?? Data()
        do { return try JSONDecoder().decode(WPressPackage.self, from: data) }
        catch { throw HafenError(String(localized: "package.json can’t be read: \(error.localizedDescription)")) }
    }

    // MARK: Entpacken

    /// Entpackt eine Datei. `compression`: „gzip“ oder `nil` (unkomprimiert).
    func extract(_ entry: WPressEntry, to destination: URL, compression: String?) throws {
        try extract(entry, to: destination, compression: compression, progress: { _ in })
    }

    private func extract(_ entry: WPressEntry, to destination: URL, compression: String?,
                         progress: (Int64) -> Void) throws {
        let fm = FileManager.default
        if let c = compression, c.lowercased() != "gzip" {
            throw HafenError(String(localized: "The compression “\(c)” isn’t supported (gzip only)."))
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        guard fm.createFile(atPath: destination.path, contents: nil),
              let out = try? FileHandle(forWritingTo: destination) else {
            throw HafenError(String(localized: "The file can’t be written: \(destination.path)"))
        }
        var finished = false
        defer {
            try? out.close()
            if !finished { try? fm.removeItem(at: destination) }
        }

        let exempt = entry.path == "package.json" || entry.path == "multisite.json"
        var pos = entry.dataOffset
        let end = entry.dataOffset + UInt64(entry.size)

        if compression == nil || exempt {
            while pos < end {
                let n = Int(min(1_048_576, end - pos))
                let block = try Self.read(handle, at: pos, count: n)
                try out.write(contentsOf: block)
                pos += UInt64(n)
                progress(Int64(n))
            }
        } else {
            while pos < end {
                guard end - pos >= 4 else { throw HafenError(String(localized: "Corrupted data block in “\(entry.path)”.")) }
                let h = try Self.read(handle, at: pos, count: 4)
                let len = (Int(h[0]) << 24) | (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3])
                guard len >= 6, len <= Self.chunkLimit * 2, pos + 4 + UInt64(len) <= end else {
                    throw HafenError(String(localized: "Corrupted data block in “\(entry.path)”."))
                }
                let z = try Self.read(handle, at: pos + 4, count: len)
                try out.write(contentsOf: try Self.inflateZlib(z, path: entry.path))
                pos += 4 + UInt64(len)
                progress(Int64(4 + len))
            }
        }
        try out.close()
        try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(entry.mtime))],
                              ofItemAtPath: destination.path)
        finished = true
    }

    /// zlib-Format (RFC 1950): 2 Byte Header + Deflate + 4 Byte Adler32.
    private static func inflateZlib(_ z: [UInt8], path: String) throws -> Data {
        guard z.count >= 6, z[0] & 0x0F == 8 else { throw HafenError(String(localized: "Corrupted data block in “\(path)”.")) }
        let raw = Data(z[2..<(z.count - 4)])
        do { return try (raw as NSData).decompressed(using: .zlib) as Data }
        catch { throw HafenError(String(localized: "The data block in “\(path)” can’t be extracted.")) }
    }

    /// Entpackt die Website: wp-content-Dateien nach `contentDir`, database.sql nach `databaseFile`.
    func extractSite(contentDir: URL, databaseFile: URL, compression: String?,
                     progress: (Int64, Int64) -> Void) throws -> WPressExtractionResult {
        let all = try entries()
        var skipped: [String] = []
        var jobs: [(WPressEntry, URL)] = []
        let base = contentDir.standardizedFileURL
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        for e in all {
            switch WPressRules.destination(for: e.path) {
            case .database:
                jobs.append((e, databaseFile))
            case .content(let rel):
                let target = base.appendingPathComponent(rel).standardizedFileURL
                guard target.path.hasPrefix(basePath) else { skipped.append(e.path); continue }
                jobs.append((e, target))
            case .skip:
                if e.path != "package.json" { skipped.append(e.path) }
            }
        }
        let total = jobs.reduce(Int64(0)) { $0 + $1.0.size }
        var done: Int64 = 0
        progress(0, total)
        for (e, target) in jobs {
            let before = done
            try extract(e, to: target, compression: compression) { n in
                done += n
                progress(done, total)
            }
            done = before + e.size
        }
        progress(total, total)
        return WPressExtractionResult(files: jobs.count, skipped: skipped)
    }
}
