import Foundation

/// Ein Installations-, Deinstallations- oder Update-Vorgang, beschrieben so, dass er nach einem Abbruch
/// (Hafen wurde währenddessen beendet) wiederholt bzw. repariert werden kann.
enum SetupAction: Codable, Equatable {
    /// Homebrew-Formel über `install(formula:)` (caddy, httpd, mariadb).
    case installFormula(String)
    case installMailpit
    case installPHP(String)
    case installXdebug(String)
    case installMySQL
    case installAdminer
    case installHomebrew
    case uninstallPHP(String)
    case uninstallApache
    case uninstallMailpit
    case uninstallAdminer
    /// Rohwert von `DatabaseServer.Flavor` ("mysql" / "mariadb").
    case uninstallDatabase(String)
    /// `formula`: die Formel, die installiert bzw. aktualisiert wurde (bei Ersatzformeln die neue).
    case updateBrew(id: String, formula: String)
    case updateMySQL
    case updateAdminer

    /// Aktion zu einem Update aus der Update-Liste.
    init(_ update: ComponentUpdate) {
        switch update.kind {
        case .brew(let formula, let replacement): self = .updateBrew(id: update.id, formula: replacement ?? formula)
        case .mysql: self = .updateMySQL
        case .adminer: self = .updateAdminer
        }
    }

    /// Kurzer Titel für Sätze wie „… was interrupted“.
    var title: String {
        switch self {
        case .installFormula(let formula): return String(localized: "Installation of \(Self.name(ofFormula: formula))")
        case .installMailpit: return String(localized: "Installation of \("Mailpit")")
        case .installPHP(let v): return String(localized: "Installation of \("PHP \(v)")")
        case .installXdebug(let v): return String(localized: "Installation of \("Xdebug (PHP \(v))")")
        case .installMySQL: return String(localized: "Installation of \("MySQL")")
        case .installAdminer: return String(localized: "Installation of \("Adminer")")
        case .installHomebrew: return String(localized: "Installation of \("Homebrew")")
        case .uninstallPHP(let v): return String(localized: "Uninstallation of \("PHP \(v)")")
        case .uninstallApache: return String(localized: "Uninstallation of \("Apache")")
        case .uninstallMailpit: return String(localized: "Uninstallation of \("Mailpit")")
        case .uninstallAdminer: return String(localized: "Uninstallation of \("Adminer")")
        case .uninstallDatabase(let flavor):
            return String(localized: "Uninstallation of \(flavor == DatabaseServer.Flavor.mariadb.rawValue ? "MariaDB" : "MySQL")")
        case .updateBrew(let id, _): return String(localized: "Update of \(Self.name(ofUpdateID: id))")
        case .updateMySQL: return String(localized: "Update of \("MySQL")")
        case .updateAdminer: return String(localized: "Update of \("Adminer")")
        }
    }

    private static func name(ofFormula formula: String) -> String {
        switch formula {
        case "caddy": return "Caddy"
        case "httpd": return "Apache"
        case "mariadb": return "MariaDB"
        default: return formula
        }
    }

    /// Anzeigename zu einer Update-ID (wie in `UpdateService`).
    private static func name(ofUpdateID id: String) -> String {
        if id.hasPrefix("php@") { return "PHP \(id.dropFirst(4))" }
        if id.hasPrefix("xdebug@") { return "Xdebug (PHP \(id.dropFirst(7)))" }
        if id == MailpitService.formula { return "Mailpit" }
        return name(ofFormula: id)
    }

    // MARK: Markierungsdatei

    static var markerFile: URL { Paths.base.appendingPathComponent("interrupted-task.json") }

    /// Liest die Markierung; eine unlesbare Datei wird entfernt.
    static func loadMarker() -> SetupAction? {
        guard let data = try? Data(contentsOf: markerFile) else { return nil }
        guard let action = try? JSONDecoder().decode(SetupAction.self, from: data) else {
            removeMarker()
            return nil
        }
        return action
    }

    static func saveMarker(_ action: SetupAction) {
        guard let data = try? JSONEncoder().encode(action) else { return }
        try? data.write(to: markerFile, options: .atomic)
    }

    static func removeMarker() {
        try? FileManager.default.removeItem(at: markerFile)
    }
}

extension Engine {
    // MARK: Abgebrochene Vorgänge reparieren

