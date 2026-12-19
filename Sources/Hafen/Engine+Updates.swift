import Foundation

extension Engine {
    // MARK: Updates

    /// Sucht online nach Updates für alle installierten Komponenten.
    /// `silent`: automatische Prüfung beim Start – ohne Log, Fortschrittsanzeige und Fehlermeldung.
    /// Rückgabe: `true`, wenn die Prüfung gelaufen ist, `false`, wenn sie gar nicht erst startete.
    @discardableResult
    func checkForUpdates(silent: Bool = false) async -> Bool {
        guard !checkingUpdates, busy == nil || !silent else { return false }
        checkingUpdates = true
        if !silent { busy = String(localized: "Checking for updates …") }
        defer {
            checkingUpdates = false
            if !silent { busy = nil }
        }
        var output: (@MainActor (String) -> Void)?
        if !silent { output = { [weak self] (text: String) in self?.log(text) } }
        var found: [ComponentUpdate] = []
        var problems: [String] = []
        do { found += try await UpdateService.checkBrew(log: output) } catch { problems.append(error.localizedDescription) }
        do { if let u = try await UpdateService.checkMySQL() { found.append(u) } }
        catch { problems.append(String(localized: "MySQL: \(error.localizedDescription)")) }
        do { if let u = try await UpdateService.checkAdminer() { found.append(u) } }
        catch { problems.append(String(localized: "Adminer: \(error.localizedDescription)")) }

        await refreshEnvironment()   // neue PHP-Versionen aus dem aktualisierten Tap
        updates = found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        lastUpdateCheck = Date()
        UpdateService.saveCache(.init(checkedAt: lastUpdateCheck!, updates: updates))
        if !silent {
            log(found.isEmpty ? String(localized: "\n✓ All components are up to date.\n\n")
                              : String(localized: "\n↑ Updates available: \(found.map { "\($0.title) \($0.installed) → \($0.available)" }.joined(separator: ", "))\n\n"))
            if !problems.isEmpty { errorMessage = String(localized: "Update check incomplete:\n") + problems.joined(separator: "\n") }
        }
        return true
    }

    /// Entscheidung, ob nach einer Prüfung automatisch installiert wird. Ein unquittierter Fehler
    /// (`setupTask != nil`) darf nicht überschrieben werden.
    static func shouldAutoInstall(checkRan: Bool, autoInstall: Bool, hasUpdates: Bool,
                                  busy: Bool, setupTaskActive: Bool, quitting: Bool) -> Bool {
        checkRan && autoInstall && hasUpdates && !busy && !setupTaskActive && !quitting
    }

    /// Prüft auf Updates und installiert sie bei aktivierter Einstellung nacheinander (stoppt beim ersten Fehler).
    func checkForUpdatesAndInstall(silent: Bool = false) async {
        let ran = await checkForUpdates(silent: silent)
        guard Self.shouldAutoInstall(checkRan: ran, autoInstall: settings.autoInstallUpdates, hasUpdates: !updates.isEmpty,
                                     busy: busy != nil, setupTaskActive: setupTask != nil, quitting: quitting) else { return }
        await applyAllUpdates()
    }

    func applyAllUpdates() async {
        setupTaskBatch = true
        defer { finishSetupTaskBatch() }
        for update in updates {
            await applyUpdate(update)
            if setupTask?.error != nil { return }
        }
    }

    /// Installiert ein Update und startet betroffene, laufende Dienste neu.
    func applyUpdate(_ update: ComponentUpdate) async {
        let compiles = update.id.hasPrefix("php@") && PHPService.compilesFromSource
        let label = compiles
            ? String(localized: "Updating \(update.title) … (compiling, approx. 20–40 min.)")
            : String(localized: "Updating \(update.title) …")
        await performSetupTask(label, action: SetupAction(update)) {
            switch update.kind {
            case .brew(let formula, let replacement):
                if let replacement {
                    try await Brew.install(replacement, onOutput: { [weak self] in self?.log($0) })
                } else {
                    try await Brew.upgrade(formula, onOutput: { [weak self] in self?.log($0) })
                }
                await refreshEnvironment()
                try await restartAfterBrewUpgrade(id: update.id)
            case .mysql(let dist):
                let running = processes.isRunning(MySQLService.processName)
                if running { await processes.stop(MySQLService.processName) }
                try await dist.install { [weak self] in self?.busy = $0 }
                await refreshEnvironment()
                // Neuen Server einmal starten: mysqld aktualisiert dabei die Systemtabellen.
                if database == .mysql, DatabaseServer.mysql.isInitialized {
                    try await startDatabase()
                    if !running { await processes.stop(MySQLService.processName) }
                }
                MySQLDistribution.removeVersions(except: dist.version)
            case .adminer(let release):
                try await AdminerService.install(release) { [weak self] in self?.busy = $0 }
            }
            log(String(localized: "✓ \(update.title) updated: \(update.installed) → \(update.available)\n\n"))
            updates.removeAll { $0.id == update.id }
            if let checked = lastUpdateCheck { UpdateService.saveCache(.init(checkedAt: checked, updates: updates)) }
        }
        await refreshEnvironment()
    }

    /// Startet nach einem Homebrew-Update (oder einer Reparatur) die betroffenen, laufenden Dienste neu.
    func restartAfterBrewUpgrade(id: String) async throws {
        switch id {
        case "caddy":
            guard isRunning else { return }
            await processes.stop(CaddyService.processName)
            try processes.start(CaddyService.processName, executable: CaddyService.binary, arguments: CaddyService.runArguments)
        case "httpd":
            guard processes.isRunning(ApacheService.processName) else { return }
            await processes.stop(ApacheService.processName)
            try await syncApache()
        case "mariadb":
            guard database == .mariadb, DatabaseServer.mariadb.isInitialized else { return }
            let running = processes.isRunning(MySQLService.processName)
            if running { await processes.stop(MySQLService.processName) }
            try await startDatabase().upgradeSystemTables()
            if !running { await processes.stop(MySQLService.processName) }
        case MailpitService.formula:
            guard processes.isRunning(MailpitService.processName) else { return }
            await processes.stop(MailpitService.processName)
            try startMailpit()
        case let id where id.hasPrefix("xdebug@"):
            try await restartPHPPool(String(id.dropFirst(7)))
        default:
            // php@X.Y: laufenden Pool mit der neuen Binary neu starten.
            let version = String(id.dropFirst(4))
            let name = PHPService.processName(version)
            guard processes.isRunning(name) else { return }
            await processes.stop(name)
            try startPHPPools()
        }
    }
}
