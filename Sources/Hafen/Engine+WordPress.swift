import Foundation

/// Ergebnis des Lesens der Multisite-Domains eines Projekts (für die Anzeige).
struct MultisiteStatus: Equatable {
    /// Domains aus der Datenbank, die nicht übernommen wurden (keine Subdomain des Projekts oder schon vergeben).
    var ignored: [String] = []
    var error: String?
}

extension Engine {
    // MARK: WordPress Multisite

    /// Liest bei Multisite-Projekten die Domains aus `wp_blogs`/`wp_site` und übernimmt Subdomains der
    /// Projektdomains in `multisiteDomains`. Läuft die Datenbank nicht, bleiben die gespeicherten Domains.
    /// Speichert nicht selbst – liefert `true`, wenn sich etwas geändert hat.
    @discardableResult
    func refreshMultisiteDomains() async -> Bool {
        let dbRunning = database != nil && processes.isRunning(MySQLService.processName)
        var changed = false
        for p in projects {
            // Ordner nicht erreichbar (z. B. Volume nicht verbunden): nichts ändern.
            guard FileManager.default.fileExists(atPath: p.documentRoot) else { continue }
            let info = p.rewriteMode == .none ? nil : WordPressSite.load(documentRoot: p.documentRoot)
            let rules = WordPressSite.resolve(mode: p.rewriteMode, info: info)
            guard let rules, rules.mode.isMultisite else {
                // Kein Multisite (mehr): übernommene Domains entfernen.
                if !p.multisiteDomains.isEmpty { changed = modifyProject(p.id) { $0.multisiteDomains = [] } || changed }
                multisiteStatus[p.id] = nil
                continue
            }
            // Domains, die nicht mehr zu den Projektdomains passen (z. B. Domain geändert), sofort entfernen –
            // auch ohne laufende Datenbank.
            let stillValid = WordPressSite.acceptedDomains(found: p.multisiteDomains, projectDomains: p.domains).accepted
            if stillValid != p.multisiteDomains { changed = modifyProject(p.id) { $0.multisiteDomains = stillValid } || changed }
            guard dbRunning, let db = database else { multisiteStatus[p.id] = nil; continue }
            var status = MultisiteStatus()
            do {
                let found = try await queryMultisiteDomains(db: db, database: info?.dbName ?? p.database?.name,
                                                            prefix: info?.tablePrefix ?? "wp_")
                let taken = Set(projects.filter { $0.id != p.id }.flatMap(\.servedDomains))
                var (accepted, ignored) = WordPressSite.acceptedDomains(found: found, projectDomains: p.domains)
                ignored += accepted.filter(taken.contains)
                accepted.removeAll(where: taken.contains)
                status.ignored = ignored.sorted()
                if accepted != p.multisiteDomains { changed = modifyProject(p.id) { $0.multisiteDomains = accepted } || changed }
            } catch {
                status.error = error.localizedDescription
            }
            multisiteStatus[p.id] = status
        }
        return changed
    }

    /// Liest die Multisite-Domains erneut und wendet sie an (Datenbank wird bei Bedarf gestartet).
    func rereadMultisiteDomains() async {
        await perform(String(localized: "Reading multisite domains …")) {
            if database != nil && !processes.isRunning(MySQLService.processName) { try await startDatabase() }
            try await apply()
        }
    }

    private func queryMultisiteDomains(db: DatabaseServer, database name: String?, prefix: String) async throws -> [String] {
        guard let name, name.range(of: #"^[A-Za-z0-9_$-]+$"#, options: .regularExpression) != nil else {
            throw HafenError(String(localized: "No database found for this project (wp-config.php: DB_NAME)."))
        }
        guard prefix.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) != nil else {
            throw HafenError(String(localized: "Invalid table prefix: \(prefix)"))
        }
        let rows = try await db.query("""
            SELECT domain FROM `\(name)`.`\(prefix)blogs` UNION SELECT domain FROM `\(name)`.`\(prefix)site`
            """)
        return rows.compactMap(\.first)
    }

    private func modifyProject(_ id: Project.ID, _ change: (inout Project) -> Void) -> Bool {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return false }
        change(&projects[i])
        return true
    }
}
