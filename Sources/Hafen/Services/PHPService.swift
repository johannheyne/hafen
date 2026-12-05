import Foundation

enum PHPService {
    /// Fallback, falls der Tap `shivammathur/php` (noch) nicht vorhanden ist.
    static let fallbackVersions = ["7.4", "8.0", "8.1", "8.2", "8.3", "8.4", "8.5"]
    /// Ältere Versionen werden zwar erkannt, aber nicht zur Installation angeboten.
    static let minimumInstallable = "7.4"
    private static let legacyVersions = ["5.6", "7.0", "7.1", "7.2", "7.3"]

    static var tapFormulaDir: URL {
        URL(fileURLWithPath: Brew.repository)
            .appendingPathComponent("Library/Taps/shivammathur/homebrew-php/Formula", isDirectory: true)
    }

    /// Release-Version einer Formel im Tap (z. B. "8.5.13"). Entwicklungs-Snapshots
    /// (Download eines Commits aus github.com/php/php-src) liefern nil und werden nicht angeboten.
    /// Ältere Versionen (Backports) nennen ihre Version in einer `version "…"`-Zeile.
    static func tapReleaseVersion(formula: String) -> String? {
        let file = tapFormulaDir.appendingPathComponent("\(formula).rb")
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              !text.contains("github.com/php/php-src/archive") else { return nil }
        if let range = text.range(of: #"version "\d+\.\d+\.\d+""#, options: .regularExpression) {
            return String(text[range].dropFirst(9).dropLast())
        }
        if let range = text.range(of: #"php-\d+\.\d+\.\d+\.tar"#, options: .regularExpression) {
            return String(text[range].dropFirst(4).dropLast(4))
        }
        return nil
    }

