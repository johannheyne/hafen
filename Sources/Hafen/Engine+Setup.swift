import Foundation
import AppKit

extension Engine {
    // MARK: Xdebug & Mailpit

    func isXdebugEnabled(_ version: String) -> Bool { settings.xdebugVersions.contains(version) }

    /// Schaltet Xdebug für eine PHP-Version ein oder aus (laufende Version wird neu gestartet).
    func setXdebug(_ version: String, enabled: Bool) async {
        if enabled { settings.xdebugVersions.insert(version) } else { settings.xdebugVersions.remove(version) }
        saveSettings()
        await perform(String(localized: "Restarting PHP \(version) …")) { try await restartPHPPool(version) }
    }

    func installXdebug(_ version: String) async {
        await performSetupTask(String(localized: "Installing Xdebug for PHP \(version) …"), action: .installXdebug(version)) {
            guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
            try await Brew.tap(PHPService.extensionsTap, onOutput: { [weak self] in self?.log($0) })
            try await Brew.install(PHPService.xdebugFormula(for: version), onOutput: { [weak self] in self?.log($0) })
            log(String(localized: "\n✓ Xdebug for PHP \(version) installed\n\n"))
            await refreshEnvironment()
            try await restartPHPPool(version)
        }
    }

    func installMailpit() async {
        await performSetupTask(String(localized: "Installing Mailpit …"), action: .installMailpit) {
            guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
            try await Brew.install(MailpitService.formula, onOutput: { [weak self] in self?.log($0) })
            log(String(localized: "\n✓ Mailpit installed\n\n"))
            await refreshEnvironment()
            if isRunning && mailpitActive {
                for port in [MailpitService.webPort, MailpitService.smtpPort] { try await ensurePortFree(port, service: "Mailpit") }
                try startMailpit()
                // sendmail_path in der PHP-Konfiguration setzen.
                try await restartAllPHPPools()
            }
        }
    }

    /// Mailpit läuft mit, wenn es installiert und in den Einstellungen nicht ausgeschaltet ist.
    var mailpitActive: Bool { mailpitInstalled && settings.mailpitEnabled }

    /// Schaltet Mailpit ein oder aus: startet bzw. beendet es (falls die Server laufen) und
    /// startet PHP neu, damit mail() wieder an Mailpit bzw. an das System-sendmail geht.
    func setMailpitEnabled(_ enabled: Bool) async {
        settings.mailpitEnabled = enabled
        saveSettings()
        guard isRunning else { return }
        await perform(enabled ? String(localized: "Starting Mailpit …") : String(localized: "Stopping Mailpit …")) {
            if enabled {
                if mailpitInstalled && !processes.isRunning(MailpitService.processName) {
                    for port in [MailpitService.webPort, MailpitService.smtpPort] { try await ensurePortFree(port, service: "Mailpit") }
                    try startMailpit()
                }
            } else {
                await processes.stop(MailpitService.processName)
            }
            try await restartAllPHPPools()
        }
    }

    /// Netzwerkzugriff ein-/ausschalten; laufende Server übernehmen die Caddy-Konfiguration sofort.
    func setLANAccess(_ enabled: Bool) async {
        settings.lanAccess = enabled
        // Beim Einschalten das aktuelle Netz merken; beim Ausschalten vergessen.
        settings.lanAccessNetwork = enabled ? await NetworkIdentity.current() : nil
        if enabled { lanAccessNotice = nil }
        saveSettings()
        if enabled { await perform(String(localized: "Checking firewall …")) { await ensureCaddyFirewallAllowed(userInitiated: true) } }
        else { firewallBlocksCaddy = false }
        // .local-Domains im Netzwerk an- bzw. abmelden (nur bei laufenden Servern).
        updateBonjour()
        guard isRunning else { return }
        await perform(String(localized: "Applying network access …")) {
            try writeCaddyfile()
            try await CaddyService.reload()
        }
    }

    /// Reaktion auf eine neu ermittelte Netzwerk-Kennung: bei einem anderen Netz den LAN-Zugriff abschalten.
    func networkChanged(to current: String?) async {
        switch NetworkIdentity.decide(lanAccess: settings.lanAccess, stored: settings.lanAccessNetwork, current: current) {
        case .keep:
            break
        case .adopt(let id):
            settings.lanAccessNetwork = id
            saveSettings()
        case .disable:
            // Läuft gerade eine andere Aktion, später erneut versuchen (nächste Pfadänderung bzw. Wiederholung).
            if busy != nil { try? await Task.sleep(nanoseconds: 3_000_000_000); return await networkChanged(to: current) }
            log(String(localized: "Network access turned off: this Mac joined a different network.\n"))
            await setLANAccess(false)
            lanAccessNotice = String(localized: "Network access was turned off because this Mac joined a different network.")
        }
    }

