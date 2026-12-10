import Foundation

extension Engine {
    // MARK: Server

    /// Wird das Projekt gerade ausgeliefert (Server laufen, aktiv, nicht per Ordner beendet)?
    func isServed(_ project: Project) -> Bool {
        isRunning && project.enabled && !stoppedProjects.contains(project.id)
    }

    /// Projekte, die bei „Alle Server starten“ mitlaufen (aktiv und nicht ausgeschlossen).
    var projectsStartingWithAll: [Project] { projects.filter(settings.startsWithAll) }

    /// Startet die Server mit allen Projekten, die für den Gesamtstart vorgesehen sind; die übrigen
    /// bleiben beendet und lassen sich einzeln oder per Ordner dazuschalten.
    /// `automatic`: beim Öffnen der App – ohne Meldung, wenn kein Projekt vorgesehen ist.
    func startAll(automatic: Bool = false) async {
        let included = Set(projectsStartingWithAll.map(\.id))
        guard !included.isEmpty || projects.isEmpty else {
            if !automatic {
                errorMessage = String(localized: "No project is set to start with “Start All Servers”. Start projects individually or by folder, or choose what starts under Setup → General or on the project/folder.")
            }
            return
        }
        stoppedProjects = Set(projects.map(\.id)).subtracting(included)
        await perform(String(localized: "Starting servers …")) { try await startServers() }
        if !isRunning { stoppedProjects = [] }
    }

    private func startServers() async throws {
        await refreshEnvironment()
        guard caddyInstalled else { throw HafenError(String(localized: "Caddy is not installed (see Setup).")) }
        if database != nil {
            try await startDatabase()
            if await refreshMultisiteDomains() {
                try ProjectStore.save(projects)
                writeProjectConfigs()
            }
        }
        try startPHPPools()
        if adminerInstalled { try AdminerService.writeWrapper() }
        try writeCaddyfile()
        for port in [80, 443] { try await ensurePortFree(port, service: "Caddy") }
        try await ensurePortFree(CaddyService.adminPort, service: String(localized: "Caddy (Admin API)"))
        if adminerSite != nil { try await ensurePortFree(settings.adminerPort, service: "Adminer") }
        try await syncApache()
        if mailpitActive && !processes.isRunning(MailpitService.processName) {
            for port in [MailpitService.webPort, MailpitService.smtpPort] { try await ensurePortFree(port, service: "Mailpit") }
            try startMailpit()
        }
        // Freigabe VOR dem Start, damit Caddy von Anfang an Verbindungen aus dem Netzwerk annimmt.
        await ensureCaddyFirewallAllowed()
        try processes.start(CaddyService.processName, executable: CaddyService.binary, arguments: CaddyService.runArguments)
        try await syncHosts()
        updateBonjour()
        // Caddy erzeugt die lokale CA beim Start – danach Vertrauensstatus prüfen.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        certTrusted = await CaddyService.isTrusted()
    }

    func stopAll() async {
        await perform(String(localized: "Stopping servers …")) {
            await processes.stopAll()
        }
        stoppedProjects = []
        updateBonjour()
    }

    // MARK: Einzelne Projekte / Ordner starten und beenden

    /// Projekte eines Ordners einschließlich aller Unterordner.
    func projects(inGroup group: String) -> [Project] {
        projects.filter { ProjectRules.isGroup($0.group, inside: group) }
    }

    func startGroup(_ group: String) async {
        await start(projects(inGroup: group).map(\.id),
                    label: String(localized: "Starting folder “\(ProjectRules.groupName(group))” …"))
    }

    func stopGroup(_ group: String) async {
        await stop(projects(inGroup: group).map(\.id),
                   label: String(localized: "Stopping folder “\(ProjectRules.groupName(group))” …"))
    }

    func start(_ project: Project) async {
        await start([project.id], label: String(localized: "Starting “\(project.name)” …"))
    }

    func stop(_ project: Project) async {
        await stop([project.id], label: String(localized: "Stopping “\(project.name)” …"))
    }

