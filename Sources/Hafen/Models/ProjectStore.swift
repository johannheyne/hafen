import Foundation

enum Paths {
    static let base: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Hafen", isDirectory: true)

    static var logs: URL { base.appendingPathComponent("logs", isDirectory: true) }
    static var run: URL { base.appendingPathComponent("run", isDirectory: true) }
    static var php: URL { base.appendingPathComponent("php", isDirectory: true) }
    static var caddyfile: URL { base.appendingPathComponent("Caddyfile") }
    /// Konfiguration des lokalen Apache (hinter Caddy).
    static var apache: URL { base.appendingPathComponent("apache", isDirectory: true) }
    static var apacheConfig: URL { apache.appendingPathComponent("httpd.conf") }
    static var projectsFile: URL { base.appendingPathComponent("projects.json") }
    /// Stand vor dem letzten Speichern.
    static var projectsBackupFile: URL { base.appendingPathComponent("projects.json.bak") }
    static var settingsFile: URL { base.appendingPathComponent("settings.json") }
    /// Zugangsdaten von Datenbanken, deren Projekt entfernt wurde (Datenbank erhalten).
    static var detachedDatabasesFile: URL { base.appendingPathComponent("detached-databases.json") }
    /// SQL-Sicherungen beim Entfernen von Projekten, wenn der `.hafen`-Ordner abgeschaltet ist (je Projekt ein Unterordner).
    static var backups: URL { base.appendingPathComponent("backups", isDirectory: true) }
    /// Temporäre Dateien (z. B. beim WordPress-Import).
    static var tmp: URL { base.appendingPathComponent("tmp", isDirectory: true) }
    /// Heruntergeladene Dateien (z. B. WordPress-Core).
    static var cache: URL { base.appendingPathComponent("cache", isDirectory: true) }
    static var mysqlSocket: URL { run.appendingPathComponent("mysql.sock") }

    static func ensure() {
        for dir in [base, logs, run, php, apache] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func log(_ name: String) -> URL { logs.appendingPathComponent("\(name).log") }
}

enum ProjectStore {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    /// Gesetzt, wenn projects.json nicht gelesen und auch nicht beiseitegelegt werden konnte.
    /// Verhindert, dass die Datei mit einer leeren bzw. unvollständigen Liste überschrieben wird.
    private(set) static var savingBlocked = false

    /// Lädt die Projekte. Ist die Datei unlesbar, wird sie gesichert (`projects.broken-….json`) und – falls
    /// vorhanden – die Sicherung vom letzten Speichern geladen. `problem` beschreibt das für die Anzeige.
    static func loadProjects() -> (projects: [Project], problem: String?) {
        let result = loadProjects(file: Paths.projectsFile, backup: Paths.projectsBackupFile,
                                  brokenDirectory: Paths.base)
        if result.blocksSaving { savingBlocked = true }
        return (result.projects, result.problem)
    }

    /// Variante mit expliziten Pfaden (auch für Tests). Verändert `savingBlocked` nicht selbst, sondern meldet
    /// über `blocksSaving`, dass die unlesbare Datei nicht beiseitegelegt werden konnte.
    static func loadProjects(file url: URL, backup: URL, brokenDirectory: URL)
        -> (projects: [Project], problem: String?, blocksSaving: Bool) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return ([], nil, false) }
        do {
            let projects = try decodeProjects(at: url)
            restrictPermissions(url)
            return (projects, nil, false)
        } catch {
            var problem = String(localized: "The project list (projects.json) could not be read:\n\(error.localizedDescription)")
            var blocksSaving = false
            let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                    formatOptions: [.withFullDate, .withTime])
            let broken = brokenDirectory.appendingPathComponent("projects.broken-\(stamp).json")
            do {
                try fm.moveItem(at: url, to: broken)
                problem += String(localized: "\n\nThe file was saved as \(broken.lastPathComponent).")
            } catch {
                blocksSaving = true
                problem += String(localized: "\n\nChanges to projects will not be saved so that the file is not overwritten.")
            }
            if let projects = try? decodeProjects(at: backup) {
                problem += String(localized: "\nThe backup from the last save (\(projects.count) projects) was loaded.")
                return (projects, problem, blocksSaving)
            }
            return ([], problem, blocksSaving)
        }
    }

    private static func decodeProjects(at url: URL) throws -> [Project] {
        try JSONDecoder().decode([Project].self, from: Data(contentsOf: url))
    }

    /// Speichert die Projekte (enthalten DB-Passwörter → nur für den Benutzer lesbar).
    /// Der vorherige Stand bleibt als `projects.json.bak` erhalten.
    static func save(_ projects: [Project]) throws {
        guard !savingBlocked else {
            throw HafenError(String(localized: "The project list is not being saved because projects.json could not be read at launch. Please check the file in \(Paths.base.path) and restart Hafen."))
        }
        try save(projects, to: Paths.projectsFile, backup: Paths.projectsBackupFile)
    }

    /// Variante mit expliziten Pfaden (auch für Tests). Prüft `savingBlocked` nicht – das übernimmt `save(_:)`.
    static func save(_ projects: [Project], to url: URL, backup: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: backup)
            if (try? fm.copyItem(at: url, to: backup)) != nil { restrictPermissions(backup) }
        }
        try encoder.encode(projects).write(to: url, options: .atomic)
        restrictPermissions(url)
    }

    private static func restrictPermissions(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: Paths.settingsFile) else { return AppSettings() }
        return (try? JSONDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    static func save(_ settings: AppSettings) throws {
        try encoder.encode(settings).write(to: Paths.settingsFile, options: .atomic)
    }

    static func loadDetachedDatabases() -> [DatabaseInfo] {
        guard let data = try? Data(contentsOf: Paths.detachedDatabasesFile) else { return [] }
        return (try? JSONDecoder().decode([DatabaseInfo].self, from: data)) ?? []
    }

    static func saveDetachedDatabases(_ list: [DatabaseInfo]) {
        let url = Paths.detachedDatabasesFile
        guard (try? encoder.encode(list).write(to: url, options: .atomic)) != nil else { return }
        restrictPermissions(url)
    }
}