    func openMailpit() {
        NSWorkspace.shared.open(MailpitService.webURL)
    }

    // MARK: Einrichtung

    /// Installiert Homebrew über das offizielle Skript (inkl. Xcode Command Line Tools, falls nötig).
    func installHomebrew(password: String) async {
        await performSetupTask(String(localized: "Installing Homebrew (incl. Command Line Tools, approx. 5–15 min.) …"),
                               action: .installHomebrew) {
            try await Brew.installHomebrew(password: password, onOutput: { [weak self] in self?.log($0) })
            log(String(localized: "\n✓ Homebrew installed (\(Brew.prefix))\n\n"))
        }
        await refreshEnvironment()
    }

    func install(formula: String) async {
        await performSetupTask(String(localized: "Installing \(formula) …"), action: .installFormula(formula)) {
            guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
            try await Brew.install(formula, onOutput: { [weak self] in self?.log($0) })
            log(String(localized: "\n✓ \(formula) installed\n\n"))
        }
        await refreshEnvironment()
    }

    func installMySQL() async {
        await performSetupTask(String(localized: "Installing MySQL …"), action: .installMySQL) {
            try await MySQLDistribution.current.install { [weak self] in self?.busy = $0 }
            log(String(localized: "✓ MySQL \(MySQLDistribution.current.version) installed (\(MySQLDistribution.current.installDir.path))\n\n"))
        }
        await refreshEnvironment()
    }

    func installPHP(_ version: String) async {
        let label = PHPService.compilesFromSource
            ? String(localized: "Installing PHP \(version) … (compiling, approx. 20–40 min.)")
            : String(localized: "Installing PHP \(version) …")
        await performSetupTask(label, action: .installPHP(version)) {
            guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
            try await Brew.tap("shivammathur/php", onOutput: { [weak self] in self?.log($0) })
            let formula = PHPService.formula(for: version)
            if formula == "shivammathur/php/php", try await upgradeCorePHPInstead(version) {
                log(String(localized: "\n✓ PHP \(version) installed\n\n"))
                return
            }
            try await Brew.install(formula, onOutput: { [weak self] in self?.log($0) })
            log(String(localized: "\n✓ PHP \(version) installed\n\n"))
        }
        await refreshEnvironment()
        if isRunning { try? writeCaddyfile() }
    }

    /// Ist `php` bereits aus einem anderen Tap (z. B. homebrew/core) installiert, kollidiert es mit
    /// `shivammathur/php/php`. Liefert dieser Tap genau die gewünschte Version, wird stattdessen `brew upgrade php`
    /// ausgeführt (Rückgabe true). Ist `php` nicht aus einem fremden Tap installiert, passiert nichts (false);
    /// in allen anderen Fällen wird ein Fehler geworfen.
    private func upgradeCorePHPInstead(_ version: String) async throws -> Bool {
        guard Brew.installedVersion("php") != nil,
              let tap = Brew.installedTap("php"), tap != "shivammathur/php" else { return false }
        let stable = await Brew.stableVersion("\(tap)/php")
        let stableMM = stable?.split(separator: ".").prefix(2).joined(separator: ".")
        guard stableMM == version else {
            throw HafenError(String(localized: "The formula php is installed from the tap \(tap) and conflicts with shivammathur/php/php, so PHP \(version) can’t be installed next to it. Uninstalling it (brew uninstall php) would be required – packages that depend on it, such as composer, may need to be uninstalled first."))
        }
        // `brew upgrade php` ersetzt die Version, die `php` derzeit liefert.
        let oldVersion = phpInstalled.first { PHPService.installedFormula(fpm: $0.value) == "php" }?.key
        if let old = oldVersion, old != version {
            let providedElsewhere = Brew.installedVersion("php@\(old)") != nil
            let users = projects(usingPHP: old)
            if !providedElsewhere, !users.isEmpty {
                throw HafenError(String(localized: "PHP \(old) (formula php from \(tap)) would be replaced by PHP \(version) and is still used by: \(users.map(\.name).joined(separator: ", ")). Please assign a different PHP version to these projects first, or install php@\(old)."))
            }
        }
        log(String(localized: "php is installed from \(tap), which also provides PHP \(version) – upgrading it instead of installing from shivammathur/php.\n"))
        try await Brew.upgrade("php", onOutput: { [weak self] in self?.log($0) })
        return true
    }

    /// Projekte, die eine PHP-Version verwenden (verhindern die Deinstallation).
    func projects(usingPHP version: String) -> [Project] {
        projects.filter { $0.phpVersion == version }
    }

