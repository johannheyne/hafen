import Foundation

extension Engine {
    // MARK: Projekte

    /// `requireFolder: false`: der Ordner darf noch fehlen (wird z. B. beim WordPress-Import erst angelegt).
    func validate(_ project: Project, requireFolder: Bool = true) -> String? {
        if project.name.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Please enter a name.") }
        if project.domains.isEmpty { return String(localized: "Please enter at least one domain.") }
        if let bad = project.domains.first(where: { !ProjectRules.isValidDomain($0) }) {
            return String(localized: "Invalid domain: \(bad) (example: client.test)")
        }
        let others = Set(projects.filter { $0.id != project.id }.flatMap(\.servedDomains))
        if let dup = project.domains.first(where: others.contains) {
            return String(localized: "The domain \(dup) is already used by another project.")
        }
        var isDir: ObjCBool = false
        if requireFolder, !FileManager.default.fileExists(atPath: project.documentRoot, isDirectory: &isDir) || !isDir.boolValue {
            return String(localized: "The folder does not exist: \(project.documentRoot)")
        }
        if project.phpVersion.isEmpty { return String(localized: "Please choose a PHP version.") }
        if let error = project.php.validationError { return error }
        if let db = project.database,
           let other = projects.first(where: { $0.id != project.id && $0.database?.name == db.name }) {
            return String(localized: "The database \(db.name) already belongs to the project “\(other.name)”.")
        }
        return nil
    }

    func suggestedDatabase(for name: String) -> DatabaseInfo {
        var base = ProjectRules.identifier(from: name, maxLength: 40)
        // Auch Namen nicht zugeordneter Datenbanken meiden – sonst würde eine fremde DB übernommen.
        let used = Set(projects.compactMap { $0.database?.name } + orphanDatabases.map(\.name))
        if used.contains(base) {
            var i = 2
            while used.contains("\(base)_\(i)") { i += 1 }
            base = "\(base)_\(i)"
        }
        return DatabaseInfo(name: base, user: String(base.prefix(32)), password: ProjectRules.randomPassword())
    }

    func add(_ project: Project) async -> Bool {
        var ok = false
        await perform(String(localized: "Creating project …")) {
            if let db = project.database {
                try await startDatabase().createDatabase(db)
            }
            projects.append(project)
            projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            try await apply()
            didAssignDatabase(project.database)
            updateWPConfig(for: project)
            ok = true
        }
        return ok
    }

    /// Trägt die Zugangsdaten der neuen Datenbank in eine vorhandene wp-config.php des Projektordners ein.
    /// Fehler brechen den Vorgang nicht ab, sondern landen im Protokoll.
    func updateWPConfig(for project: Project) {
        guard let db = project.database,
              let url = WordPressSite.wpConfigURL(documentRoot: project.documentRoot),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let updated = WordPressSite.updatingDatabaseCredentials(in: text, database: db) else { return }
        do {
            try updated.write(to: url, atomically: true, encoding: .utf8)
            log(String(localized: "wp-config.php updated with the new database credentials.\n"))
        } catch {
            log(String(localized: "wp-config.php could not be updated with the new database credentials: \(error.localizedDescription)\n"))
        }
    }

    func update(_ project: Project) async -> Bool {
        var ok = false
        await perform(String(localized: "Saving project …")) {
            guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
            let old = projects[index]
            if let db = project.database, old.database == nil {
                try await startDatabase().createDatabase(db)
            }
            projects[index] = project
            try await apply()
            pruneGroupStartSettings()
            if old.database == nil {
                didAssignDatabase(project.database)
                updateWPConfig(for: project)
            }
            ok = true
        }
        return ok
    }

