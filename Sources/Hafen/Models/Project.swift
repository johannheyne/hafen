import Foundation

struct DatabaseInfo: Codable, Hashable {
    var name: String
    var user: String
    var password: String
}

/// Datenbank auf dem Server, die keinem Projekt zugeordnet ist.
struct OrphanDatabase: Identifiable, Hashable {
    var id: String { name }
    let name: String
    /// Benutzer mit Rechten auf genau diese Datenbank (laut mysql.db).
    let users: [String]
    /// Gespeicherte Zugangsdaten (wenn das Projekt in Hafen entfernt wurde) – sonst nil.
    let knownCredentials: DatabaseInfo?

    /// Zugangsdaten für die Zuordnung zu einem Projekt. Ohne gespeicherte Daten wird das Passwort neu gesetzt.
    func credentials(suggestedUser: String) -> DatabaseInfo {
        if let knownCredentials { return knownCredentials }
        return DatabaseInfo(name: name, user: users.first ?? suggestedUser, password: ProjectRules.randomPassword())
    }
}

struct Project: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Erste Domain ist die primäre URL.
    var domains: [String]
    var documentRoot: String
    var phpVersion: String
    var https: Bool = true
    var enabled: Bool = true
    var database: DatabaseInfo?
    /// Ordner in der Seitenleiste als Pfad, Unterordner durch „/“ getrennt (z. B. „Kunden/Agentur“; nil = ohne Ordner).
    var group: String?
    /// PHP-Einstellungen für dieses Projekt.
    var php = PHPSettings()
    /// Bei „Alle Server starten“ (und beim automatischen Start) mitstarten?
    /// nil = wie der Ordner bzw. die Grundeinstellung.
    var startWithAll: Bool?
    /// Welche .htaccess-Regeln (WordPress) Caddy nachbilden soll.
    var rewriteMode: RewriteMode = .automatic
    /// Subdomains einer WordPress-Multisite, aus der Datenbank gelesen (`wp_blogs`). Gespeichert, damit
    /// hosts und Caddy auch ohne laufende Datenbank stimmen.
    var multisiteDomains: [String] = []
    /// Welcher Webserver das Projekt ausliefert. Caddy bleibt immer vorne (HTTPS, Domains); bei `.apache`
    /// leitet Caddy an den lokalen Apache weiter, der .htaccess selbst liest.
    var backend: ServerBackend = .caddy

    var primaryDomain: String { domains.first ?? "" }

    /// Alle Domains, die Caddy und /etc/hosts bedienen: eigene + Multisite-Domains.
    var servedDomains: [String] {
        var seen = Set<String>()
        return (domains + multisiteDomains).filter { seen.insert($0).inserted }
    }

    var primaryURL: URL? {
        URL(string: "\(https ? "https" : "http")://\(primaryDomain)/")
    }
}

extension Project {
    /// Fehlende optionale Schlüssel (ältere oder von Hand bearbeitete projects.json) bekommen ihren
    /// Standardwert, statt die ganze Liste unlesbar zu machen. (In einer Extension, damit der
    /// memberweise Initializer erhalten bleibt.)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        domains = try c.decodeIfPresent([String].self, forKey: .domains) ?? []
        documentRoot = try c.decode(String.self, forKey: .documentRoot)
        phpVersion = try c.decodeIfPresent(String.self, forKey: .phpVersion) ?? ""
        https = try c.decodeIfPresent(Bool.self, forKey: .https) ?? true
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        database = try c.decodeIfPresent(DatabaseInfo.self, forKey: .database)
        // Pfad bereinigen („Kunden / Agentur“ → „Kunden/Agentur“), damit Vergleiche über den Pfad greifen.
        group = try c.decodeIfPresent(String.self, forKey: .group).flatMap { raw in
            let parts = ProjectRules.groupComponents(raw)
            return parts.isEmpty ? nil : parts.joined(separator: String(ProjectRules.groupSeparator))
        }
        php = try c.decodeIfPresent(PHPSettings.self, forKey: .php) ?? PHPSettings()
        startWithAll = try c.decodeIfPresent(Bool.self, forKey: .startWithAll)
        rewriteMode = try c.decodeIfPresent(RewriteMode.self, forKey: .rewriteMode) ?? .automatic
        multisiteDomains = try c.decodeIfPresent([String].self, forKey: .multisiteDomains) ?? []
        backend = try c.decodeIfPresent(ServerBackend.self, forKey: .backend) ?? .caddy
    }
}

