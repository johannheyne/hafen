import Foundation

/// Einstellungen eines Projekts als Datei im Projektordner: `<documentRoot>/.hafen/project.json`.
/// Hafen hält die Datei aktuell; wird der Ordner später (auch auf einem anderen Mac) wieder als Projekt
/// angelegt, füllt der Editor das Formular daraus. `id` und `documentRoot` stehen bewusst nicht darin –
/// die Datei liegt ja im Ordner selbst.
/// Lesen ist tolerant: fehlende Schlüssel bekommen ihren Standardwert, unbekannte werden ignoriert.
struct ProjectConfigFile: Codable, Equatable {
    /// Ordner für Hafen-Dateien im Document Root (Einstellungen, Datenbank-Sicherungen). Caddy liefert ihn nie aus.
    static let folderName = ".hafen"
    static let fileName = "project.json"
    /// Formatversion; bei inkompatiblen Änderungen erhöhen.
    static let currentVersion = 1

    var version = ProjectConfigFile.currentVersion
    var name = ""
    var domains: [String] = []
    var phpVersion = ""
    var https = true
    var enabled = true
    var database: DatabaseInfo?
    var group: String?
    var php = PHPSettings()
    var startWithAll: Bool?
    var rewriteMode: RewriteMode = .automatic
    var backend: ServerBackend = .caddy
    var multisiteDomains: [String] = []

    enum CodingKeys: String, CodingKey {
        case version = "hafenConfigVersion"
        case name, domains, phpVersion, https, enabled, database, group, php, startWithAll, rewriteMode, backend,
             multisiteDomains
    }

    init() {}

    init(project p: Project) {
        name = p.name
        domains = p.domains
        phpVersion = p.phpVersion
        https = p.https
        enabled = p.enabled
        database = p.database
        group = p.group
        php = p.php
        startWithAll = p.startWithAll
        rewriteMode = p.rewriteMode
        backend = p.backend
        multisiteDomains = p.multisiteDomains
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProjectConfigFile()
        // Einzelne unlesbare Werte (falscher Typ) fallen auf den Standard zurück, statt die Datei zu verwerfen.
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        version = value(.version, d.version)
        name = value(.name, d.name)
        domains = value(.domains, d.domains)
        phpVersion = value(.phpVersion, d.phpVersion)
        https = value(.https, d.https)
        enabled = value(.enabled, d.enabled)
        database = (try? c.decodeIfPresent(DatabaseInfo.self, forKey: .database)) ?? nil
        group = ((try? c.decodeIfPresent(String.self, forKey: .group)) ?? nil).flatMap { raw in
            let parts = ProjectRules.groupComponents(raw)
            return parts.isEmpty ? nil : parts.joined(separator: String(ProjectRules.groupSeparator))
        }
        php = value(.php, d.php)
        startWithAll = (try? c.decodeIfPresent(Bool.self, forKey: .startWithAll)) ?? nil
        rewriteMode = value(.rewriteMode, d.rewriteMode)
        backend = value(.backend, d.backend)
        multisiteDomains = value(.multisiteDomains, d.multisiteDomains)
    }

    /// Projekt mit diesen Einstellungen (neue `id`; `documentRoot` wie angegeben).
    func project(documentRoot: String) -> Project {
        Project(name: name, domains: domains, documentRoot: documentRoot, phpVersion: phpVersion, https: https,
                enabled: enabled, database: database, group: group, php: php, startWithAll: startWithAll,
                rewriteMode: rewriteMode, multisiteDomains: multisiteDomains, backend: backend)
    }

    // MARK: Datei

    static func folderURL(documentRoot: String) -> URL {
        URL(fileURLWithPath: (documentRoot as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func fileURL(documentRoot: String) -> URL {
        folderURL(documentRoot: documentRoot).appendingPathComponent(fileName)
    }

    static let guardFileName = ".htaccess"

    /// Inhalt der Schutzdatei `.hafen/.htaccess`. Sie landet bei einem versehentlichen Upload auf dem Server,
    /// daher englisch. Apache 2.4 (`mod_authz_core`) und 2.2 (`Order`/`Deny`).
    static let guardFileContent = """
    # Created by Hafen: this folder holds database credentials and backups.
    # Blocks web access on Apache servers in case it is uploaded by mistake.
    <IfModule mod_authz_core.c>
        Require all denied
    </IfModule>
    <IfModule !mod_authz_core.c>
        Order allow,deny
        Deny from all
    </IfModule>

    """

    /// Legt den Ordner `.hafen` an und schreibt `.htaccess` hinein, falls sie fehlt oder abweicht
    /// (identischer Inhalt wird nicht neu geschrieben). Gibt die Ordner-URL zurück.
    @discardableResult
    static func ensureFolder(documentRoot: String) throws -> URL {
        let folder = folderURL(documentRoot: documentRoot)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let guardURL = folder.appendingPathComponent(guardFileName)
        let data = Data(guardFileContent.utf8)
        if (try? Data(contentsOf: guardURL)) != data { try data.write(to: guardURL, options: .atomic) }
        return folder
    }

    /// Stabile Ausgabe: eingerückt, Schlüssel sortiert, abschließender Zeilenumbruch.
    static func encode(_ project: Project) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(ProjectConfigFile(project: project)) + Data("\n".utf8)
    }

    static func decode(_ data: Data) throws -> ProjectConfigFile {
        try JSONDecoder().decode(ProjectConfigFile.self, from: data)
    }

    /// Liest die Datei aus dem Projektordner; nil, wenn sie fehlt oder kein JSON-Objekt ist.
    static func load(documentRoot: String) -> ProjectConfigFile? {
        guard !documentRoot.isEmpty, let data = try? Data(contentsOf: fileURL(documentRoot: documentRoot)) else { return nil }
        return try? decode(data)
    }

    enum WriteResult: Equatable {
        case written
        /// Inhalt war schon aktuell – Datei unverändert (Änderungsdatum bleibt).
        case unchanged
        /// Document Root fehlt (z. B. Laufwerk nicht verbunden) – nichts geschrieben.
        case noFolder
        /// Der `.hafen`-Ordner ist in den Einstellungen abgeschaltet – nichts geschrieben.
        case disabled
    }

    /// Schreibt die Datei, wenn sich der Inhalt geändert hat (`enabled`: false = Einstellung „.hafen-Ordner verwenden“ aus – nichts wird angelegt oder geschrieben). Fehlt der Document Root, passiert nichts;
    /// Schreibfehler (z. B. schreibgeschützter Ordner) werden geworfen.
    @discardableResult
    static func write(_ project: Project, enabled: Bool = true) throws -> WriteResult {
        guard enabled else { return .disabled }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let root = (project.documentRoot as NSString).expandingTildeInPath
        guard !root.isEmpty, fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { return .noFolder }
        let data = try encode(project)
        let url = fileURL(documentRoot: root)
        if (try? Data(contentsOf: url)) == data {
            // Auch bei bestehenden Projekten den Zugriffsschutz nachrüsten (Fehler sind hier unkritisch).
            _ = try? ensureFolder(documentRoot: root)
            return .unchanged
        }
        // Der Schutz ist nur eine Zusatzmaßnahme: scheitert er, wird project.json trotzdem geschrieben.
        if (try? ensureFolder(documentRoot: root)) == nil {
            try fm.createDirectory(at: folderURL(documentRoot: root), withIntermediateDirectories: true)
        }
        try data.write(to: url, options: .atomic)
        return .written
    }
}