    /// Pfad der SQL-Sicherung, die vor dem Entfernen angelegt wird (lokale Zeitzone):
    /// mit `.hafen`-Ordner `<documentRoot>/.hafen/<dbname>-<yyyy-MM-dd-HHmmss>.sql`, sonst im Hafen-Datenordner
    /// `~/Library/Application Support/Hafen/backups/<Projektname>/<dbname>-<yyyy-MM-dd-HHmmss>.sql`.
    nonisolated static func databaseBackupURL(for project: Project, database: String, date: Date = Date(),
                                              useHafenFolder: Bool = true, backupsFolder: URL = Paths.backups) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let file = "\(database)-\(formatter.string(from: date)).sql"
        if useHafenFolder {
            return ProjectConfigFile.folderURL(documentRoot: project.documentRoot).appendingPathComponent(file)
        }
        // Projektname als Ordnername: Pfadtrenner und Doppelpunkte ersetzen.
        let name = project.name.map { "/:\\".contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        return backupsFolder.appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "project" : name, isDirectory: true)
            .appendingPathComponent(file)
    }

    // MARK: Einstellungsdatei im Projektordner (.hafen/project.json)

    /// Schreibt `.hafen/project.json` eines Projekts, wenn sich der Inhalt geändert hat. Fehlt der Ordner oder
    /// ist er nicht beschreibbar, wird das nur protokolliert – der eigentliche Vorgang scheitert daran nie.
    func writeProjectConfig(_ project: Project) {
        do {
            try ProjectConfigFile.write(project, enabled: settings.useHafenFolder)
        } catch {
            log(String(localized: "The settings file .hafen/project.json couldn’t be written for “\(project.name)”: \(error.localizedDescription)\n"))
        }
    }

    /// Einstellungsdateien aller Projekte aktualisieren (nur geänderte werden geschrieben).
    func writeProjectConfigs() {
        for project in projects { writeProjectConfig(project) }
    }

    func delete(_ project: Project, dropDatabase: Bool, backupDatabase: Bool = true) async {
        await perform(String(localized: "Removing project …")) {
            // Einstellungen im Projektordner auf den letzten Stand bringen – damit lässt sich das Projekt später
            // aus dem Ordner wieder anlegen. (Nicht beim Aufräumen nach einer gescheiterten Installation.)
            if backupDatabase { writeProjectConfig(project) }
            // Zuerst die Datenbank sichern; scheitert das, wird nichts entfernt.
            if backupDatabase, let db = project.database {
                let useFolder = settings.useHafenFolder
                var isDir: ObjCBool = false
                // Ohne .hafen-Ordner geht die Sicherung in den Hafen-Datenordner (der Projektordner wird nicht gebraucht).
                if !useFolder || (FileManager.default.fileExists(atPath: project.documentRoot, isDirectory: &isDir) && isDir.boolValue) {
                    do {
                        let url = Self.databaseBackupURL(for: project, database: db.name, useHafenFolder: useFolder)
                        if useFolder {
                            // Legt .hafen samt .htaccess-Schutz an (Fehler beim Schutz sind unkritisch).
                            if (try? ProjectConfigFile.ensureFolder(documentRoot: project.documentRoot)) == nil {
                                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                            }
                        } else {
                            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        }
                        try await startDatabase().export(database: db.name, to: url)
                        if !useFolder { log(String(localized: "Database backup saved to \(url.path)\n")) }
                    } catch {
                        throw HafenError(String(localized: "The database \(db.name) could not be backed up, so the project was not removed: \(error.localizedDescription)"))
                    }
                }
            }
            // Zugangsdaten zuerst merken: Scheitert ein späterer Schritt, bleibt die Datenbank
            // unter „Nicht zugeordnete Datenbanken“ auffindbar und zuordenbar.
            if let db = project.database {
                var detached = ProjectStore.loadDetachedDatabases().filter { $0.name != db.name }
                detached.append(db)
                ProjectStore.saveDetachedDatabases(detached)
            }
            projects.removeAll { $0.id == project.id }
            try await apply()
            pruneGroupStartSettings()
            // Datenbank erst löschen, wenn das Projekt sicher entfernt ist.
            guard dropDatabase, let db = project.database else { return }
            do {
                try await startDatabase().dropDatabase(db)
            } catch {
                throw HafenError(String(localized: "The project was removed, but the database \(db.name) was not deleted: \(error.localizedDescription)\nYou can delete it under Setup → Database → “Unassigned Databases”."))
            }
            ProjectStore.saveDetachedDatabases(ProjectStore.loadDetachedDatabases().filter { $0.name != db.name })
        }
    }

    // MARK: Nicht zugeordnete Datenbanken

    /// Lädt die Datenbanken, die keinem Projekt zugeordnet sind (startet den Datenbank-Server bei Bedarf).
    func loadOrphanDatabases() async {
        guard !loadingOrphans else { return }
        loadingOrphans = true
        defer { loadingOrphans = false }
        do {
            guard database != nil else {
                orphanDatabases = []
                orphanError = String(localized: "No database server installed.")
                return
            }
            let assigned = Set(projects.compactMap { $0.database?.name })
            let detached = ProjectStore.loadDetachedDatabases()
            let all = try await startDatabase().userDatabases()
            orphanDatabases = all.filter { !assigned.contains($0.name) }.map { db in
                OrphanDatabase(name: db.name, users: db.users, knownCredentials: detached.first { $0.name == db.name })
            }
            // Gespeicherte Zugangsdaten für gelöschte Datenbanken aufräumen.
            let existing = Set(all.map(\.name))
            ProjectStore.saveDetachedDatabases(detached.filter { existing.contains($0.name) && !assigned.contains($0.name) })
            orphanError = nil
        } catch {
            orphanDatabases = []
            orphanError = error.localizedDescription
        }
    }

    func dropOrphanDatabase(_ orphan: OrphanDatabase) async {
        await perform(String(localized: "Deleting database \(orphan.name) …")) {
            let users = Array(Set(orphan.users + [orphan.knownCredentials?.user].compactMap { $0 }))
            try await startDatabase().dropDatabase(named: orphan.name, users: users)
            ProjectStore.saveDetachedDatabases(ProjectStore.loadDetachedDatabases().filter { $0.name != orphan.name })
        }
        await loadOrphanDatabases()
    }

    /// Nach dem Zuordnen: gemerkte Zugangsdaten entfernen und die Liste aktualisieren.
    private func didAssignDatabase(_ db: DatabaseInfo?) {
        guard let db else { return }
        ProjectStore.saveDetachedDatabases(ProjectStore.loadDetachedDatabases().filter { $0.name != db.name })
        orphanDatabases.removeAll { $0.name == db.name }
    }

    func setEnabled(_ project: Project, _ enabled: Bool) async {
        var p = project
        p.enabled = enabled
        if enabled { stoppedProjects.remove(project.id) }
        _ = await update(p)
    }

    // MARK: Ordner

    /// Alle Ordnerpfade (einschließlich übergeordneter Ordner) in Baumreihenfolge, Geschwister in der
    /// manuell festgelegten Reihenfolge.
    var groups: [String] { ProjectRules.allGroups(projects.map(\.group), order: settings.groupOrder) }

    /// Verschiebt Projekte in einen Ordner (nil = aus dem Ordner nehmen). Betrifft nur die Darstellung.
    func move(_ ids: [Project.ID], toGroup group: String?) {
        let target = ProjectRules.normalizedGroup(group, existing: groups)
        let ids = Set(ids)
        for i in projects.indices where ids.contains(projects[i].id) { projects[i].group = target }
        saveProjectList()
        pruneGroupStartSettings()
    }

    /// Benennt einen Ordner um (nur der letzte Teil des Pfads; Unterordner wandern mit).
    /// Existiert der neue Name auf derselben Ebene schon, werden beide zusammengeführt. Liefert den neuen Pfad.
    @discardableResult
    func renameGroup(_ old: String, to new: String) -> String? {
        let name = ProjectRules.groupComponents(new).joined(separator: " ")
        guard !name.isEmpty else { return old }
        let path = ProjectRules.parentGroup(old).map { $0 + String(ProjectRules.groupSeparator) + name } ?? name
        return relocateGroup(old, to: path)
    }

    /// Verschiebt einen Ordner samt Inhalt in einen anderen Ordner (nil = oberste Ebene). Liefert den neuen Pfad.
    @discardableResult
    func moveGroup(_ group: String, into parent: String?) -> String? {
        if let parent, ProjectRules.isGroup(parent, inside: group) { return group }   // nicht in sich selbst
        let name = ProjectRules.groupName(group)
        return relocateGroup(group, to: parent.map { $0 + String(ProjectRules.groupSeparator) + name } ?? name)
    }

    /// Löst einen Ordner auf – Projekte und Unterordner rücken eine Ebene nach oben.
    func dissolveGroup(_ name: String) {
        for i in projects.indices {
            projects[i].group = ProjectRules.groupAfterDissolving(projects[i].group, name)
        }
        saveProjectList()
        settings.groupStartWithAll.removeValue(forKey: name)
        rekeyGroupStartSettings { ProjectRules.groupAfterDissolving($0, name) }
        // Der Inhalt rückt an die Stelle des aufgelösten Ordners.
        rekeyGroupOrder { $0 == name ? nil : ProjectRules.groupAfterDissolving($0, name) }
        pruneGroupStartSettings()
    }

    /// Ordnet einen Ordner direkt vor bzw. nach `sibling` ein. Liegt er auf einer anderen Ebene, wandert er zuvor
    /// samt Inhalt in den übergeordneten Ordner von `sibling` (so lässt er sich auch wieder herausziehen, bis auf
    /// die oberste Ebene). Gibt es dort schon einen gleichnamigen Ordner, werden beide zusammengeführt.
    /// Liefert den neuen Pfad.
    @discardableResult
    func placeGroup(_ group: String, relativeTo sibling: String, after: Bool) -> String? {
        let all = groups
        guard all.contains(group), all.contains(sibling), group != sibling,
              !ProjectRules.isGroup(sibling, inside: group) else { return group }   // nicht in sich selbst
        let parent = ProjectRules.parentGroup(sibling)
        var path = group
        if ProjectRules.parentGroup(group) != parent {
            guard let moved = moveGroup(group, into: parent) else { return group }
            path = moved
        }
        // Mit `sibling` selbst zusammengeführt: nichts mehr einzuordnen.
        guard path != sibling, ProjectRules.parentGroup(path) == parent else { return path }
        setGroupOrder(ProjectRules.reorderedGroups(groups, moving: path, relativeTo: sibling, after: after))
        return path
    }

    /// Verschiebt einen Ordner unter seinen Geschwistern um eine Stelle (−1 = nach oben, +1 = nach unten).
    func shiftGroup(_ group: String, by offset: Int) {
        guard let neighbor = ProjectRules.siblingGroup(of: group, offset: offset, in: groups) else { return }
        placeGroup(group, relativeTo: neighbor, after: offset > 0)
    }

    /// Ordner `old` samt Unterordnern nach `path` verlegen (zusammenführen, wenn es ihn schon gibt).
    private func relocateGroup(_ old: String, to path: String) -> String? {
        let others = groups.filter { !ProjectRules.isGroup($0, inside: old) }
        guard let target = ProjectRules.normalizedGroup(path, existing: others), target != old else { return old }
        for i in projects.indices {
            projects[i].group = ProjectRules.relocatedGroup(projects[i].group, from: old, to: target)
        }
        saveProjectList()
        // Festlegungen für den Gesamtstart mitnehmen (beim Zusammenführen gilt die des Zielordners).
        rekeyGroupStartSettings { ProjectRules.relocatedGroup($0, from: old, to: target) }
        // Reihenfolge: beim Umbenennen behält der Ordner seinen Platz; in einem anderen Ordner reiht er sich
        // (bis zum manuellen Einordnen) alphabetisch hinter die sortierten Geschwister ein.
        let sameLevel = ProjectRules.parentGroup(old) == ProjectRules.parentGroup(target)
        rekeyGroupOrder { $0 == old && !sameLevel ? nil : ProjectRules.relocatedGroup($0, from: old, to: target) }
        pruneGroupStartSettings()
        return target
    }

    /// Ordner-Festlegungen auf neue Pfade umschlüsseln; vorhandene Festlegungen am Ziel haben Vorrang.
    private func rekeyGroupStartSettings(_ transform: (String) -> String?) {
        var result: [String: Bool] = [:]
        var moved: [String: Bool] = [:]
        for (key, value) in settings.groupStartWithAll {
            guard let newKey = transform(key) else { continue }
            if newKey == key { result[key] = value } else { moved[newKey] = value }
        }
        for (key, value) in moved where result[key] == nil { result[key] = value }
        guard result != settings.groupStartWithAll else { return }
        settings.groupStartWithAll = result
        saveSettings()
    }

    /// Ordner-Reihenfolge auf neue Pfade umschlüsseln (nil = Eintrag entfällt).
    private func rekeyGroupOrder(_ transform: (String) -> String?) {
        setGroupOrder(ProjectRules.rekeyedGroupOrder(settings.groupOrder, transform))
    }

    private func setGroupOrder(_ order: [String]) {
        guard order != settings.groupOrder else { return }
        settings.groupOrder = order
        saveSettings()
    }

    /// Festlegungen und Reihenfolge verschwundener Ordner entfernen (sonst erbte ein neuer Ordner gleichen
    /// Namens sie).
    func pruneGroupStartSettings() {
        let existing = Set(groups)
        let kept = settings.groupStartWithAll.filter { existing.contains($0.key) }
        let order = settings.groupOrder.filter(existing.contains)
        guard kept != settings.groupStartWithAll || order != settings.groupOrder else { return }
        settings.groupStartWithAll = kept
        settings.groupOrder = order
        saveSettings()
    }

    // MARK: Gesamtstart („Alle Server starten“)

    /// Legt fest, ob ein Projekt beim Gesamtstart mitstartet (nil = wie Ordner/Grundeinstellung).
    func setStartWithAll(_ project: Project, _ value: Bool?) {
        guard let i = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[i].startWithAll = value
        saveProjectList()
    }

    /// Legt fest, ob ein Ordner (samt Unterordnern ohne eigene Festlegung) beim Gesamtstart mitstartet
    /// (nil = wie übergeordneter Ordner bzw. Grundeinstellung).
    func setGroupStartWithAll(_ group: String, _ value: Bool?) {
        settings.groupStartWithAll[group] = value
        saveSettings()
    }

    private func saveProjectList() {
        do { try ProjectStore.save(projects) } catch { errorMessage = error.localizedDescription }
        writeProjectConfigs()
    }

    // MARK: Datenbank exportieren / importieren

    func exportDatabase(of project: Project, to file: URL) async {
        guard let db = project.database else { return }
        await perform(String(localized: "Exporting database \(db.name) …")) {
            try await startDatabase().export(database: db.name, to: file)
        }
    }

    /// Importiert einen SQL-Dump. Bei WordPress-Projekten (wp-config.php mit `$table_prefix`) werden
    /// Tabellenpräfix und URLs des Dumps an das Projekt angepasst (siehe `SQLImportAdapter`).
    func importDatabase(into project: Project, from file: URL, replace: Bool) async {
        guard let db = project.database else { return }
        await perform(String(localized: "Importing \(file.lastPathComponent) into \(db.name) …")) {
            let server = try await startDatabase()
            guard let newPrefix = WordPressSite.configuredTablePrefix(documentRoot: project.documentRoot) else {
                try await server.importDump(file, into: db.name, replace: replace)
                return
            }
            try await importWordPressDump(file, into: project, database: db, newPrefix: newPrefix,
                                          server: server, replace: replace)
        }
    }

    private func importWordPressDump(_ file: URL, into project: Project, database db: DatabaseInfo, newPrefix: String,
                                     server: DatabaseServer, replace: Bool) async throws {
        let fm = FileManager.default
        let log = ImportLog(name: "sql-import", title: "SQL import")
        var tempFiles: [URL] = []
        defer { for f in tempFiles { try? fm.removeItem(at: f) } }

        func throttle(_ label: String) -> (Int64, Int64) -> Void {
            let t = PercentThrottle { [weak self] p in
                Task { @MainActor in
                    guard let self, self.busy?.hasPrefix(label) == true else { return }
                    self.busy = "\(label) \(p) %"
                }
            }
            return { t.report($0, $1) }
        }

        let newURL = "\(project.https ? "https" : "http")://\(project.primaryDomain)"
        log.line(String(localized: "File: \(file.path)\nDatabase: \(db.name), table prefix of the project: \(newPrefix), URL: \(newURL)"))
        do {
            try fm.createDirectory(at: Paths.tmp, withIntermediateDirectories: true)
            var source = file
            if file.pathExtension.lowercased() == "gz" {
                busy = String(localized: "Unpacking dump …")
                let unpacked = Paths.tmp.appendingPathComponent("sql-import-\(UUID().uuidString).sql")
                tempFiles.append(unpacked)
                let r = await Shell.run("/bin/bash", ["-c", "gzip -dc \"$1\" > \"$2\"", "bash", file.path, unpacked.path])
                guard r.ok else { throw HafenError(String(localized: "Couldn’t unpack \(file.lastPathComponent):\n\(r.output.suffix(800))")) }
                source = unpacked
            }

            let analyzeLabel = String(localized: "Analyzing dump …")
            busy = analyzeLabel
            let report = throttle(analyzeLabel)
            let input = source
            let analysis = try await Task.detached { try SQLImportAdapter.analyze(file: input, progress: report) }.value
            let plan = SQLImportAdapter.Plan(analysis: analysis, newPrefix: newPrefix, newURL: newURL)

            if let old = analysis.prefix {
                log.line(String(localized: "Table prefix: \(old) → \(newPrefix) (\(plan.renamedTables.count) tables)"))
            } else {
                log.line(String(localized: "No WordPress tables found in the dump – table prefix unchanged."))
            }
            if analysis.siteURL == nil && analysis.homeURL == nil {
                log.line(String(localized: "No URL found in the dump (siteurl/home)."))
            }
            for url in plan.urls { log.line(String(localized: "URL: \(url.old) → \(url.new)")) }

            var dump = source
            if plan.isEmpty {
                log.line(String(localized: "The dump already matches the project – imported unchanged."))
            } else {
                let collations = (try? await server.supportedCollations()) ?? []
                let adapted = Paths.tmp.appendingPathComponent("sql-import-\(UUID().uuidString)-adapted.sql")
                tempFiles.append(adapted)
                let adaptLabel = String(localized: "Adapting dump to the project …")
                busy = adaptLabel
                let report2 = throttle(adaptLabel)
                let changed = try await Task.detached {
                    try SQLImportAdapter.rewrite(source: input, destination: adapted, plan: plan,
                                                 supportedCollations: collations, progress: report2)
                }.value
                log.line(String(localized: "\(changed) SQL statements adapted."))
                dump = adapted
            }

            busy = String(localized: "Importing database …")
            try await server.importDump(dump, into: db.name, replace: replace)
            log.line(String(localized: "Import complete."))
        } catch {
            log.line(String(localized: "Error: \(error.localizedDescription)"))
            throw error
        }
    }
}