/// Webserver hinter Caddy.
enum ServerBackend: String, Codable, CaseIterable, Hashable {
    case caddy
    case apache

    /// Unbekannte Werte (neuere Version) nicht als Fehler werten.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ServerBackend(rawValue: raw) ?? .caddy
    }

    /// Produktname für die Anzeige (wird nicht übersetzt).
    var displayName: String {
        switch self {
        case .caddy: return "Caddy"
        case .apache: return "Apache"
        }
    }
}

/// Nachgebildete .htaccess-Regeln. Caddy liest keine .htaccess; die WordPress-Regeln erzeugt Hafen selbst.
enum RewriteMode: String, Codable, CaseIterable, Hashable {
    /// Aus .htaccess und wp-config.php erkennen.
    case automatic
    case none
    case wordpress
    case multisiteSubdirectory
    case multisiteSubdomain

    var isMultisite: Bool { self == .multisiteSubdirectory || self == .multisiteSubdomain }

    /// Unbekannte Werte (neuere Version) nicht als Fehler werten.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RewriteMode(rawValue: raw) ?? .automatic
    }
}

/// Aufgelöste Regeln für ein Projekt (nie `.automatic`/`.none`).
struct RewriteRules: Hashable {
    var mode: RewriteMode
    /// RewriteBase, beginnt und endet mit „/“.
    var base: String = "/"
}

/// PHP-Einstellungen eines Projekts. Werden bei jeder Anfrage per FastCGI-Parameter `PHP_VALUE`
/// übergeben – immer vollständig, damit Werte eines anderen Projekts im selben PHP-FPM-Prozess
/// nicht „hängen bleiben“.
struct PHPSettings: Codable, Hashable {
    var memoryLimit = "512M"
    var uploadMaxSize = "256M"
    var maxExecutionTime = 300
    var maxInputVars = 5000
    var displayErrors = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PHPSettings()
        memoryLimit = try c.decodeIfPresent(String.self, forKey: .memoryLimit) ?? d.memoryLimit
        uploadMaxSize = try c.decodeIfPresent(String.self, forKey: .uploadMaxSize) ?? d.uploadMaxSize
        maxExecutionTime = try c.decodeIfPresent(Int.self, forKey: .maxExecutionTime) ?? d.maxExecutionTime
        maxInputVars = try c.decodeIfPresent(Int.self, forKey: .maxInputVars) ?? d.maxInputVars
        displayErrors = try c.decodeIfPresent(Bool.self, forKey: .displayErrors) ?? d.displayErrors
    }

    /// ini-Zeilen für `PHP_VALUE` (post_max_size folgt der Upload-Größe).
    var iniLines: [String] {
        [
            "memory_limit=\(memoryLimit)",
            "upload_max_filesize=\(uploadMaxSize)",
            "post_max_size=\(uploadMaxSize)",
            "max_execution_time=\(maxExecutionTime)",
            "max_input_vars=\(maxInputVars)",
            "display_errors=\(displayErrors ? "On" : "Off")",
        ]
    }

    /// Größenangabe im php.ini-Format: Zahl mit optional K/M/G (memory_limit zusätzlich -1 = unbegrenzt).
    static func isValidSize(_ value: String, allowUnlimited: Bool = false) -> Bool {
        if allowUnlimited && value == "-1" { return true }
        return value.range(of: #"^[1-9][0-9]*[KMG]?$"#, options: .regularExpression) != nil
    }

    /// Fehlermeldung oder nil.
    var validationError: String? {
        if !Self.isValidSize(memoryLimit, allowUnlimited: true) {
            return String(localized: "Invalid memory limit: \(memoryLimit) (example: 512M, 1G or -1)")
        }
        if !Self.isValidSize(uploadMaxSize) { return String(localized: "Invalid upload size: \(uploadMaxSize) (example: 256M)") }
        if !(0...86_400).contains(maxExecutionTime) { return String(localized: "The maximum execution time must be between 0 and 86400 seconds.") }
        if !(1...1_000_000).contains(maxInputVars) { return String(localized: "max_input_vars must be between 1 and 1000000.") }
        return nil
    }
}

