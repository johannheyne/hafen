import Foundation
import Combine
import AppKit

/// Zentrale Steuerung: Projekte, Konfigurationen und Server-Prozesse.
@MainActor
final class Engine: ObservableObject {
    @Published var projects: [Project] = []
    @Published var settings: AppSettings
    @Published private(set) var phpInstalled: [String: String] = [:]
    /// Vollständige Versionsnummern (Major.Minor → z. B. "8.4.13"): installierte bzw. im Tap verfügbare.
    @Published private(set) var phpFullVersions: [String: String] = [:]
    @Published private(set) var caddyInstalled = false
    /// Wird nach dem ersten Umgebungs-Scan wahr; vorher sind die Installationsangaben noch nicht belastbar.
    @Published private(set) var environmentScanned = false
    @Published private(set) var database: DatabaseServer?
    @Published var certTrusted = false
    /// Firewall an, Netzwerkzugriff an, Caddy nicht freigegeben (Hinweis in der Einrichtung).
    @Published var firewallBlocksCaddy = false
    /// Hinweis, dass der LAN-Zugriff wegen eines Netzwerkwechsels automatisch abgeschaltet wurde.
    @Published var lanAccessNotice: String?
    /// Caddy-Pfad, für den der Nutzer den Passwortdialog abgebrochen hat (nicht bei jedem Start erneut fragen).
    var firewallDeclinedPath: String?
    @Published private(set) var adminerInstalled = false
    @Published private(set) var mailpitInstalled = false
    /// Apache (Homebrew `httpd`), optional: läuft hinter Caddy für Projekte mit `backend == .apache`.
    @Published private(set) var apacheInstalled = false
    /// PHP-Versionen (Major.Minor), für die Xdebug installiert ist.
    @Published private(set) var xdebugInstalled: Set<String> = []
    @Published var busy: String?
    @Published var errorMessage: String?
    @Published var setupLog = ""
    /// Laufende Installation, Deinstallation oder Aktualisierung: wird in der Einrichtung als Fortschrittsfenster gezeigt.
    @Published var setupTask: SetupTask?
    /// Mehrere Schritte nacheinander (z. B. „Alle aktualisieren“): Fortschrittsfenster bleibt zwischen den Schritten offen.
    var setupTaskBatch = false
    /// „Nach Abschluss beenden“ gewählt: Hafen beendet sich, sobald der laufende Vorgang (bzw. Batch) erfolgreich endet.
    @Published var quitAfterSetupTask = false
    /// Hafen wird gerade beendet und bricht dabei den laufenden Vorgang ab (Markierungsdatei bleibt dann stehen).
    var quitting = false
    /// Beim letzten Beenden abgebrochener Vorgang (aus `interrupted-task.json`) – kann in der Einrichtung repariert werden.
    @Published var interruptedTask: SetupAction?
    /// Installierbare PHP-Versionen (aus dem Homebrew-Tap gelesen).
    @Published private(set) var installablePHP: [String] = PHPService.fallbackVersions
    /// Gefundene Updates (überdauern App-Neustarts über `updates.json`).
    @Published var updates: [ComponentUpdate] = []
    @Published var lastUpdateCheck: Date?
    /// Zeitpunkt, zu dem der Nutzer die Uhrzeit der täglichen Prüfung zuletzt geändert hat (nur zur Laufzeit):
    /// ein Termin, der davor lag, löst keine Prüfung mehr aus.
    var updateScheduleChangedAt: Date?
    /// Zeitpunkt der letzten fehlgeschlagenen automatischen Prüfung (nur zur Laufzeit; Wiederholung frühestens nach 1 h).
    var lastFailedUpdateCheck: Date?
    @Published var checkingUpdates = false
    /// Datenbanken auf dem Server ohne zugehöriges Projekt (wird bei Bedarf geladen).
    @Published var orphanDatabases: [OrphanDatabase] = []
    @Published var orphanError: String?
    @Published var loadingOrphans = false
    /// Projekte, die bei laufenden Servern einzeln (per Ordner) beendet wurden. Nur zur Laufzeit.
    @Published var stoppedProjects: Set<Project.ID> = []
    /// Ergebnis des letzten Lesens der Multisite-Domains (pro Projekt).
    @Published var multisiteStatus: [Project.ID: MultisiteStatus] = [:]

    let processes = ProcessManager()
    /// Auswahl und Suche im Hilfefenster (Info-Buttons springen hierüber zu ihrem Thema).
    let help = HelpNavigator()
    /// Kündigt `.local`-Domains bei LAN-Zugriff per Bonjour im Netzwerk an.
    let bonjour = BonjourService()
    private let networkMonitor = NetworkMonitor()
    private var cancellables: Set<AnyCancellable> = []
    /// Laufender Umgebungs-Scan – nachfolgende Scans warten darauf (keine veralteten Ergebnisse).
    private var refreshTask: Task<Void, Never>?

    var isRunning: Bool { processes.isRunning(CaddyService.processName) }
    var sortedPHPVersions: [String] { PHPService.sortVersions(phpInstalled.keys) }
    var setupComplete: Bool { Brew.isInstalled && caddyInstalled && database != nil && !phpInstalled.isEmpty }

