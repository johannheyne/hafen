import Foundation

extension Engine {
    // MARK: Updates

    /// Letzter planmäßiger Prüftermin (`minute` Minuten nach Mitternacht) vor oder zum Zeitpunkt `now`:
    /// heute, solange er nicht in der Zukunft liegt, sonst gestern. Kalenderrechnung, daher auch an Zeitumstellungstagen korrekt.
    static func lastScheduledUpdateCheck(now: Date, minute: Int, calendar: Calendar) -> Date? {
        let minute = (0..<1440).contains(minute) ? minute : AppSettings.defaultUpdateCheckMinute
        let today = calendar.startOfDay(for: now)
        for offset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let slot = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
                                         matchingPolicy: .nextTime) else { continue }
            if slot <= now { return slot }
        }
        return nil
    }

    /// Ist die tägliche Prüfung fällig? Ja, wenn der letzte Termin erreicht ist, seither weder geprüft noch die
    /// Uhrzeit geändert wurde und der letzte Fehlversuch mindestens 1 h zurückliegt. Ein Zeitpunkt in der Zukunft
    /// (Uhr umgestellt) zählt als „nie geprüft“. Verpasste Termine (Schlaf, App geschlossen) werden so nachgeholt.
    static func isUpdateCheckDue(now: Date, lastCheck: Date?, minute: Int, notBefore: Date?,
                                 lastFailedAttempt: Date?, calendar: Calendar = .current) -> Bool {
        guard let slot = lastScheduledUpdateCheck(now: now, minute: minute, calendar: calendar) else { return false }
        if let lastCheck, lastCheck <= now, lastCheck >= slot { return false }
        if let notBefore, notBefore >= slot { return false }
        if let failed = lastFailedAttempt, failed <= now, now.timeIntervalSince(failed) < 3600 { return false }
        return true
    }

    /// Eine Runde der Zeitplanprüfung: führt die stille Prüfung aus, wenn sie fällig ist.
    func runScheduledUpdateCheckIfDue() async {
        guard Brew.isInstalled, !quitting,
              Self.isUpdateCheckDue(now: Date(), lastCheck: lastUpdateCheck, minute: settings.updateCheckMinute,
                                    notBefore: updateScheduleChangedAt, lastFailedAttempt: lastFailedUpdateCheck) else { return }
        await checkForUpdatesAndInstall(silent: true)
    }

    /// Sucht online nach Updates für alle installierten Komponenten.
    /// `silent`: automatische tägliche Prüfung – ohne Log, Fortschrittsanzeige und Fehlermeldung.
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
        do { found += try await UpdateService.checkBrew(log: output) } catch {
            if silent {
                // Meist offline (z. B. kurz nach dem Aufwachen): bisherigen Stand behalten, später erneut versuchen.
                lastFailedUpdateCheck = Date()
                return false
            }
            problems.append(error.localizedDescription)
        }
        do { if let u = try await UpdateService.checkMySQL() { found.append(u) } }
        catch { problems.append(String(localized: "MySQL: \(error.localizedDescription)")) }
        do { if let u = try await UpdateService.checkAdminer() { found.append(u) } }
        catch { problems.append(String(localized: "Adminer: \(error.localizedDescription)")) }

        await refreshEnvironment()   // neue PHP-Versionen aus dem aktualisierten Tap
        updates = found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        lastUpdateCheck = Date()
        lastFailedUpdateCheck = nil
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
                // Erst laden, prüfen und entpacken (eigener Ordner je Version) – der alte Server läuft solange weiter
                // und bleibt bei einem Fehler unberührt. Danach nur kurz für den Wechsel stoppen.
                try await dist.install { [weak self] in self?.busy = $0 }
                busy = label
                let running = processes.isRunning(MySQLService.processName)
                if running { await processes.stop(MySQLService.processName) }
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
