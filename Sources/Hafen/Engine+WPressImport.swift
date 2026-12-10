import Foundation

/// Reine Hilfsfunktionen des WordPress-Imports (testbar).
enum WPressImport {
    /// Plugins, die All-in-One WP Migration nach dem Import deaktiviert.
    static let deactivatedPlugins = [
        "invisible-recaptcha/invisible-recaptcha.php", "wps-hide-login/wps-hide-login.php",
        "hide-my-wp/index.php", "hide-my-wordpress/index.php", "mycustomwidget/my_custom_widget.php",
        "lockdown-wp-admin/lockdown-wp-admin.php", "rename-wp-login/rename-wp-login.php",
        "wp-simple-firewall/icwp-wpsf.php", "join-my-multisite/joinmymultisite.php",
        "multisite-clone-duplicator/multisite-clone-duplicator.php",
        "wordpress-mu-domain-mapping/domain_mapping.php", "wordpress-starter/siteground-wizard.php",
        "pro-sites/pro-sites.php", "wpide/WPide.php", "page-optimize/page-optimize.php",
        "update-services/update-services.php",
    ]

    /// Zusätzlich deaktiviert, wenn die Seite ohne HTTPS läuft.
    static let sslPlugins = [
        "really-simple-ssl/rlrsssl-really-simple-ssl.php", "wordpress-https/wordpress-https.php",
        "wp-force-ssl/wp-force-ssl.php", "force-https-littlebizzy/force-https.php",
    ]

    /// Aktive Plugins: nur vorhandene, ohne die Deaktivieren-Liste. Reihenfolge bleibt erhalten.
    static func activePlugins(_ plugins: [String], https: Bool, exists: (String) -> Bool) -> [String] {
        let blocked = Set(deactivatedPlugins + (https ? [] : sslPlugins))
        var seen = Set<String>()
        return plugins.filter { !blocked.contains($0) && exists($0) && seen.insert($0).inserted }
    }

    /// PHP-serialisiertes Array aus Strings: `a:N:{i:0;s:LEN:"…";…}`, LEN in Bytes.
    static func serializedStringArray(_ items: [String]) -> String {
        var out = "a:\(items.count):{"
        for (i, item) in items.enumerated() { out += "i:\(i);s:\(item.utf8.count):\"\(item)\";" }
        return out + "}"
    }

    /// Ordner existiert nicht oder enthält nichts außer `.DS_Store`.
    /// Einträge, die ein Zielordner enthalten darf und trotzdem als leer gilt (`.hafen`: Einstellungen und
    /// Sicherungen eines früheren Projekts in diesem Ordner).
    static let ignoredInEmptyFolder: Set<String> = [".DS_Store", ProjectConfigFile.folderName]

    static func isFolderEmpty(_ url: URL) -> Bool {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return true }
        return items.allSatisfy(ignoredInEmptyFolder.contains)
    }

    /// Tabellenpräfix: nur `[A-Za-z0-9_]`, sonst "wp_".
    static func tablePrefix(_ prefix: String?) -> String {
        guard let p = prefix, !p.isEmpty, p.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil else { return "wp_" }
        return p
    }

    /// SQL-Stringliteral (einfache Anführungszeichen, `\` und `'` maskiert).
    static func sqlQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"
    }

    /// "8.2.10" → "8.2".
    static func majorMinor(_ version: String?) -> String? {
        guard let version else { return nil }
        let parts = version.split(separator: ".")
        return parts.count >= 2 ? "\(parts[0]).\(parts[1])" : nil
    }

    /// Nacharbeiten-Statements (einzeln auszuführen).
    static func postImportStatements(database: String, prefix: String, plugins: [String],
                                     template: String?, stylesheet: String?) -> [String] {
        let options = "`\(database)`.`\(prefix)options`"
        let postmeta = "`\(database)`.`\(prefix)postmeta`"
        func upsert(_ name: String, _ value: String) -> String {
            "INSERT INTO \(options) (option_name, option_value, autoload) VALUES (\(sqlQuoted(name)), \(sqlQuoted(value)), 'yes') "
            + "ON DUPLICATE KEY UPDATE option_value = VALUES(option_value)"
        }
        var s = [upsert("active_plugins", serializedStringArray(plugins))]
        if let template, !template.isEmpty { s.append(upsert("template", template)) }
        if let stylesheet, !stylesheet.isEmpty { s.append(upsert("stylesheet", stylesheet)) }
        s.append("DELETE FROM \(postmeta) WHERE meta_key IN ('_elementor_css', '_elementor_element_cache', '_elementor_page_assets')")
        s.append("DELETE FROM \(options) WHERE option_name IN ('_elementor_global_css', '_elementor_assets_data', "
                 + "'elementor-custom-breakpoints-files', 'rewrite_rules')")
        return s
    }
}