    init() {
        Paths.ensure()
        let loaded = ProjectStore.loadProjects()
        projects = loaded.projects
        errorMessage = loaded.problem
        settings = ProjectStore.loadSettings()
        processes.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // Sicherheitsnetz für die Bonjour-Ankündigung: Zustandsänderungen ohne expliziten Aufruf (z. B. Absturz
        // von Caddy) nachziehen. `receive(on:)` wartet, bis die Änderung tatsächlich geschrieben ist.
        objectWillChange
            .receive(on: DispatchQueue.main)
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.updateBonjour() }
            .store(in: &cancellables)
        processes.killStale()
        interruptedTask = SetupAction.loadMarker()
        // Reste abgebrochener Downloads bzw. Entpackvorgänge entfernen.
        MySQLDistribution.cleanupLeftovers()
        AdminerService.cleanupLeftovers()
        if let cache = UpdateService.loadCache() {
            updates = cache.updates
            lastUpdateCheck = cache.checkedAt
        }
        // Logs beim Start und danach stündlich auf das Größenlimit prüfen.
        Task.detached { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let limit = await self.settings.logLimitMB
                LogTrimmer.trimAll(limitMB: limit)
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
        // Netzwerkwechsel überwachen (auch bei gestoppten Servern).
        networkMonitor.start { [weak self] id in
            guard let self else { return }
            Task { await self.networkChanged(to: id) }
        }
        Task { [weak self] in
            await self?.refreshEnvironment()
            if let self, self.settings.autoStartServers && self.setupComplete { await self.startAll(automatic: true) }
            // Tägliche Prüfung zur eingestellten Uhrzeit; verpasste Termine werden nachgeholt.
            // Die Engine wird in jedem Durchlauf neu bezogen und nicht über den Schlaf hinweg gehalten.
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.runScheduledUpdateCheckIfDue()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    // MARK: Umgebung

    /// Prüft installierte Komponenten. Der Scan (u. a. `php-fpm -v` je Version) läuft im Hintergrund,
    /// damit die Oberfläche nicht einfriert; gleichzeitige Aufrufe werden nacheinander ausgeführt.
    func refreshEnvironment() async {
        let previous = refreshTask
        let task = Task {
            await previous?.value
            await scanEnvironment()
        }
        refreshTask = task
        await task.value
    }

    private func scanEnvironment() async {
        let (php, caddy, db, adminer, mailpit, apache) = await Task.detached(priority: .userInitiated) {
            (PHPService.scan(), CaddyService.isInstalled, MySQLService.current, AdminerService.isInstalled,
             MailpitService.isInstalled, ApacheService.isInstalled)
        }.value
        phpInstalled = php.installed.mapValues(\.fpm)
        phpFullVersions = php.fullVersions
        installablePHP = php.installable
        caddyInstalled = caddy
        database = db
        adminerInstalled = adminer
        mailpitInstalled = mailpit
        apacheInstalled = apache
        environmentScanned = true
        xdebugInstalled = Set(php.installed.filter(\.value.xdebug).keys)
        updates = updates.filter(\.isStillPending)
        Task { certTrusted = await CaddyService.isTrusted() }
    }

    /// Vollständige PHP-Version für die Anzeige ("8.4" → "8.4.13"), sonst Major.Minor.
    func phpDisplayVersion(_ version: String) -> String { phpFullVersions[version] ?? version }

    func update(for id: String) -> ComponentUpdate? { updates.first { $0.id == id } }

    func perform(_ label: String, _ work: () async throws -> Void) async {
        busy = label
        defer { busy = nil }
        do { try await work() } catch { errorMessage = error.localizedDescription }
    }

    /// Wie `perform`, zeigt aber das Fortschrittsfenster mit der Ausgabe. Bei Erfolg schließt es sich von selbst,
    /// ein Fehler bleibt darin stehen, bis er bestätigt wird.
    /// `action` wird während des Vorgangs als Markierung gespeichert: Wird Hafen dabei beendet, kann der Vorgang
    /// beim nächsten Start repariert werden.
    func performSetupTask(_ label: String, action: SetupAction, _ work: () async throws -> Void) async {
        setupTask = SetupTask(title: label, logOffset: setupTask?.logOffset ?? setupLog.utf8.count)
        busy = label
        defer { busy = nil }
        SetupAction.saveMarker(action)
        do {
            try await work()
            finishMarker(action, succeeded: true)
            if !setupTaskBatch {
                setupTask = nil
                quitIfRequested()
            }
        } catch {
            finishMarker(action, succeeded: false)
            setupTask?.error = error.localizedDescription
            quitAfterSetupTask = false
        }
    }

    /// Ende eines Batches (mehrere `performSetupTask` mit `setupTaskBatch`): schließt das Fortschrittsfenster,
    /// falls kein Fehler aufgetreten ist, und beendet Hafen, wenn das gewünscht war.
    func finishSetupTaskBatch() {
        setupTaskBatch = false
        if setupTask?.error == nil {
            setupTask = nil
            quitIfRequested()
        } else {
            quitAfterSetupTask = false
        }
    }

    /// Markierung nach dem Vorgang: Beim Abbruch durch Beenden bleibt sie stehen. Sonst wird wieder die noch
    /// offene, ältere Unterbrechung gespeichert (falls vorhanden), damit sie auch nach einem Neustart sichtbar bleibt.
    private func finishMarker(_ action: SetupAction, succeeded: Bool) {
        guard !quitting else { return }
        if succeeded && interruptedTask == action { interruptedTask = nil }
        if let pending = interruptedTask { SetupAction.saveMarker(pending) } else { SetupAction.removeMarker() }
    }

    private func quitIfRequested() {
        guard quitAfterSetupTask, !quitting else { return }
        quitAfterSetupTask = false
        // Erst nach dem laufenden Aufruf beenden; setupTask ist nil, daher keine Rückfrage mehr.
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    func log(_ text: String) { setupLog += text }
}

/// Zustand des Fortschrittsfensters in der Einrichtung.
struct SetupTask: Equatable {
    var title: String
    /// Ab dieser Stelle (UTF-8) gehört `setupLog` zu dieser Aufgabe.
    var logOffset: Int
    var error: String?
}