    /// Verwirft die Meldung über einen abgebrochenen Vorgang.
    func dismissInterrupted() {
        interruptedTask = nil
        SetupAction.removeMarker()
    }

    /// Repariert den beim letzten Beenden abgebrochenen Vorgang (im Fortschrittsfenster).
    /// Homebrew selbst wird hier nicht behandelt – dafür öffnet die Einrichtung den Homebrew-Dialog.
    /// Bei Erfolg verschwindet die Markierung, bei einem Fehler bleibt sie (Reparatur kann wiederholt werden).
    func repairInterrupted() async {
        guard let action = interruptedTask, action != .installHomebrew else { return }
        setupTaskBatch = true
        await repair(action, label: String(localized: "Repairing: \(action.title) …"))
        let failed = setupTask?.error != nil
        if !quitting {
            interruptedTask = failed ? action : nil
            if failed { SetupAction.saveMarker(action) } else { SetupAction.removeMarker() }
        }
        finishSetupTaskBatch()
        if !failed, case .updateBrew = action { await checkForUpdates(silent: true) }
    }

    /// Einzelne Reparaturschritte; jeder läuft über `performSetupTask` (Markierung bleibt beim erneuten Beenden).
    private func repair(_ action: SetupAction, label: String) async {
        var failed: Bool { setupTask?.error != nil }
        switch action {
        case .installFormula(let formula):
            await reinstallIfInstalled(formula, label: label, action: action)
            if !failed { await install(formula: formula) }
        case .installMailpit:
            await reinstallIfInstalled(MailpitService.formula, label: label, action: action)
            if !failed { await installMailpit() }
        case .installPHP(let version):
            await reinstallIfInstalled(PHPService.formula(for: version), label: label, action: action)
            if !failed { await installPHP(version) }
        case .installXdebug(let version):
            await reinstallIfInstalled(PHPService.xdebugFormula(for: version), label: label, action: action)
            if !failed { await installXdebug(version) }
        case .updateBrew(let id, let formula):
            await performSetupTask(label, action: action) {
                guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
                if await Brew.isFormulaInstalled(formula) {
                    try await Brew.reinstall(formula, onOutput: { [weak self] in self?.log($0) })
                } else {
                    // Ersatzformel (z. B. php@8.5) war noch nicht installiert.
                    try await Brew.install(formula, onOutput: { [weak self] in self?.log($0) })
                }
                await refreshEnvironment()
                try await restartAfterBrewUpgrade(id: id)
                log(String(localized: "\n✓ \(action.title) repaired\n\n"))
            }
        case .installMySQL:
            MySQLDistribution.cleanupLeftovers()
            await installMySQL()
        case .installAdminer:
            AdminerService.cleanupLeftovers()
            await installAdminer()
        case .updateMySQL, .updateAdminer:
            // Die bisherige Version ist noch intakt; das Update bleibt in der Liste angeboten.
            await performSetupTask(label, action: action) {
                MySQLDistribution.cleanupLeftovers()
                AdminerService.cleanupLeftovers()
                log(String(localized: "Leftovers of the interrupted update removed – the previous version is still installed.\n\n"))
            }
            await refreshEnvironment()
        case .uninstallPHP(let version):
            await uninstallPHP(version)
        case .uninstallApache:
            await uninstallApache()
        case .uninstallMailpit:
            await uninstallMailpit()
        case .uninstallAdminer:
            await uninstallAdminer()
        case .uninstallDatabase(let raw):
            let server = DatabaseServer.Flavor(rawValue: raw) == .mariadb ? DatabaseServer.mariadb : .mysql
            await uninstallDatabase(server)
        case .installHomebrew:
            break
        }
    }

    /// `brew reinstall`, falls die Formel (teilweise) installiert ist; danach installiert die ursprüngliche
    /// Funktion erneut (`brew install` auf eine installierte Formel ist harmlos) und erledigt die Folgeschritte.
    private func reinstallIfInstalled(_ formula: String, label: String, action: SetupAction) async {
        await performSetupTask(label, action: action) {
            guard Brew.isInstalled else { throw HafenError(String(localized: "Homebrew is not installed – please install it first in Setup.")) }
            if await Brew.isFormulaInstalled(formula) {
                try await Brew.reinstall(formula, onOutput: { [weak self] in self?.log($0) })
            }
        }
    }
}