/// Farbschema der App.
enum AppTheme: String, Codable, CaseIterable {
    /// Folgt dem System (hell/dunkel).
    case standard
    /// Eigenes dunkles Schema in Schiefertönen.
    case darkSlate
}

struct AppSettings: Codable, Hashable {
    var mysqlPort: Int = 3306
    var adminerPort: Int = 8090
    /// PHP-Versionen (Major.Minor), für die Xdebug eingeschaltet ist.
    var xdebugVersions: Set<String> = []
    /// Symbol in der Menüleiste anzeigen.
    var showMenuBarIcon = true
    /// Mailpit mit den Servern starten und PHP-Mails dorthin umleiten (sofern installiert).
    var mailpitEnabled = true
    /// Maximale Größe je Log-Datei in MB; größere Logs werden auf die jüngere Hälfte gekürzt (0 = unbegrenzt).
    var logLimitMB = 5
    /// Server beim Start der App automatisch starten.
    var autoStartServers = false
    /// Verfügbare Updates nach der Prüfung automatisch nacheinander installieren.
    var autoInstallUpdates = false
    /// Uhrzeit der täglichen Update-Prüfung bei laufender App, in Minuten nach Mitternacht (Ortszeit).
    /// Standard: 12:00. Werte außerhalb von 0..<1440 fallen auf den Standard zurück.
    var updateCheckMinute = AppSettings.defaultUpdateCheckMinute
    static let defaultUpdateCheckMinute = 720
    /// Grundeinstellung für „Alle Server starten“: true = alle Projekte (außer ausgeschlossenen),
    /// false = nur ausdrücklich ausgewählte Projekte und Ordner.
    var startAllByDefault = true
    /// Festlegung je Ordner für „Alle Server starten“ (fehlt = Grundeinstellung).
    var groupStartWithAll: [String: Bool] = [:]
    /// Manuelle Reihenfolge der Ordner in der Seitenleiste (Ordnerpfade). Geschwister werden nach ihrer Position
    /// in dieser Liste sortiert, nicht aufgeführte Ordner alphabetisch dahinter.
    var groupOrder: [String] = []
    /// Projekte auch aus dem lokalen Netzwerk erreichbar machen (Caddy lauscht dann auf allen Interfaces).
    /// Standard: nur auf diesem Mac (127.0.0.1 und ::1).
    var lanAccess = false
    /// Kennung des Netzwerks, in dem der LAN-Zugriff eingeschaltet wurde (Gateway-MAC); bei Wechsel in ein
    /// anderes Netz schaltet Hafen den LAN-Zugriff ab. nil = unbekannt (wird beim nächsten Ermitteln übernommen).
    var lanAccessNetwork: String?
    /// Info-Buttons (ⓘ) neben den Einstellungen anzeigen (Hilfe-Popover).
    var showHelpButtons = true
    /// Projekteinstellungen (samt Zugangsdaten) und Sicherungen im Ordner `.hafen` des Projekts ablegen.
    /// Aus: Hafen schreibt nichts in Projektordner (vorhandene Ordner bleiben unangetastet, Lesen geht weiter);
    /// Sicherungen beim Entfernen landen im Hafen-Datenordner.
    var useHafenFolder = true
    /// Farbschema der App (unbekannte Werte in settings.json fallen auf „Standard“ zurück).
    var theme: AppTheme = .standard