    /// Startet nur die angegebenen Projekte. Laufen die Server noch nicht, bleiben alle anderen Projekte aus.
    private func start(_ ids: [Project.ID], label: String) async {
        let ids = Set(ids)
        if isRunning {
            stoppedProjects.subtract(ids)
            await perform(label) { try await applyRuntime() }
        } else {
            stoppedProjects = Set(projects.map(\.id)).subtracting(ids)
            await perform(label) { try await startServers() }
            if !isRunning { stoppedProjects = [] }
        }
    }

    /// Beendet die angegebenen Projekte. Läuft danach kein Projekt mehr, werden alle Server gestoppt.
    private func stop(_ ids: [Project.ID], label: String) async {
        guard isRunning else { return }
        stoppedProjects.formUnion(ids)
        if projects.contains(where: isServed) {
            await perform(label) { try await applyRuntime() }
        } else {
            await stopAll()
        }
    }

    /// Caddy-Konfiguration und PHP-Pools an die ausgelieferten Projekte anpassen (Server laufen).
    private func applyRuntime() async throws {
        try writeCaddyfile()
        try startPHPPools()
        await stopUnusedPHPPools()
        try await syncApache()
        try await CaddyService.reload()
        updateBonjour()
    }

    func stopAllSync() {
        bonjour.stopSync()
        processes.stopAllSync()
    }