    /// Installierbare Versionen (Major.Minor → Tap-Formel + Release-Version), gelesen aus den Formel-Dateien.
    /// Die neueste stabile Version gibt es im Tap oft nur als `php` (ohne @-Version).
    /// Nach `brew update` tauchen neue Versionen hier automatisch auf.
    static func installableFormulas() -> [String: (formula: String, release: String)] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: tapFormulaDir.path)) ?? []
        var result: [String: (formula: String, release: String)] = [:]
        for name in files {
            guard name.range(of: #"^php(@\d+\.\d+)?\.rb$"#, options: .regularExpression) != nil else { continue }
            let formula = String(name.dropLast(3))
            guard let release = tapReleaseVersion(formula: formula) else { continue }
            let mm = release.split(separator: ".").prefix(2).joined(separator: ".")
            guard mm.compare(minimumInstallable, options: .numeric) != .orderedAscending else { continue }
            // php@X.Y hat Vorrang vor `php`.
            if result[mm] == nil || formula != "php" { result[mm] = ("shivammathur/php/\(formula)", release) }
        }
        return result
    }

    /// Tap-Formel für eine Version (Fallback: shivammathur/php/php@X.Y).
    static func formula(for version: String) -> String {
        installableFormulas()[version]?.formula ?? "shivammathur/php/php@\(version)"
    }

    /// Ergebnis eines vollständigen Scans (installierte und installierbare Versionen).
    struct Scan: Sendable {
        /// Major.Minor → php-fpm-Pfad und vollständige Version
        var installed: [String: Installation]
        /// Installierbare Major.Minor-Versionen, absteigend
        var installable: [String]
        /// Major.Minor → vollständige Version (installierte haben Vorrang vor dem Tap)
        var fullVersions: [String: String]
    }

    struct Installation: Sendable {
        var fpm: String
        var full: String
        /// Xdebug ist als Erweiterung geladen.
        var xdebug: Bool
    }

    /// Liest Tap und installierte Versionen in einem Durchlauf. Startet je Version `php-fpm -v` –
    /// daher nicht auf dem Main Thread aufrufen.
    static func scan() -> Scan {
        let formulas = installableFormulas()
        let installable = formulas.isEmpty ? fallbackVersions : sortVersions(formulas.keys)
        let installed = installed(candidates: Set(legacyVersions + fallbackVersions + installable))
        let fullVersions = formulas.mapValues(\.release).merging(installed.mapValues(\.full)) { _, installed in installed }
        return Scan(installed: installed, installable: installable, fullVersions: fullVersions)
    }

    static func processName(_ version: String) -> String { "php-\(version)" }

    /// Der Tap liefert fertige Pakete (Bottles) nur für Apple Silicon – auf Intel-Macs
    /// kompiliert Homebrew PHP aus dem Quellcode (hohe CPU-Last, ca. 20–40 Minuten).
    static var compilesFromSource: Bool { MySQLService.isIntelMac }
    static let compileHint = String(localized: "Intel Mac: PHP is compiled from source – approx. 20–40 min at high CPU load")

    /// Gefundene Versionen → Pfad zu php-fpm.
    /// Homebrew-Links wie `opt/php@8.4` können auf eine andere Version zeigen (Alias),
    /// daher wird jede Binary nach ihrer tatsächlichen Version gefragt.
    /// Zusätzlich wird die vollständige Versionsnummer (z. B. "8.4.13") geliefert.
    static func installed(candidates: Set<String>) -> [String: Installation] {
        var result: [String: Installation] = [:]
        var seen = Set<String>()
        let fm = FileManager.default
        let formulas = candidates.map { "php@\($0)" } + ["php"]
        for formula in formulas {
            let fpm = Brew.opt(formula) + "/sbin/php-fpm"
            guard fm.isExecutableFile(atPath: fpm) else { continue }
            let real = URL(fileURLWithPath: fpm).resolvingSymlinksInPath().path
            guard seen.insert(real).inserted, let info = fpmInfo(fpm) else { continue }
            let version = info.full.split(separator: ".").prefix(2).joined(separator: ".")
            if result[version] == nil { result[version] = Installation(fpm: fpm, full: info.full, xdebug: info.xdebug) }
        }
        return result
    }

    /// "PHP 8.5.3 (fpm-fcgi) … with Xdebug v3.4.5 …" → ("8.5.3", true)
    private static func fpmInfo(_ fpm: String) -> (full: String, xdebug: Bool)? {
        let out = Shell.runSync(fpm, ["-v"]).output
        guard let range = out.range(of: #"PHP \d+\.\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return (String(out[range].dropFirst(4)), out.contains("with Xdebug"))
    }

    // MARK: Xdebug

    /// Homebrew-Formel für Xdebug (Tap `shivammathur/extensions`).
    static let extensionsTap = "shivammathur/extensions"
    static func xdebugFormula(for version: String) -> String { "\(extensionsTap)/xdebug@\(version)" }
    static let xdebugClientPort = 9003

    /// Startargumente für php-fpm. Xdebug wird – falls installiert – immer über `-d` gesteuert,
    /// da die Standardeinstellung (mode=develop) jede Anfrage verlangsamt.
    static func fpmArguments(config: URL, xdebug: Bool) -> [String] {
        var args = ["-F", "-y", config.path]
        if xdebug {
            args += ["-d", "xdebug.mode=debug",
                     "-d", "xdebug.start_with_request=trigger",
                     "-d", "xdebug.client_host=127.0.0.1",
                     "-d", "xdebug.client_port=\(xdebugClientPort)"]
        } else {
            args += ["-d", "xdebug.mode=off"]
        }
        return args
    }

    /// Homebrew-Formel, aus der eine gefundene php-fpm-Binary stammt.
    /// Über den Cellar-Pfad ermittelt, da `opt/php@8.5` ein Alias auf `php` sein kann.
    static func installedFormula(fpm: String) -> String? {
        let parts = URL(fileURLWithPath: fpm).resolvingSymlinksInPath().pathComponents
        guard let i = parts.firstIndex(of: "Cellar"), i + 1 < parts.count else { return nil }
        return parts[i + 1]
    }

    static func sortVersions(_ versions: some Sequence<String>) -> [String] {
        versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    }

    /// 8.3 → 9083, 7.4 → 9074
    static func port(for version: String) -> Int {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 2 else { return 9000 }
        return 9000 + parts[0] * 10 + parts[1]
    }

    /// Inhalt der php-fpm-Konfiguration einer Version (reine Funktion, testbar).
    /// `sendmailPath`: Mailpit als sendmail für mail(); nil = System-sendmail.
    static func config(version: String, sendmailPath: String?) -> String {
        let dir = Paths.php.appendingPathComponent(version, isDirectory: true)
        let socket = Paths.mysqlSocket.path
        let errorLog = Paths.log("php-\(version)-errors").path
        return """
        ; Generated by Hafen – changes will be overwritten.
        [global]
        pid = "\(dir.appendingPathComponent("php-fpm.pid").path)"
        error_log = "\(Paths.log("php-\(version)-fpm").path)"
        daemonize = no

        [www]
        listen = 127.0.0.1:\(port(for: version))
        pm = dynamic
        pm.max_children = 10
        pm.start_servers = 2
        pm.min_spare_servers = 1
        pm.max_spare_servers = 4
        catch_workers_output = yes
        clear_env = no
        ; Defaults only (php_*, not php_admin_*), so projects can override them with ini_set()
        ; – e.g. WordPress with WP_DEBUG_LOG → wp-content/debug.log.
        php_flag[log_errors] = on
        php_value[error_log] = "\(errorLog)"
        php_value[display_errors] = On
        php_value[memory_limit] = 512M
        php_value[upload_max_filesize] = 256M
        php_value[post_max_size] = 256M
        php_value[max_execution_time] = 300
        php_value[max_input_vars] = 5000
        php_admin_value[mysqli.default_socket] = "\(socket)"
        php_admin_value[pdo_mysql.default_socket] = "\(socket)"
        php_admin_value[mysql.default_socket] = "\(socket)"
        \(sendmailPath.map { "php_admin_value[sendmail_path] = \"\($0)\"" } ?? "")

        """
    }

    /// Schreibt die php-fpm-Konfiguration für eine Version und liefert den Pfad.
    static func writeConfig(version: String, mailpit: Bool) throws -> URL {
        let dir = Paths.php.appendingPathComponent(version, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sendmail = mailpit && MailpitService.isInstalled ? MailpitService.sendmailPath : nil
        let url = dir.appendingPathComponent("php-fpm.conf")
        try config(version: version, sendmailPath: sendmail).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