    init() {}

    /// Fehlende Schlüssel (ältere settings.json) bekommen ihren Standardwert.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        mysqlPort = try c.decodeIfPresent(Int.self, forKey: .mysqlPort) ?? defaults.mysqlPort
        adminerPort = try c.decodeIfPresent(Int.self, forKey: .adminerPort) ?? defaults.adminerPort
        xdebugVersions = try c.decodeIfPresent(Set<String>.self, forKey: .xdebugVersions) ?? defaults.xdebugVersions
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? defaults.showMenuBarIcon
        mailpitEnabled = try c.decodeIfPresent(Bool.self, forKey: .mailpitEnabled) ?? defaults.mailpitEnabled
        logLimitMB = try c.decodeIfPresent(Int.self, forKey: .logLimitMB) ?? defaults.logLimitMB
        autoStartServers = try c.decodeIfPresent(Bool.self, forKey: .autoStartServers) ?? defaults.autoStartServers
        autoInstallUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoInstallUpdates) ?? defaults.autoInstallUpdates
        let minute = try c.decodeIfPresent(Int.self, forKey: .updateCheckMinute) ?? defaults.updateCheckMinute
        updateCheckMinute = (0..<1440).contains(minute) ? minute : defaults.updateCheckMinute
        startAllByDefault = try c.decodeIfPresent(Bool.self, forKey: .startAllByDefault) ?? defaults.startAllByDefault
        groupStartWithAll = try c.decodeIfPresent([String: Bool].self, forKey: .groupStartWithAll) ?? defaults.groupStartWithAll
        groupOrder = try c.decodeIfPresent([String].self, forKey: .groupOrder) ?? defaults.groupOrder
        lanAccess = try c.decodeIfPresent(Bool.self, forKey: .lanAccess) ?? defaults.lanAccess
        lanAccessNetwork = try c.decodeIfPresent(String.self, forKey: .lanAccessNetwork)
        showHelpButtons = try c.decodeIfPresent(Bool.self, forKey: .showHelpButtons) ?? defaults.showHelpButtons
        useHafenFolder = try c.decodeIfPresent(Bool.self, forKey: .useHafenFolder) ?? defaults.useHafenFolder
        theme = (try c.decodeIfPresent(String.self, forKey: .theme)).flatMap(AppTheme.init(rawValue:)) ?? defaults.theme
    }

    /// Wird das Projekt bei „Alle Server starten“ mitgestartet? Projekt vor Ordner (innerster zuerst)
    /// vor Grundeinstellung.
    func startsWithAll(_ project: Project) -> Bool {
        guard project.enabled else { return false }
        return project.startWithAll ?? groupStartsWithAll(project.group)
    }

    /// Wirksame Einstellung eines Ordners: eigene Festlegung, sonst die des nächsten übergeordneten
    /// Ordners, sonst die Grundeinstellung (nil = ohne Ordner).
    func groupStartsWithAll(_ group: String?) -> Bool {
        groupStartSource(group).flatMap { groupStartWithAll[$0] } ?? startAllByDefault
    }

    /// Der Ordner (dieser oder ein übergeordneter), dessen Festlegung gilt – nil = Grundeinstellung.
    func groupStartSource(_ group: String?) -> String? {
        guard let group else { return nil }
        return ProjectRules.groupPathWithAncestors(group).reversed().first { groupStartWithAll[$0] != nil }
    }

    /// Beschriftung für „Wie …“ in der Auswahl „Beim Gesamtstart“.
    func groupStartSourceLabel(_ group: String?) -> String {
        groupStartSource(group).map { String(localized: "Folder “\(ProjectRules.groupDisplayName($0))”") } ?? String(localized: "Default setting")
    }
}

