import SwiftUI

/// Aktionen des Hauptfensters, die in der Toolbar und auf der Übersichtsseite erscheinen.
/// Titel, Symbole, Hinweise und Freigabe stehen nur hier, damit beide Stellen identisch bleiben;
/// ausgeführt werden sie von `ContentView.perform(_:)`.
enum MainAction: Hashable {
    case newProject
    case importWordPress
    case databases
    case mail
    case logs
    case setup

    var title: LocalizedStringKey {
        switch self {
        case .newProject: return "New Project"
        case .importWordPress: return "Import WordPress"
        case .databases: return "Databases"
        case .mail: return "Mail"
        case .logs: return "Logs"
        case .setup: return "Setup"
        }
    }

    @MainActor
    func systemImage(_ engine: Engine) -> String {
        switch self {
        case .newProject: return "plus"
        case .importWordPress: return "square.and.arrow.down"
        case .databases: return "cylinder.split.1x2"
        case .mail: return "envelope"
        case .logs: return "doc.text.magnifyingglass"
        case .setup: return engine.updates.isEmpty ? "gearshape" : "gearshape.arrow.triangle.2.circlepath"
        }
    }

    /// Hervorhebung des Symbols (Einrichtung: orange, wenn Aktualisierungen anstehen).
    @MainActor
    func tint(_ engine: Engine) -> Color? {
        self == .setup && !engine.updates.isEmpty ? .orange : nil
    }

    /// Tooltip.
    @MainActor
    func help(_ engine: Engine) -> LocalizedStringKey {
        switch self {
        case .newProject: return "Create a new project"
        case .importWordPress: return "Import a WordPress backup (.wpress)"
        case .databases:
            return engine.adminerInstalled ? "Open all databases in Adminer (root)" : "Install Adminer in Setup"
        case .mail: return "Show captured emails in Mailpit"
        case .logs: return "Show logs"
        case .setup:
            return engine.updates.isEmpty ? "Install components & settings"
                                          : "\(engine.updates.count) update(s) available – open Setup"
        }
    }

    /// Ob die Aktion überhaupt angeboten wird (Mail nur mit aktivem Mailpit).
    @MainActor
    func isAvailable(_ engine: Engine) -> Bool {
        self == .mail ? engine.mailpitActive : true
    }

    @MainActor
    func isDisabled(_ engine: Engine) -> Bool {
        switch self {
        case .importWordPress: return engine.busy != nil
        case .databases: return !engine.isRunning || engine.adminerSite == nil
        case .mail: return !engine.processes.isRunning(MailpitService.processName)
        case .newProject, .logs, .setup: return false
        }
    }
}

/// Eintrag der Seitenleiste: die Übersicht oder ein Projekt.
enum SidebarItem: Hashable {
    case overview
    case project(Project.ID)

    /// Gemerkte Auswahl (UUID-String, leer = Übersicht) in eine gültige Projekt-ID zurückverwandeln.
    /// Existiert das Projekt nicht mehr, gibt es keine Auswahl (→ Übersicht).
    static func restoredSelection(_ stored: String, in projects: [Project]) -> Project.ID? {
        guard let id = UUID(uuidString: stored), projects.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// Auswahl zum Merken (leer = keine Auswahl).
    static func storedValue(_ selection: Project.ID?) -> String {
        selection?.uuidString ?? ""
    }
}

/// Version der App aus dem Bundle (fehlt bei `swift run` und in Tests).
enum AppInfo {
    static var version: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return value.flatMap { $0.isEmpty ? nil : $0 }
    }
}
