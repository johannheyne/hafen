import Foundation
import CryptoKit

/// WordPress-Core herunterladen, installieren und `wp-config.php` erzeugen.
enum WordPressCore {
    static var cacheDir: URL { Paths.cache.appendingPathComponent("wordpress", isDirectory: true) }

    /// Versionsnummer für den Download, z. B. "6.4.3" oder Vorabversionen wie "7.2-RC4"/"6.5-beta1"
    /// (liegen unter derselben URL). Ungültiges/leer → aktuelle Version; nicht ladbare (z. B. Nightly) → 404 → aktuelle.
    static func validVersion(_ v: String?) -> String? {
        guard let v, v.range(of: #"^[0-9]+(\.[0-9]+){1,2}(-[A-Za-z0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
        return v
    }

    /// Installiert WordPress in `directory` (aus `wp-content` nur index.php und Standard-Themes;
    /// `fullContent`: den ganzen Inhalt von `wp-content` wie bei einer normalen Neuinstallation).
    /// `version` nil oder nicht ladbar (404) → aktuelle Version.
    /// Liefert die installierte Version („aktuelle Version“, wenn die gewünschte nicht ladbar war).
    @discardableResult
    static func install(version: String?, into directory: URL, fullContent: Bool = false) async throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: Paths.tmp, withIntermediateDirectories: true)
        let (zip, installed) = try await obtainZip(version: validVersion(version))
        let work = Paths.tmp.appendingPathComponent("wp-core-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let r = await Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard r.ok else {
            try? fm.removeItem(at: zip)   // möglicherweise beschädigter Cache
            throw HafenError(String(localized: "Couldn’t extract the WordPress archive:\n\(r.output.suffix(400))"))
        }
        let root = work.appendingPathComponent("wordpress", isDirectory: true)
        guard fm.fileExists(atPath: root.path) else { throw HafenError(String(localized: "The WordPress archive has an unexpected structure.")) }
        for item in try fm.contentsOfDirectory(atPath: root.path) where item != "wp-content" {
            let target = directory.appendingPathComponent(item)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: root.appendingPathComponent(item), to: target)
        }
        // Aus wp-content nur index.php und die Standard-Themes übernehmen (Rückfall-Theme, falls das Backup
        // ohne Themes exportiert wurde); Standard-Plugins wie Akismet bleiben weg. Das Backup überschreibt
        // gleichnamige Dateien beim Entpacken.
        let content = directory.appendingPathComponent("wp-content", isDirectory: true)
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        let sourceContent = root.appendingPathComponent("wp-content", isDirectory: true)
        let items = fullContent ? (try fm.contentsOfDirectory(atPath: sourceContent.path)) : ["index.php", "themes"]
        for item in items {
            let source = sourceContent.appendingPathComponent(item)
            let target = content.appendingPathComponent(item)
            if fm.fileExists(atPath: source.path) && !fm.fileExists(atPath: target.path) {
                try fm.moveItem(at: source, to: target)
            }
        }
        return installed
    }

    private static func obtainZip(version: String?) async throws -> (URL, String) {
        let fm = FileManager.default
        if let version {
            let cached = cacheDir.appendingPathComponent("wordpress-\(version).zip")
            if fm.fileExists(atPath: cached.path) { return (cached, version) }
            if let file = try await download("https://downloads.wordpress.org/release/wordpress-\(version).zip",
                                             to: cached, notFoundIsNil: true) { return (file, version) }
        }
        // Fallback bzw. keine Version: aktuelle Version (nicht zwischengespeichert, da sich „latest“ ändert).
        let latest = cacheDir.appendingPathComponent("wordpress-latest.zip")
        try? fm.removeItem(at: latest)
        guard let file = try await download("https://wordpress.org/latest.zip", to: latest, notFoundIsNil: false) else {
            throw HafenError(String(localized: "Couldn’t download WordPress."))
        }
        return (file, "aktuelle Version")
    }

    /// Lädt `urlString` nach `target` und prüft die SHA-1-Summe (`<url>.sha1`). nil bei HTTP 404, falls erlaubt.
    private static func download(_ urlString: String, to target: URL, notFoundIsNil: Bool) async throws -> URL? {
        guard let url = URL(string: urlString), let shaURL = URL(string: urlString + ".sha1") else { return nil }
        do {
            let (tmp, response) = try await URLSession.shared.download(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 && notFoundIsNil { try? FileManager.default.removeItem(at: tmp); return nil }
            guard status == 200 else {
                try? FileManager.default.removeItem(at: tmp)
                throw HafenError(String(localized: "Couldn’t download WordPress (HTTP \(status))."))
            }
            let (shaData, shaResponse) = try await URLSession.shared.data(from: shaURL)
            guard (shaResponse as? HTTPURLResponse)?.statusCode == 200,
                  let expected = String(decoding: shaData, as: UTF8.self)
                    .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map({ $0.lowercased() })
            else {
                try? FileManager.default.removeItem(at: tmp)
                throw HafenError(String(localized: "Couldn’t download the checksum of the WordPress archive."))
            }
            let actual = try sha1Hex(of: tmp)
            guard actual == expected else {
                try? FileManager.default.removeItem(at: tmp)
                throw HafenError(String(localized: "The checksum of the WordPress archive doesn’t match."))
            }
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: tmp, to: target)
            return target
        } catch let error as HafenError {
            throw error
        } catch {
            throw HafenError(String(localized: "Couldn’t download WordPress: \(error.localizedDescription)"))
        }
    }

    static func sha1Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: wp-config.php

    static let saltKeys = ["AUTH_KEY", "SECURE_AUTH_KEY", "LOGGED_IN_KEY", "NONCE_KEY",
                           "AUTH_SALT", "SECURE_AUTH_SALT", "LOGGED_IN_SALT", "NONCE_SALT"]

    /// 64 zufällige druckbare ASCII-Zeichen ohne `'` und `\`.
    static func randomSalt() -> String {
        let chars = (33...126).map { Character(UnicodeScalar($0)!) }.filter { $0 != "'" && $0 != "\\" }
        var rng = SystemRandomNumberGenerator()
        return String((0..<64).map { _ in chars.randomElement(using: &rng)! })
    }

    /// Wert als PHP-String in einfachen Anführungszeichen.
    static func phpQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"
    }

    static func wpConfig(database: DatabaseInfo, tablePrefix: String, salts: [String: String]? = nil) -> String {
        let salts = salts ?? Dictionary(uniqueKeysWithValues: saltKeys.map { ($0, randomSalt()) })
        var out = """
        <?php
        // Generated by Hafen.
        define( 'DB_NAME', \(phpQuoted(database.name)) );
        define( 'DB_USER', \(phpQuoted(database.user)) );
        define( 'DB_PASSWORD', \(phpQuoted(database.password)) );
        define( 'DB_HOST', 'localhost' );
        define( 'DB_CHARSET', 'utf8mb4' );
        define( 'DB_COLLATE', '' );


        """
        for key in saltKeys { out += "define( '\(key)', \(phpQuoted(salts[key] ?? randomSalt())) );\n" }
        out += """

        $table_prefix = \(phpQuoted(tablePrefix));

        define( 'WP_DEBUG', false );

        if ( ! defined( 'ABSPATH' ) ) {
            define( 'ABSPATH', __DIR__ . '/' );
        }

        require_once ABSPATH . 'wp-settings.php';

        """
        return out
    }
}