// MARK: - Validierung & Hilfsfunktionen

enum ProjectRules {
    private static let domainRegex = try! NSRegularExpression(
        pattern: #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$"#
    )

    /// Zerlegt Eingaben wie "kunde.test, www.kunde.test" in eine bereinigte Liste.
    static func parseDomains(_ text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func isValidDomain(_ domain: String) -> Bool {
        guard domain != "localhost", domain.count <= 253 else { return false }
        let range = NSRange(domain.startIndex..., in: domain)
        return domainRegex.firstMatch(in: domain, range: range) != nil
    }

    /// Erzeugt einen MySQL-tauglichen Bezeichner (a-z, 0-9, _).
    static func identifier(from text: String, maxLength: Int) -> String {
        var result = text.lowercased().map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber)) ? c : "_"
        }.reduce(into: "") { $0.append($1) }
        while result.contains("__") { result = result.replacingOccurrences(of: "__", with: "_") }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if result.isEmpty { result = "projekt" }
        if result.first!.isNumber { result = "p_" + result }
        return String(result.prefix(maxLength))
    }

    // MARK: Ordnerpfade („Kunden/Agentur“)

    static let groupSeparator: Character = "/"

    /// Bestandteile eines Ordnerpfads, bereinigt (leere Teile entfallen).
    static func groupComponents(_ path: String) -> [String] {
        path.split(separator: groupSeparator, omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Letzter Teil des Pfads (Anzeigename in der Seitenleiste).
    static func groupName(_ path: String) -> String {
        groupComponents(path).last ?? path
    }

    /// Übergeordneter Ordner oder nil (oberste Ebene).
    static func parentGroup(_ path: String) -> String? {
        let parts = groupComponents(path)
        return parts.count > 1 ? parts.dropLast().joined(separator: String(groupSeparator)) : nil
    }

    /// Verschachtelungstiefe (oberste Ebene = 0).
    static func groupDepth(_ path: String) -> Int {
        max(groupComponents(path).count - 1, 0)
    }

    /// Alle übergeordneten Pfade und der Pfad selbst, von außen nach innen („A“, „A/B“, „A/B/C“).
    static func groupPathWithAncestors(_ path: String) -> [String] {
        let parts = groupComponents(path)
        return parts.indices.map { parts[...$0].joined(separator: String(groupSeparator)) }
    }

    /// Liegt `group` in `ancestor` (selbst oder in einem Unterordner)?
    static func isGroup(_ group: String?, inside ancestor: String) -> Bool {
        guard let group else { return false }
        return group == ancestor || group.hasPrefix(ancestor + String(groupSeparator))
    }

    /// Pfad zur Anzeige in Menüs („Kunden › Agentur“).
    static func groupDisplayName(_ path: String) -> String {
        groupComponents(path).joined(separator: " › ")
    }

    /// Alle Ordner (einschließlich übergeordneter) in Baumreihenfolge: jeder Ordner direkt vor seinen Unterordnern.
    /// Geschwister stehen in der Reihenfolge von `order` (manuell sortiert); nicht aufgeführte alphabetisch dahinter.
    static func allGroups(_ groups: [String?], order: [String] = []) -> [String] {
        let all = Set(groups.compactMap { $0 }.flatMap(groupPathWithAncestors))
        var rank: [String: Int] = [:]
        for (i, path) in order.enumerated() where rank[path] == nil { rank[path] = i }
        let children = Dictionary(grouping: all, by: { parentGroup($0) ?? "" })
        func sortedChildren(of parent: String?) -> [String] {
            (children[parent ?? ""] ?? []).sorted { a, b in
                switch (rank[a], rank[b]) {
                case let (x?, y?): return x < y
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): return groupName(a).localizedStandardCompare(groupName(b)) == .orderedAscending
                }
            }
        }
        var result: [String] = []
        func append(_ parent: String?) {
            for child in sortedChildren(of: parent) {
                result.append(child)
                append(child)
            }
        }
        append(nil)
        return result
    }

    /// Neue Ordner-Reihenfolge, wenn `group` direkt vor bzw. nach seinem Geschwister `sibling` eingeordnet wird.
    /// `ordered` ist die aktuelle Baumreihenfolge aller Ordner (siehe `allGroups`); beide Ordner müssen denselben
    /// übergeordneten Ordner haben, sonst bleibt die Reihenfolge unverändert.
    static func reorderedGroups(_ ordered: [String], moving group: String, relativeTo sibling: String, after: Bool) -> [String] {
        guard group != sibling, parentGroup(group) == parentGroup(sibling),
              ordered.contains(group), ordered.contains(sibling) else { return ordered }
        var result = ordered.filter { $0 != group }
        guard let index = result.firstIndex(of: sibling) else { return ordered }
        result.insert(group, at: after ? index + 1 : index)
        return result
    }

    /// Nachbar eines Ordners unter seinen Geschwistern (`offset` −1 = davor, +1 = danach) oder nil am Rand.
    static func siblingGroup(of group: String, offset: Int, in ordered: [String]) -> String? {
        let siblings = ordered.filter { parentGroup($0) == parentGroup(group) }
        guard let index = siblings.firstIndex(of: group), siblings.indices.contains(index + offset) else { return nil }
        return siblings[index + offset]
    }

    /// Ordner-Reihenfolge auf neue Pfade umschlüsseln (nil = Eintrag entfällt). Treffen zwei Einträge auf denselben
    /// Pfad (Zusammenführen), behält ein unverändert gebliebener Eintrag seinen Platz, sonst gilt der erste.
    static func rekeyedGroupOrder(_ order: [String], _ transform: (String) -> String?) -> [String] {
        let unchanged = Set(order.filter { transform($0) == $0 })
        var seen = Set<String>()
        var result: [String] = []
        for path in order {
            guard let new = transform(path) else { continue }
            if new != path && unchanged.contains(new) { continue }
            if seen.insert(new).inserted { result.append(new) }
        }
        return result
    }

    /// Bereinigt einen Ordnerpfad (Teile durch „/“ getrennt); leer → nil. Gleichnamige Ordner auf derselben Ebene
    /// (ohne Groß-/Kleinschreibung) werden zusammengeführt.
    static func normalizedGroup(_ name: String?, existing: [String]) -> String? {
        let parts = groupComponents(name ?? "")
        guard !parts.isEmpty else { return nil }
        let known = Set(existing.flatMap(groupPathWithAncestors))
        var path: String?
        for part in parts {
            let candidate = path.map { $0 + String(groupSeparator) + part } ?? part
            path = known.first { p in
                parentGroup(p) == path && groupName(p).localizedCaseInsensitiveCompare(part) == .orderedSame
            } ?? candidate
        }
        return path
    }

    /// Neuer Pfad, wenn der Ordner `old` (mit Inhalt) nach `new` wandert; Pfade außerhalb bleiben unverändert.
    static func relocatedGroup(_ group: String?, from old: String, to new: String?) -> String? {
        guard let group, isGroup(group, inside: old) else { return group }
        let rest = String(group.dropFirst(old.count))      // "" oder "/Unterordner…"
        guard let new else { return rest.isEmpty ? nil : String(rest.dropFirst()) }
        return new + rest
    }

    /// Neuer Pfad, wenn der Ordner `dissolved` aufgelöst wird: sein Inhalt rückt eine Ebene nach oben.
    static func groupAfterDissolving(_ group: String?, _ dissolved: String) -> String? {
        relocatedGroup(group, from: dissolved, to: parentGroup(dissolved))
    }

    static func randomPassword(length: Int = 20) -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}