    func ensurePortFree(_ port: Int, service: String) async throws {
        var state = Shell.portState(port)
        if state == .inUse {
            // Nach dem Beenden kann der Port kurz noch belegt sein (alter Prozess, TIME_WAIT).
            let previousBusy = busy
            busy = String(localized: "Waiting for port \(String(port)) …")
            defer { busy = previousBusy }
            var waited = 0.0
            while state == .inUse && waited < 8 {
                // Nach ca. 2 s: lauscht niemand mehr, sind es nur Reste in TIME_WAIT -> frei.
                if waited >= 2, !Shell.isListening(port) { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                waited += 0.5
                state = Shell.portState(port)
            }
            if state == .inUse && !Shell.isListening(port) { return }
        }
        switch state {
        case .free: return
        case .denied:
            throw HafenError(String(localized: "\(service): No permission to open port \(String(port))."))
        case .inUse:
            let owner = await Shell.portOwner(port)
            if let owner {
                throw HafenError(String(localized: "\(service): Port \(String(port)) is already in use (by \(owner)). Please quit the other program."))
            }
            throw HafenError(String(localized: "\(service): Port \(String(port)) is already in use – possibly by MAMP or another server. Please quit the other program."))
        }
    }

    /// Startet den Datenbank-Server (falls nötig) und liefert ihn zurück.
    @discardableResult
    func startDatabase() async throws -> DatabaseServer {
        guard let db = database else {
            throw HafenError(String(localized: "No database server installed (MariaDB or MySQL 8.4, see Setup)."))
        }
        if processes.isRunning(MySQLService.processName) { return db }
        if !db.isInitialized {
            busy = String(localized: "Initializing \(db.displayName) …")
            try await db.initialize()
        }
        try await ensurePortFree(settings.mysqlPort, service: db.displayName)
        try processes.start(MySQLService.processName, executable: db.server,
                            arguments: db.serverArguments(port: settings.mysqlPort))
        guard await db.waitUntilReady() else {
            throw HafenError(String(localized: "\(db.displayName) is not responding. See the “database” log for details."))
        }
        return db
    }

    /// Adminer-Site, sofern Adminer und eine passende PHP-Version installiert sind.
    var adminerSite: AdminerSite? {
        guard adminerInstalled, let php = AdminerService.phpVersion(from: phpInstalled) else { return nil }
        return AdminerSite(port: settings.adminerPort, phpVersion: php)
    }

    func writeCaddyfile() throws {
        let served = projects.filter { $0.enabled && !stoppedProjects.contains($0.id) }
        var rewrites: [Project.ID: RewriteRules] = [:]
        for p in served where p.backend == .caddy { rewrites[p.id] = WordPressSite.rules(for: p) }
        try CaddyService.write(projects: served, phpInstalled: phpInstalled, adminer: adminerSite, rewrites: rewrites,
                               apacheInstalled: apacheInstalled, lanAccess: settings.lanAccess)
        if apacheInstalled {
            try ApacheService.write(projects: served.filter { $0.backend == .apache }, phpInstalled: phpInstalled)
        }
    }

    /// Braucht ein ausgeliefertes Projekt den Apache?
    private var needsApache: Bool {
        apacheInstalled && projects.contains { $0.backend == .apache && $0.enabled && !stoppedProjects.contains($0.id) }
    }

    /// Apache an die ausgelieferten Projekte anpassen: starten, neu laden oder beenden.
    /// Erwartet eine frisch geschriebene Konfiguration (`writeCaddyfile()`).
    func syncApache() async throws {
        let running = processes.isRunning(ApacheService.processName)
        guard needsApache else {
            if running { await processes.stop(ApacheService.processName) }
            return
        }
        try await ApacheService.configTest()
        if running {
            try await ApacheService.reload()
        } else {
            try await ensurePortFree(ApacheService.port, service: "Apache")
            try processes.start(ApacheService.processName, executable: ApacheService.binary,
                                arguments: ApacheService.runArguments)
        }
    }

    /// PHP-Versionen, die laufen müssen: aktive Projekte + Adminer.
    private var neededPHPVersions: Set<String> {
        var needed = Set(projects.filter { $0.enabled && !stoppedProjects.contains($0.id) }.map(\.phpVersion))
        if let site = adminerSite { needed.insert(site.phpVersion) }
        return needed
    }

    /// Startet genau die PHP-FPM-Instanzen, die benötigt werden.
    func startPHPPools() throws {
        let needed = neededPHPVersions.filter { phpInstalled[$0] != nil }
        for version in needed {
            let name = PHPService.processName(version)
            if processes.isRunning(name) { continue }
            if Shell.portState(PHPService.port(for: version)) == .inUse {
                throw HafenError(String(localized: "PHP \(version): Port \(String(PHPService.port(for: version))) is already in use."))
            }
            let conf = try PHPService.writeConfig(version: version, mailpit: mailpitActive)
            let xdebug = xdebugInstalled.contains(version) && settings.xdebugVersions.contains(version)
            try processes.start(name, executable: phpInstalled[version]!,
                                arguments: PHPService.fpmArguments(config: conf, xdebug: xdebug))
        }
    }

    /// Startet eine laufende PHP-Version neu (z. B. nach Änderung von Xdebug oder Mailpit).
    func restartPHPPool(_ version: String) async throws {
        let name = PHPService.processName(version)
        guard processes.isRunning(name) else { return }
        await processes.stop(name)
        try startPHPPools()
    }

    func restartAllPHPPools() async throws {
        for name in processes.running where name.hasPrefix("php-") { await processes.stop(name) }
        if isRunning { try startPHPPools() }
    }

    func startMailpit() throws {
        try processes.start(MailpitService.processName, executable: MailpitService.binary,
                            arguments: MailpitService.runArguments)
    }

    func stopUnusedPHPPools() async {
        let needed = neededPHPVersions
        for name in processes.running where name.hasPrefix("php-") {
            if !needed.contains(String(name.dropFirst(4))) { await processes.stop(name) }
        }
    }

    private func syncHosts() async throws {
        let domains = projects.filter(\.enabled).flatMap(\.servedDomains)
        try await HostsService.update(domains: domains)
    }

    /// Nach Änderungen: Dateien schreiben, hosts aktualisieren, laufende Server anpassen.
    func apply() async throws {
        await refreshMultisiteDomains()
        try ProjectStore.save(projects)
        writeProjectConfigs()
        try writeCaddyfile()
        try await syncHosts()
        if isRunning {
            try startPHPPools()
            await stopUnusedPHPPools()
            try await syncApache()
            try await CaddyService.reload()
        }
        updateBonjour()
    }
}
