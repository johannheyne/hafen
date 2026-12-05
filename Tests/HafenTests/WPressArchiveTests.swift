import XCTest
@testable import Hafen

/// .wpress-Leser – mit synthetisch erzeugten Archiven in einem frischen Temp-Verzeichnis.
final class WPressArchiveTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("HafenTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir { try? fm.removeItem(at: dir) }
    }

    // MARK: Hilfsfunktionen

    private func field(_ s: String, _ n: Int) -> [UInt8] {
        var b = Array(s.utf8.prefix(n))
        b += [UInt8](repeating: 0, count: n - b.count)
        return b
    }

    private func header(path: String, size: Int, mtime: Int = 1_700_000_000, crc: String = "") -> [UInt8] {
        let comps = path.split(separator: "/").map(String.init)
        let name = comps.last ?? path
        let dirPart = comps.count > 1 ? comps.dropLast().joined(separator: "/") : "."
        return field(name, 255) + field(String(size), 14) + field(String(mtime), 12) + field(dirPart, 4088) + field(crc, 8)
    }

    private func adler32(_ d: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for x in d { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        return (b << 16) | a
    }

    /// Ein Chunk wie im Plugin: 4 Byte Länge (BE) + zlib-Daten.
    private func chunk(_ data: [UInt8]) throws -> [UInt8] {
        let deflated = [UInt8](try (Data(data) as NSData).compressed(using: .zlib) as Data)
        let a = adler32(data)
        let z = [0x78, 0x9C] + deflated + [UInt8(a >> 24), UInt8((a >> 16) & 255), UInt8((a >> 8) & 255), UInt8(a & 255)]
        let n = z.count
        return [UInt8(n >> 24), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)] + z
    }

    private func compressed(_ data: [UInt8], chunkSize: Int = 512_000) throws -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i < data.count {
            out += try chunk(Array(data[i..<min(i + chunkSize, data.count)]))
            i += chunkSize
        }
        return out
    }

    private func eof(v2: Bool, sizeBefore: Int) -> [UInt8] {
        v2 ? field("", 255) + field(String(sizeBefore), 14) + [UInt8](repeating: 0, count: 4100) + Array("deadbeef".utf8)
           : [UInt8](repeating: 0, count: 4377)
    }

    private func makeArchive(_ files: [(String, [UInt8])], v2: Bool = false, name: String = "a.wpress") throws -> URL {
        var bytes: [UInt8] = []
        for (p, d) in files { bytes += header(path: p, size: d.count) + d }
        bytes += eof(v2: v2, sizeBefore: bytes.count)
        let url = dir.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private func utf8(_ s: String) -> [UInt8] { Array(s.utf8) }

    private func read(_ rel: String, in base: URL) throws -> String {
        String(decoding: try Data(contentsOf: base.appendingPathComponent(rel)), as: UTF8.self)
    }

    // MARK: Format

    func testEntriesV1() throws {
        let url = try makeArchive([("package.json", utf8("{}")), ("themes/x/style.css", utf8("body{}")), ("empty.txt", [])])
        let a = try WPressArchive(url: url)
        let e = try a.entries()
        XCTAssertEqual(e.map(\.path), ["package.json", "themes/x/style.css", "empty.txt"])
        XCTAssertEqual(e.map(\.size), [2, 6, 0])
        XCTAssertEqual(e[0].mtime, 1_700_000_000)
        XCTAssertEqual(e[0].dataOffset, 4377)
        XCTAssertEqual(e[1].dataOffset, 4377 + 2 + 4377)
        XCTAssertTrue(try a.hasEntry("themes/x/style.css"))
        XCTAssertFalse(try a.hasEntry("database.sql"))
        XCTAssertEqual(a.fileSize, UInt64(try Data(contentsOf: url).count))
    }

    func testEntriesV2Eof() throws {
        let a = try WPressArchive(url: try makeArchive([("a.txt", utf8("x"))], v2: true))
        XCTAssertEqual(try a.entries().map(\.path), ["a.txt"])
    }

    func testBackslashPathAndLegacyHeader() throws {
        // Älteres Format: path 4096 Bytes ohne CRC; Backslashes werden zu „/“.
        var bytes = field("f.txt", 255) + field("1", 14) + field("5", 12) + field("sub\\dir", 4096) + utf8("Z")
        bytes += eof(v2: false, sizeBefore: 0)
        let url = dir.appendingPathComponent("old.wpress")
        try Data(bytes).write(to: url)
        let e = try WPressArchive(url: url).entries()
        XCTAssertEqual(e.map(\.path), ["sub/dir/f.txt"])
    }

    func testTruncatedArchiveFails() throws {
        let url = try makeArchive([("a.txt", utf8("hello"))])
        var d = try Data(contentsOf: url)
        d.removeLast(100)
        let cut = dir.appendingPathComponent("cut.wpress")
        try d.write(to: cut)
        XCTAssertThrowsError(try WPressArchive(url: cut))
        // Zu kurz / leer
        let tiny = dir.appendingPathComponent("tiny.wpress")
        try Data([1, 2, 3]).write(to: tiny)
        XCTAssertThrowsError(try WPressArchive(url: tiny))
        XCTAssertThrowsError(try WPressArchive(url: dir.appendingPathComponent("gibtsnicht.wpress")))
    }

    func testHeaderPointingBeyondFileFails() throws {
        // Gültiger EOF am Ende, aber ein Eintrag behauptet mehr Inhalt, als vorhanden ist.
        var bytes = header(path: "big.bin", size: 10_000_000) + [UInt8](repeating: 1, count: 10)
        bytes += eof(v2: false, sizeBefore: 0)
        let url = dir.appendingPathComponent("lie.wpress")
        try Data(bytes).write(to: url)
        let a = try WPressArchive(url: url)
        XCTAssertThrowsError(try a.entries())
    }

    // MARK: Entpacken

    func testExtractPlainAndMtime() throws {
        let url = try makeArchive([("themes/t/a.txt", utf8("Hallo Größe"))])
        let a = try WPressArchive(url: url)
        let e = try XCTUnwrap(a.entries().first)
        let out = dir.appendingPathComponent("out/deep/a.txt")
        try a.extract(e, to: out, compression: nil)
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8), "Hallo Größe")
        let m = try XCTUnwrap(fm.attributesOfItem(atPath: out.path)[.modificationDate] as? Date)
        XCTAssertEqual(m.timeIntervalSince1970, 1_700_000_000, accuracy: 1)
    }

    func testExtractGzipChunks() throws {
        let big = (0..<1_300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ ($0 >> 8)) }  // 3 Chunks
        let small = utf8("kleine Datei äöü")
        let pkg = utf8(#"{"Compression":{"Enabled":true,"Type":"gzip"}}"#)
        let url = try makeArchive([("package.json", pkg), ("uploads/big.bin", try compressed(big)),
                                   ("uploads/small.txt", try compressed(small)), ("uploads/leer.txt", [])])
        let a = try WPressArchive(url: url)
        XCTAssertEqual(try a.readPackage().compression, "gzip")
        let e = try a.entries()
        let out = dir.appendingPathComponent("o")
        try a.extract(e[1], to: out.appendingPathComponent("big.bin"), compression: "gzip")
        try a.extract(e[2], to: out.appendingPathComponent("small.txt"), compression: "gzip")
        try a.extract(e[3], to: out.appendingPathComponent("leer.txt"), compression: "gzip")
        XCTAssertEqual([UInt8](try Data(contentsOf: out.appendingPathComponent("big.bin"))), big)
        XCTAssertEqual(try read("small.txt", in: out), "kleine Datei äöü")
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("leer.txt")).count, 0)
        // package.json bleibt auch bei aktiver Kompression unkomprimiert.
        try a.extract(e[0], to: out.appendingPathComponent("package.json"), compression: "gzip")
        XCTAssertEqual([UInt8](try Data(contentsOf: out.appendingPathComponent("package.json"))), pkg)
    }

    func testCorruptGzipFailsAndLeavesNoFile() throws {
        let url = try makeArchive([("x.txt", [0, 0, 0, 20] + [UInt8](repeating: 7, count: 20))])
        let a = try WPressArchive(url: url)
        let out = dir.appendingPathComponent("x.txt")
        XCTAssertThrowsError(try a.extract(try XCTUnwrap(a.entries().first), to: out, compression: "gzip"))
        XCTAssertFalse(fm.fileExists(atPath: out.path))
        XCTAssertThrowsError(try a.extract(try XCTUnwrap(a.entries().first), to: out, compression: "bzip2"))
    }

    func testExtractSiteAppliesRules() throws {
        let files: [(String, [UInt8])] = [
            ("package.json", utf8("{}")),
            ("database.sql", utf8("SELECT 1;")),
            ("themes/t/style.css", utf8("css")),
            ("uploads/2024/bild.jpg", utf8("img")),
            ("db.php", utf8("x")),                                 // Dropin im Wurzelverzeichnis
            ("plugins/p/db.php", utf8("ok")),                      // nicht im Wurzelverzeichnis
            ("uploads/elementor/css/post-1.css", utf8("x")),
            ("mu-plugins/wpcomsh/a.php", utf8("x")),
            ("mu-plugins/eigenes.php", utf8("ok")),
            ("cache.less.cache", utf8("x")),
            ("../evil.txt", utf8("x")),
            ("a/../../evil2.txt", utf8("x")),
        ]
        let a = try WPressArchive(url: try makeArchive(files))
        let content = dir.appendingPathComponent("site/wp-content")
        let sql = dir.appendingPathComponent("tmp/database.sql")
        var last: (Int64, Int64) = (0, 0)
        let r = try a.extractSite(contentDir: content, databaseFile: sql, compression: nil) { last = ($0, $1) }
        XCTAssertEqual(r.files, 5)
        XCTAssertEqual(last.0, last.1)
        XCTAssertGreaterThan(last.1, 0)
        XCTAssertEqual(try String(contentsOf: sql, encoding: .utf8), "SELECT 1;")
        XCTAssertEqual(try read("themes/t/style.css", in: content), "css")
        XCTAssertEqual(try read("plugins/p/db.php", in: content), "ok")
        XCTAssertEqual(try read("mu-plugins/eigenes.php", in: content), "ok")
        for gone in ["db.php", "uploads/elementor/css/post-1.css", "mu-plugins/wpcomsh/a.php", "cache.less.cache"] {
            XCTAssertFalse(fm.fileExists(atPath: content.appendingPathComponent(gone).path), gone)
        }
        // Traversal wurde nirgends geschrieben.
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("site/evil.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("evil2.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("site/evil2.txt").path))
        XCTAssertTrue(r.skipped.contains("../evil.txt"))
        XCTAssertTrue(r.skipped.contains("a/../../evil2.txt"))
        XCTAssertTrue(r.skipped.contains("db.php"))
    }

    // MARK: Regeln

    func testRules() {
        typealias R = WPressRules
        XCTAssertEqual(R.destination(for: "package.json"), .skip)
        XCTAssertEqual(R.destination(for: "multisite.json"), .skip)
        XCTAssertEqual(R.destination(for: "database.sql"), .database)
        XCTAssertEqual(R.destination(for: "object-cache.php"), .skip)
        XCTAssertEqual(R.destination(for: "themes/functions.php"), .skip)
        XCTAssertEqual(R.destination(for: "themes/x/functions.php"), .content("themes/x/functions.php"))
        XCTAssertEqual(R.destination(for: "uploads/elementor/css"), .skip)
        XCTAssertEqual(R.destination(for: "uploads/elementor/css/a.css"), .skip)
        XCTAssertEqual(R.destination(for: "uploads/elementor/cssx/a.css"), .content("uploads/elementor/cssx/a.css"))
        XCTAssertEqual(R.destination(for: "uploads/elementor/other.css"), .content("uploads/elementor/other.css"))
        XCTAssertEqual(R.destination(for: "mu-plugins/0-sqlite.php"), .skip)
        XCTAssertEqual(R.destination(for: "mu-plugins/sqlite-database-integration/x.php"), .skip)
        XCTAssertEqual(R.destination(for: "mu-plugins/other.php"), .content("mu-plugins/other.php"))
        XCTAssertEqual(R.destination(for: "database/x.sqlite"), .skip)
        XCTAssertEqual(R.destination(for: "database/db-path.php"), .skip)
        XCTAssertEqual(R.destination(for: "./uploads//a.jpg"), .content("uploads/a.jpg"))
        XCTAssertEqual(R.destination(for: "../x"), .skip)
    }

    func testSafeRelativePath() {
        XCTAssertEqual(WPressRules.safeRelativePath("a/./b//c.txt"), "a/b/c.txt")
        XCTAssertEqual(WPressRules.safeRelativePath("a\\b.txt"), "a/b.txt")
        XCTAssertNil(WPressRules.safeRelativePath("../x"))
        XCTAssertNil(WPressRules.safeRelativePath("a/../x"))
        XCTAssertNil(WPressRules.safeRelativePath("/etc/passwd"))
        XCTAssertNil(WPressRules.safeRelativePath("C:\\x"))
        XCTAssertNil(WPressRules.safeRelativePath(""))
        XCTAssertNil(WPressRules.safeRelativePath("."))
    }

    // MARK: package.json

    func testPackageDecodingFull() throws {
        let json = """
        {"SiteURL":"https://www.kunde.de","HomeURL":"https://kunde.de","InternalSiteURL":"http://kunde.de","InternalHomeURL":false,
         "Replace":{"OldValues":["a","b"],"NewValues":["c","d"]},"NoEmailReplace":true,
         "Plugin":{"Version":"7.114"},"WordPress":{"Version":"6.5.2","Absolute":"/var/www/","Content":"/var/www/wp-content","UploadsURL":"https://kunde.de/wp-content/uploads"},
         "Database":{"Version":"8.0","Prefix":"xy_"},"PHP":{"Version":"8.2.1"},
         "Plugins":["a/a.php","b/b.php"],"Template":"tpl","Stylesheet":"tpl-child","Encrypted":false,
         "Compression":{"Enabled":true,"Type":"gzip"}}
        """
        let p = try JSONDecoder().decode(WPressPackage.self, from: Data(json.utf8))
        XCTAssertEqual(p.siteURL, "https://www.kunde.de")
        XCTAssertEqual(p.homeURL, "https://kunde.de")
        XCTAssertEqual(p.internalSiteURL, "http://kunde.de")
        XCTAssertNil(p.internalHomeURL)
        XCTAssertEqual(p.replaceOld, ["a", "b"])
        XCTAssertEqual(p.replaceNew, ["c", "d"])
        XCTAssertTrue(p.noEmailReplace)
        XCTAssertEqual(p.pluginVersion, "7.114")
        XCTAssertEqual(p.wordPressVersion, "6.5.2")
        XCTAssertEqual(p.absolutePath, "/var/www/")
        XCTAssertEqual(p.contentDir, "/var/www/wp-content")
        XCTAssertEqual(p.uploadsURL, "https://kunde.de/wp-content/uploads")
        XCTAssertEqual(p.databasePrefix, "xy_")
        XCTAssertEqual(p.phpVersion, "8.2.1")
        XCTAssertEqual(p.plugins, ["a/a.php", "b/b.php"])
        XCTAssertEqual(p.template, "tpl")
        XCTAssertEqual(p.stylesheet, "tpl-child")
        XCTAssertFalse(p.isEncrypted)
        XCTAssertEqual(p.compression, "gzip")
    }

    func testPackageDecodingTolerant() throws {
        let p = try JSONDecoder().decode(WPressPackage.self, from: Data(
            #"{"SiteURL":false,"Replace":false,"Plugins":false,"Template":false,"Stylesheet":false,"WordPress":false,"Compression":{"Enabled":false,"Type":"gzip"}}"#.utf8))
        XCTAssertNil(p.siteURL)
        XCTAssertEqual(p.replaceOld, [])
        XCTAssertEqual(p.plugins, [])
        XCTAssertNil(p.template)
        XCTAssertNil(p.stylesheet)
        XCTAssertNil(p.compression)
        XCTAssertFalse(p.noEmailReplace)
        XCTAssertEqual(try JSONDecoder().decode(WPressPackage.self, from: Data("{}".utf8)), WPressPackage())
    }

    func testEncryptedDetected() throws {
        let p = try JSONDecoder().decode(WPressPackage.self, from: Data(#"{"Encrypted":true}"#.utf8))
        XCTAssertTrue(p.isEncrypted)
        let a = try WPressArchive(url: try makeArchive([("package.json", utf8(#"{"Encrypted":true}"#))]))
        XCTAssertTrue(try a.readPackage().isEncrypted)
    }

    func testReadPackageMissing() throws {
        let a = try WPressArchive(url: try makeArchive([("a.txt", utf8("x"))]))
        XCTAssertThrowsError(try a.readPackage())
    }
}
