import Foundation
import CryptoKit

/// Adminer (https://www.adminer.org) als Datenbank-Verwaltung.
/// Hafen lädt die MySQL-Variante (eine PHP-Datei) herunter und stellt sie über Caddy + PHP-FPM
/// unter `http://127.0.0.1:<adminerPort>` bereit. Ein generierter Wrapper (`index.php`) loggt
/// automatisch als root oder als Projekt-Benutzer ein.
/// Eine Adminer-Version mit Download-Adresse und SHA-256-Prüfsumme.
struct AdminerRelease: Codable, Hashable {
    let version: String
    let url: URL
    let sha256: String

    /// Mitgelieferte Standardversion (falls die GitHub-Abfrage nicht möglich ist).
    static let bundled = AdminerRelease(
        version: "6.3.1",
        url: URL(string: "https://github.com/vrana/adminer/releases/download/v6.3.1/adminer-6.3.1-mysql.php")!,
        sha256: "97fdb49c3e941636fe4b0559b2b042de3ac105dff0daafec3c255cd6bd81d4b6")

    /// Neueste Version laut GitHub-Releases-API; Prüfsumme aus dem `digest`-Feld des Assets.
    static func latest() async throws -> AdminerRelease? {
        struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
        struct Release: Decodable { let tag_name: String; let assets: [Asset] }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/vrana/adminer/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard let asset = release.assets.first(where: { $0.name == "adminer-\(version)-mysql.php" }),
              let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
        return AdminerRelease(version: version, url: asset.browser_download_url, sha256: String(digest.dropFirst(7)))
    }
}

enum AdminerService {
    /// Ältere PHP-Versionen werden von Adminer nicht unterstützt.
    static let minimumPHP = "7.4"