/// Fortschrittsmeldung, gedrosselt auf ganze Prozent; thread-sicher.
final class PercentThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1
    private let handler: @Sendable (Int) -> Void
    init(_ handler: @escaping @Sendable (Int) -> Void) { self.handler = handler }
    func report(_ done: Int64, _ total: Int64) {
        let p = total > 0 ? Int(min(100, max(0, done * 100 / total))) : 0
        lock.lock(); let changed = p != last; if changed { last = p }; lock.unlock()
        if changed { handler(p) }
    }
}

/// Thread-sicheres Anhängen an ein Log (WordPress-Import und -Installation).
final class ImportLog: @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    init(name: String = "wpress-import", title: String = "WordPress-Import") {
        url = Paths.log(name)
        try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        write("\n=== \(title) \(Date()) ===\n")
    }
    func write(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(text.utf8))
    }
    func line(_ text: String) { write(text + "\n") }
}

extension Engine {
    /// Liest und prüft das Backup (für die Anzeige im Dialog und vor dem Import).
    nonisolated static func inspectWPress(_ url: URL) throws -> WPressPackage {
        let archive = try WPressArchive(url: url)
        let package = try archive.readPackage()
        if package.isEncrypted { throw HafenError(String(localized: "The backup is encrypted – please export it without a password.")) }
        if let c = package.compression, c.lowercased() != "gzip" {
            throw HafenError(String(localized: "The compression “\(c)” is not supported (gzip only)."))
        }
        if try archive.hasEntry("multisite.json") { throw HafenError(String(localized: "Multisite backups are not supported.")) }
        if try !archive.hasEntry("database.sql") { throw HafenError(String(localized: "The backup does not contain a database (database.sql).")) }
        return package
    }

