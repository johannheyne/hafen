import Foundation

/// Ein verfügbares Update für eine installierte Komponente.
struct ComponentUpdate: Codable, Hashable, Identifiable {
    enum Kind: Codable, Hashable {
        /// `replacement`: statt `brew upgrade formula` wird diese Formel installiert
        /// (z. B. php@8.5, wenn `php` sonst von 8.5 auf 8.6 springen würde).
        case brew(formula: String, replacement: String? = nil)
        case mysql(MySQLDistribution)
        case adminer(AdminerRelease)
    }

    /// Schlüssel der Komponente: "caddy", "mariadb", "php@8.4", "mysql", "adminer".
    let id: String
    let title: String
    let installed: String
    let available: String
    let kind: Kind

    /// Ist das Update noch offen? (Nicht, wenn die Komponente inzwischen anders aktualisiert oder entfernt wurde.)
    var isStillPending: Bool {
        switch kind {
        case .brew(let formula, let replacement):
            if let replacement, Brew.installedVersion(replacement) != nil { return false }
            return Brew.installedVersion(formula) == installed
        case .mysql: return MySQLDistribution.installedVersion == installed
        case .adminer: return AdminerService.installedVersion == installed
        }
    }
}

enum UpdateService {
    static var cacheFile: URL { Paths.base.appendingPathComponent("updates.json") }

    struct Cache: Codable {
        var checkedAt: Date
        var updates: [ComponentUpdate]
    }

    static func loadCache() -> Cache? {
        guard let data = try? Data(contentsOf: cacheFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Cache.self, from: data)
    }

    static func saveCache(_ cache: Cache) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(cache).write(to: cacheFile, options: .atomic)
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// Homebrew-Komponenten, die Hafen nutzt: caddy, httpd, mariadb, php, php@X.Y.
    private static func isRelevant(_ formula: String) -> Bool {
        formula == "caddy" || formula == "httpd" || formula == "mariadb" || formula == MailpitService.formula
            || formula == "php" || formula.hasPrefix("php@") || formula.hasPrefix("xdebug@")
    }

    /// `brew update` + `brew outdated`. Liefert nur Formeln, die Hafen verwendet.
    static func checkBrew(log: (@MainActor (String) -> Void)?) async throws -> [ComponentUpdate] {
        guard Brew.isInstalled else { return [] }
        try await Brew.update(onOutput: log)
        return try await Brew.outdated().compactMap { item in
            let formula = item.name.split(separator: "/").last.map(String.init) ?? item.name
            guard isRelevant(formula), let installed = item.installed_versions.last else { return nil }
            switch formula {
            case "caddy":
                return ComponentUpdate(id: "caddy", title: "Caddy", installed: installed,
                                       available: item.current_version, kind: .brew(formula: item.name))
            case "httpd":
                return ComponentUpdate(id: "httpd", title: "Apache", installed: installed,
                                       available: item.current_version, kind: .brew(formula: item.name))
            case "mariadb":
                return ComponentUpdate(id: "mariadb", title: "MariaDB", installed: installed,
                                       available: item.current_version, kind: .brew(formula: item.name))
            case MailpitService.formula:
                return ComponentUpdate(id: formula, title: "Mailpit", installed: installed,
                                       available: item.current_version, kind: .brew(formula: item.name))
            case let f where f.hasPrefix("xdebug@"):
                return ComponentUpdate(id: f, title: "Xdebug (PHP \(f.dropFirst(7)))", installed: installed,
                                       available: item.current_version, kind: .brew(formula: item.name))
            default:
                let mm = majorMinor(installed)
                if majorMinor(item.current_version) == mm {
                    return ComponentUpdate(id: "php@\(mm)", title: "PHP \(mm)", installed: installed,
                                           available: item.current_version, kind: .brew(formula: item.name))
                }
                // `php` (ohne Version) würde auf eine neue Minor-Version springen und PHP mm entfernen.
                // Stattdessen die passende php@mm-Formel aus dem Tap installieren.
                guard formula == "php",
                      let release = PHPService.tapReleaseVersion(formula: "php@\(mm)"),
                      isNewer(release, than: installed) else { return nil }
                return ComponentUpdate(id: "php@\(mm)", title: "PHP \(mm)", installed: installed, available: release,
                                       kind: .brew(formula: item.name, replacement: "shivammathur/php/php@\(mm)"))
            }
        }
    }

    static func majorMinor(_ version: String) -> String {
        version.split(separator: ".").prefix(2).joined(separator: ".")
    }

    static func checkMySQL() async throws -> ComponentUpdate? {
        guard let installed = MySQLDistribution.installedVersion,
              let latest = try await MySQLDistribution.latest(),
              isNewer(latest.version, than: installed) else { return nil }
        return ComponentUpdate(id: "mysql", title: "MySQL", installed: installed,
                               available: latest.version, kind: .mysql(latest))
    }

    static func checkAdminer() async throws -> ComponentUpdate? {
        guard let installed = AdminerService.installedVersion,
              let latest = try await AdminerRelease.latest(),
              isNewer(latest.version, than: installed) else { return nil }
        return ComponentUpdate(id: "adminer", title: "Adminer", installed: installed,
                               available: latest.version, kind: .adminer(latest))
    }
}