    static var base: URL { Paths.base.appendingPathComponent("adminer", isDirectory: true) }
    /// Web-Root (nur dieser Ordner ist über Caddy erreichbar).
    static var webRoot: URL { base.appendingPathComponent("www", isDirectory: true) }
    static var script: URL { webRoot.appendingPathComponent("adminer.php") }
    static var wrapper: URL { webRoot.appendingPathComponent("index.php") }
    /// Zugangsdaten liegen bewusst außerhalb des Web-Roots.
    static var credentials: URL { base.appendingPathComponent("credentials.json") }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: script.path) }
    private static var versionFile: URL { base.appendingPathComponent("VERSION") }

    /// Installierte Version; ältere Installationen ohne VERSION-Datei hatten die mitgelieferte Version.
    static var installedVersion: String? {
        guard isInstalled else { return nil }
        let stored = (try? String(contentsOf: versionFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (stored?.isEmpty == false ? stored : nil) ?? AdminerRelease.bundled.version
    }

    /// Zufälliges Token pro App-Start – nur Links aus Hafen lösen den Auto-Login aus.
    private static let token: String = {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<40).map { _ in chars.randomElement()! })
    }()

    static let rootProfile = "root"

    /// Neueste installierte PHP-Version, die Adminer unterstützt.
    static func phpVersion(from installed: [String: String]) -> String? {
        PHPService.sortVersions(installed.keys)
            .first { $0.compare(minimumPHP, options: .numeric) != .orderedAscending }
    }

    static func url(profile: String, port: Int) -> URL {
        var c = URLComponents()
        c.scheme = "http"
        c.host = "127.0.0.1"
        c.port = port
        c.path = "/"
        c.queryItems = [URLQueryItem(name: "hafen", value: profile), URLQueryItem(name: "token", value: token)]
        return c.url!
    }

    // MARK: Installation

    /// Lädt Adminer herunter, prüft die SHA-256-Summe und legt den Wrapper an.
    static func install(_ release: AdminerRelease = .bundled, progress: @escaping @MainActor (String) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: webRoot, withIntermediateDirectories: true)
        let download = base.appendingPathComponent("adminer-\(release.version).download")
        defer { try? fm.removeItem(at: download) }

        await progress(String(localized: "Downloading Adminer \(release.version) …"))
        try await Downloader(destination: download) { fraction in
            Task { @MainActor in progress(String(localized: "Downloading Adminer \(release.version) … \(Int(fraction * 100))%")) }
        }.download(release.url)

        let data = try Data(contentsOf: download)
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == release.sha256 else {
            throw HafenError(String(localized: "Adminer: Checksum mismatch (expected \(release.sha256), got \(actual)). Download discarded."))
        }
        try? fm.removeItem(at: script)
        try fm.moveItem(at: download, to: script)
        try release.version.write(to: versionFile, atomically: true, encoding: .utf8)
        try writeWrapper()
    }

    /// Entfernt abgebrochene Downloads (`*.download`).
    static func cleanupLeftovers() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] where name.hasSuffix(".download") {
            try? fm.removeItem(at: base.appendingPathComponent(name))
        }
    }

    // MARK: Dateien

    static func writeWrapper() throws {
        try FileManager.default.createDirectory(at: webRoot, withIntermediateDirectories: true)
        let path = credentials.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let php = #"""
        <?php
        // Generated by Hafen – changes will be overwritten.
        // Auto-login: ?hafen=<profile>&token=<token> (links from the Hafen app).

        // After login: remove the Hafen parameters from the address.
        if (isset($_GET['hafen']) && isset($_GET['username'])) {
            $hafenQuery = $_GET;
            unset($hafenQuery['hafen'], $hafenQuery['token']);
            header('Location: ' . strtok($_SERVER['REQUEST_URI'], '?') . '?' . http_build_query($hafenQuery), true, 303);
            exit;
        }

        if (isset($_GET['hafen'], $_GET['token']) && !isset($_POST['auth'])) {
            $hafenData = json_decode((string) @file_get_contents('__CREDENTIALS__'), true);
            $hafenProfile = null;
            if (is_array($hafenData) && is_string($hafenData['token'] ?? null)
                && hash_equals($hafenData['token'], (string) $_GET['token'])) {
                $hafenProfile = $hafenData['profiles'][(string) $_GET['hafen']] ?? null;
            }
            if (is_array($hafenProfile)) {
                define('HAFEN_AUTOLOGIN', true);
                $_POST['auth'] = [
                    'driver' => 'server',
                    'server' => (string) $hafenProfile['server'],
                    'username' => (string) $hafenProfile['username'],
                    'password' => (string) $hafenProfile['password'],
                    'db' => (string) $hafenProfile['db'],
                    'permanent' => '',
                ];
            }
        }

        function adminer_object() {
            class HafenAdminer extends \Adminer\Adminer {
                function name() {
                    return 'Hafen DB';
                }
                // Local development environment: root has no password.
                function login($login, $password) {
                    return true;
                }
                // The auto-login has no form token; the Hafen token was checked above.
                function verifyLoginToken() {
                    return !defined('HAFEN_AUTOLOGIN');
                }
            }
            return new HafenAdminer();
        }

        include __DIR__ . '/adminer.php';

        """#.replacingOccurrences(of: "__CREDENTIALS__", with: path)
        try php.write(to: wrapper, atomically: true, encoding: .utf8)
    }

    private struct Profile: Encodable {
        let server: String
        let username: String
        let password: String
        let db: String
    }

    private struct CredentialsFile: Encodable {
        let token: String
        let profiles: [String: Profile]
    }

    /// Schreibt die Zugangsdaten (root + alle Projekt-Datenbanken), Rechte 0600.
    /// Server „localhost“ = Socket (in der PHP-FPM-Konfiguration als Standard-Socket gesetzt).
    static func writeCredentials(projects: [Project]) throws {
        var profiles = [rootProfile: Profile(server: "localhost", username: "root", password: "", db: "")]
        for p in projects {
            guard let db = p.database else { continue }
            profiles[p.id.uuidString] = Profile(server: "localhost", username: db.user, password: db.password, db: db.name)
        }
        let data = try JSONEncoder().encode(CredentialsFile(token: token, profiles: profiles))
        let fm = FileManager.default
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try data.write(to: credentials, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credentials.path)
    }
}

/// Adminer-Site für die Caddy-Konfiguration.
struct AdminerSite {
    let port: Int
    let phpVersion: String
}