    /// Deinstalliert eine PHP-Version (brew uninstall) und entfernt ihre Hafen-Konfiguration.
    func uninstallPHP(_ version: String) async {
        await performSetupTask(String(localized: "Uninstalling PHP \(version) …"), action: .uninstallPHP(version)) {
            let users = projects(usingPHP: version)
            guard users.isEmpty else {
                throw HafenError(String(localized: "PHP \(version) is still used by: \(users.map(\.name).joined(separator: ", ")). Please assign a different PHP version to these projects first."))
            }
            // Fehlt die php-fpm-Binary schon (z. B. abgebrochene Deinstallation), wird die Tap-Formel geprüft;
            // brewUninstall überspringt sie, wenn sie nicht mehr installiert ist.
            let formula = phpInstalled[version].flatMap { PHPService.installedFormula(fpm: $0) }
                ?? PHPService.formula(for: version)
            let name = PHPService.processName(version)
            if processes.isRunning(name) { await processes.stop(name) }
            try await brewUninstall(formula, requiredMessage: String(localized: "PHP \(version) is required by other Homebrew packages (e.g. composer) – see the output for details."))
            try? FileManager.default.removeItem(at: Paths.php.appendingPathComponent(version, isDirectory: true))
            log(String(localized: "\n✓ PHP \(version) uninstalled\n\n"))
            await refreshEnvironment()
            // Adminer läuft evtl. jetzt mit einer anderen PHP-Version.
            if isRunning {
                try startPHPPools()
                await stopUnusedPHPPools()
                try writeCaddyfile()
                try await CaddyService.reload()
            }
        }
        await refreshEnvironment()
    }

    // MARK: Deinstallieren (Apache, Mailpit, Adminer, Datenbank)

    /// `brew uninstall` mit Protokoll; `requiredMessage` wird gezeigt, wenn andere Pakete die Formel brauchen.
    /// Ist die Formel nicht (mehr) installiert, wird nichts getan (z. B. Reparatur einer abgebrochenen Deinstallation).
    private func brewUninstall(_ formula: String, requiredMessage: String) async throws {
        guard await Brew.isFormulaInstalled(formula) else {
            log(String(localized: "\(formula) is not installed (already removed).\n"))
            return
        }
        log("$ brew uninstall \(formula)\n")
        var r = await Shell.run(Brew.brew, ["uninstall", formula], onOutput: { [weak self] in self?.log($0) })
        // Nur Build-Abhängigkeit (z. B. httpd für die PHP-Formeln, die als Bottle installiert sind und
        // httpd zur Laufzeit nicht brauchen): Homebrew verweigert trotzdem, daher ohne Abhängigkeitsprüfung erneut.
        if !r.ok, r.output.contains("required to build"), !r.output.contains("required by") {
            log("$ brew uninstall --ignore-dependencies \(formula)\n")
            r = await Shell.run(Brew.brew, ["uninstall", "--ignore-dependencies", formula], onOutput: { [weak self] in self?.log($0) })
        }
        guard r.ok else {
            throw HafenError(r.output.contains("required by")
                ? requiredMessage
                : String(localized: "brew uninstall \(formula) failed (code \(r.status))."))
        }
    }

    /// Projekte, die Apache als Server verwenden (auch deaktivierte oder beendete).
    var projectsUsingApache: [Project] {
        projects.filter { $0.backend == .apache }
    }

    func uninstallApache() async {
        await performSetupTask(String(localized: "Uninstalling Apache …"), action: .uninstallApache) {
            let users = projectsUsingApache
            guard users.isEmpty else {
                throw HafenError(String(localized: "Apache is still used by: \(users.map(\.name).joined(separator: ", ")). Please switch these projects to Caddy first."))
            }
            if processes.isRunning(ApacheService.processName) { await processes.stop(ApacheService.processName) }
            try await brewUninstall("httpd", requiredMessage: String(localized: "Apache is required by other Homebrew packages – see the output for details."))
            try? FileManager.default.removeItem(at: Paths.apacheConfig)
            log(String(localized: "\n✓ Apache uninstalled\n\n"))
            await refreshEnvironment()
            if isRunning {
                try writeCaddyfile()
                try await CaddyService.reload()
            }
        }
        await refreshEnvironment()
    }

    func uninstallMailpit() async {
        await performSetupTask(String(localized: "Uninstalling Mailpit …"), action: .uninstallMailpit) {
            if processes.isRunning(MailpitService.processName) { await processes.stop(MailpitService.processName) }
            try await brewUninstall(MailpitService.formula, requiredMessage: String(localized: "Mailpit is required by other Homebrew packages – see the output for details."))
            log(String(localized: "\n✓ Mailpit uninstalled\n\n"))
            await refreshEnvironment()
            // sendmail_path zeigt nicht mehr auf Mailpit.
            if isRunning { try await restartAllPHPPools() }
        }
        await refreshEnvironment()
    }