    /// Importiert ein .wpress-Backup als neues Projekt. Liefert das Projekt bei Erfolg, sonst nil
    /// (Fehler in `errorMessage`; angelegte Teile werden wieder entfernt).
    func importWPress(archive archiveURL: URL, project input: Project) async -> Project? {
        var project = input
        let fm = FileManager.default
        let log = ImportLog()
        let root = URL(fileURLWithPath: project.documentRoot, isDirectory: true)
        let folderExisted = fm.fileExists(atPath: root.path)
        // Ein vorhandener .hafen-Ordner (Einstellungen/Sicherungen) bleibt beim Aufräumen erhalten.
        let hafenExisted = fm.fileExists(atPath: ProjectConfigFile.folderURL(documentRoot: root.path).path)
        var projectAdded = false
        var tempFiles: [URL] = []
        defer { busy = nil }

        func step(_ label: String) { busy = label; log.line(label) }
        func throttle(_ label: String) -> (Int64, Int64) -> Void {
            let t = PercentThrottle { [weak self] p in
                Task { @MainActor in
                    guard let self, self.busy?.hasPrefix(label) == true else { return }
                    self.busy = "\(label) \(p) %"
                }
            }
            return { t.report($0, $1) }
        }

        do {
            if let error = validate(project, requireFolder: false) { throw HafenError(error) }
            if !WPressImport.isFolderEmpty(root) { throw HafenError(String(localized: "The target folder is not empty: \(root.path)")) }
            guard let db = project.database else { throw HafenError(String(localized: "A database is required for the import.")) }

            step(String(localized: "Checking backup …"))
            let package = try await Task.detached { try Engine.inspectWPress(archiveURL) }.value
            let compression = package.compression?.lowercased()
            let prefix = WPressImport.tablePrefix(package.databasePrefix)
            log.line(String(localized: "Backup: \(archiveURL.path)\nOld URL: \(package.siteURL ?? "-"), WordPress \(package.wordPressVersion ?? "-"), PHP \(package.phpVersion ?? "-"), prefix \(prefix), compression \(compression ?? String(localized: "none"))"))

            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.createDirectory(at: Paths.tmp, withIntermediateDirectories: true)

            step(String(localized: "Downloading WordPress …"))
            let installed = try await WordPressCore.install(version: package.wordPressVersion, into: root)
            log.line(String(localized: "WordPress installed: \(installed)"))

            let contentDir = root.appendingPathComponent("wp-content", isDirectory: true)
            let sqlSource = Paths.tmp.appendingPathComponent("wpress-\(UUID().uuidString).sql")
            let sqlTransformed = Paths.tmp.appendingPathComponent("wpress-\(UUID().uuidString)-neu.sql")
            tempFiles = [sqlSource, sqlTransformed]

            let label = String(localized: "Extracting files …")
            step(label)
            let report = throttle(label)
            let extraction = try await Task.detached { () -> WPressExtractionResult in
                let archive = try WPressArchive(url: archiveURL)
                return try archive.extractSite(contentDir: contentDir, databaseFile: sqlSource,
                                               compression: compression, progress: report)
            }.value
            log.line(String(localized: "\(extraction.files) files extracted, \(extraction.skipped.count) skipped."))
            for s in extraction.skipped.prefix(200) { log.line(String(localized: "  skipped: \(s)")) }

            step(String(localized: "Creating project …"))
            let added = await add(project)
            projectAdded = projects.contains { $0.id == project.id }
            guard added else { throw CancelledImport() }
            busy = String(localized: "Preparing database …")
            let server = try await startDatabase()

            try WordPressCore.wpConfig(database: db, tablePrefix: prefix)
                .write(to: root.appendingPathComponent("wp-config.php"), atomically: true, encoding: .utf8)

            let collations = (try? await server.supportedCollations()) ?? []
            let scheme = project.https ? "https" : "http"
            let siteURL = "\(scheme)://\(project.primaryDomain)"
            let pairs = WPressReplacements.pairs(
                package: package, newSiteURL: siteURL, newHomeURL: siteURL,
                newUploadsURL: siteURL + "/wp-content/uploads/",
                newAbsolutePath: project.documentRoot + "/", newContentDir: project.documentRoot + "/wp-content")
            log.line(String(localized: "\(pairs.values.count) replacement pairs, \(pairs.raw.count) raw pairs, \(collations.count) collations."))

            let rewriteLabel = String(localized: "Rewriting database …")
            step(rewriteLabel)
            let report2 = throttle(rewriteLabel)
            let statements = try await Task.detached { () -> Int in
                let transformer = WPressSQLTransformer(tablePrefix: prefix, values: pairs.values, raw: pairs.raw,
                                                       supportedCollations: collations)
                return try transformer.transform(source: sqlSource, destination: sqlTransformed, progress: report2)
            }.value
            log.line(String(localized: "\(statements) SQL statements rewritten."))
            try? fm.removeItem(at: sqlSource)

            step(String(localized: "Importing database …"))
            let output = try await server.importDump(sqlTransformed, into: db.name, replace: false, continueOnError: true)
            var problems = 0
            if !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems += output.split(separator: "\n").count
                log.line(String(localized: "Import output:\n\(output)"))
            }

            step(String(localized: "Finishing up …"))
            let plugins = WPressImport.activePlugins(package.plugins, https: project.https) {
                fm.fileExists(atPath: contentDir.appendingPathComponent("plugins/\($0)").path)
            }
            log.line(String(localized: "Active plugins: \(plugins.count) of \(package.plugins.count)"))
            let sql = WPressImport.postImportStatements(database: db.name, prefix: prefix, plugins: plugins,
                                                        template: package.template, stylesheet: package.stylesheet)
            for statement in sql {
                do { try await server.execute(statement) } catch {
                    problems += 1
                    log.line(String(localized: "Follow-up step failed: \(error.localizedDescription)\n  \(String(statement.prefix(200)))"))
                }
            }

            for f in tempFiles { try? fm.removeItem(at: f) }
            log.line(String(localized: "Import complete."))
            // Erst jetzt gibt es wp-config.php und .htaccess: Umschreiberegeln (Automatik) neu ermitteln.
            do { try await apply() } catch { log.line(error.localizedDescription) }
            if problems > 0 {
                errorMessage = String(localized: "The import is complete, but SQL errors occurred (\(problems)). See the “wpress-import” log for details (“Logs” window).")
            }
            project.enabled = true
            return project
        } catch {
            let failed = error is CancelledImport ? nil : error.localizedDescription
            if let failed { log.line(String(localized: "Error: \(failed)")) }
            for f in tempFiles { try? fm.removeItem(at: f) }
            if projectAdded { await delete(project, dropDatabase: true, backupDatabase: false) }
            // Ordner war neu oder leer: wieder entfernen bzw. leeren.
            if folderExisted {
                for item in (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
                    where !(hafenExisted && item == ProjectConfigFile.folderName) {
                    try? fm.removeItem(at: root.appendingPathComponent(item))
                }
            } else {
                try? fm.removeItem(at: root)
            }
            if let failed { errorMessage = String(localized: "WordPress import failed:\n\(failed)") }
            return nil
        }
    }
}

/// Interner Abbruch, wenn `add` seinen Fehler schon gemeldet hat.
struct CancelledImport: Error {}