    func uninstallAdminer() async {
        await performSetupTask(String(localized: "Uninstalling Adminer …"), action: .uninstallAdminer) {
            if FileManager.default.fileExists(atPath: AdminerService.base.path) {
                log("$ rm -r \(AdminerService.base.path)\n")
                try FileManager.default.removeItem(at: AdminerService.base)
            }
            log(String(localized: "\n✓ Adminer uninstalled\n\n"))
            await refreshEnvironment()
            if isRunning {
                try writeCaddyfile()
                await stopUnusedPHPPools()
                try await CaddyService.reload()
            }
        }
        await refreshEnvironment()
    }

    /// Projekte mit Datenbank, die den Datenbank-Server verwenden. Die Datenbanken liegen im aktiven Server;
    /// der andere (inaktive) Server kann jederzeit entfernt werden.
    func projects(usingDatabase server: DatabaseServer) -> [Project] {
        server == database ? projects.filter { $0.database != nil } : []
    }

    func uninstallDatabase(_ server: DatabaseServer) async {
        await performSetupTask(String(localized: "Uninstalling \(server.displayName) …"),
                               action: .uninstallDatabase(server.flavor.rawValue)) {
            let users = projects(usingDatabase: server)
            guard users.isEmpty else {
                throw HafenError(String(localized: "\(server.displayName) is still used by: \(users.map(\.name).joined(separator: ", ")). Please remove the databases from these projects first."))
            }
            let name = server.displayName
            let wasRunning = server == database && processes.isRunning(MySQLService.processName)
            if wasRunning { await processes.stop(MySQLService.processName) }
            switch server.flavor {
            case .mysql:
                log("$ rm -r \(MySQLDistribution.root.path)/*\n")
                try MySQLDistribution.removeAll()
            case .mariadb:
                try await brewUninstall("mariadb", requiredMessage: String(localized: "MariaDB is required by other Homebrew packages – see the output for details."))
            }
            log(String(localized: "\n✓ \(name) uninstalled (data folder kept: \(server.dataDir.path))\n\n"))
            await refreshEnvironment()
            // Läuft jetzt ein anderer Datenbank-Server als aktiver, wird er wie beim normalen Start hochgefahren.
            if wasRunning, let next = database {
                log(String(localized: "Starting \(next.displayName) …\n"))
                try await startDatabase()
            }
        }
        await refreshEnvironment()
    }

    func installAdminer() async {
        await performSetupTask(String(localized: "Installing Adminer …"), action: .installAdminer) {
            try await AdminerService.install { [weak self] in self?.busy = $0 }
            log(String(localized: "✓ Adminer \(AdminerService.installedVersion ?? "") installed (\(AdminerService.webRoot.path))\n\n"))
            await refreshEnvironment()
            if isRunning {
                try await ensurePortFree(settings.adminerPort, service: "Adminer")
                try startPHPPools()
                try writeCaddyfile()
                try await CaddyService.reload()
            }
        }
        await refreshEnvironment()
    }

    func trustCertificate() async {
        await perform(String(localized: "Installing certificate …")) {
            try await CaddyService.trust()
        }
        certTrusted = await CaddyService.isTrusted()
    }

    func saveSettings() {
        do { try ProjectStore.save(settings) } catch { errorMessage = error.localizedDescription }
    }

    /// Info-Buttons der Hilfe ein-/ausschalten (gespeichert in den Einstellungen).
    func setShowHelpButtons(_ show: Bool) {
        guard settings.showHelpButtons != show else { return }
        settings.showHelpButtons = show
        saveSettings()
    }

    // MARK: Helfer für die UI

    /// Öffnet Adminer – mit Projekt-Zugang oder (nil) als root.
    func openDatabase(_ project: Project?) {
        do {
            guard adminerSite != nil else {
                throw HafenError(adminerInstalled
                    ? String(localized: "Adminer requires PHP \(AdminerService.minimumPHP) or newer (see Setup).")
                    : String(localized: "Adminer is not installed (see Setup)."))
            }
            guard isRunning else { throw HafenError(String(localized: "The servers are stopped – please click “Start” first.")) }
            try AdminerService.writeCredentials(projects: projects)
            let profile = project.map { $0.id.uuidString } ?? AdminerService.rootProfile
            NSWorkspace.shared.open(AdminerService.url(profile: profile, port: settings.adminerPort))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func open(_ project: Project) {
        if let url = project.primaryURL { NSWorkspace.shared.open(url) }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}
