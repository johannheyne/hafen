import Foundation

/// Freigabe von Caddy in der macOS-Anwendungsfirewall. Ohne Freigabe verwirft die Firewall eingehende
/// Verbindungen aus dem Netzwerk, sobald der Zugriff aus dem lokalen Netzwerk erlaubt ist.
///
/// Wichtig: Die Homebrew-Binary (Intel) ist gar nicht signiert. Einen solchen Eintrag zeigt `--listapps` zwar als
/// „Allow“, die Firewall verwirft die Verbindungen aber trotzdem (verifiziert: leere Antwort über die LAN-IP).
/// Caddy wird deshalb vor der Freigabe ad-hoc signiert (`codesign -s -`) und der Eintrag neu angelegt.
enum FirewallService {
    static let socketfilterfw = "/usr/libexec/ApplicationFirewall/socketfilterfw"

    /// Ein Eintrag aus `socketfilterfw --listapps`.
    struct Entry: Equatable {
        let path: String
        let allowsIncoming: Bool
    }

    /// Parst die Ausgabe von `--listapps`: Zeile „N : /pfad“, gefolgt von „(Allow incoming connections)“
    /// bzw. „(Block incoming connections)“. Unbekannte Zeilen werden ignoriert.
    static func parseListApps(_ output: String) -> [Entry] {
        var entries: [Entry] = []
        var pending: String?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("("), line.hasSuffix(")") {
                guard let path = pending else { continue }
                let state = line.dropFirst().dropLast().lowercased()
                if state.hasPrefix("allow") { entries.append(Entry(path: path, allowsIncoming: true)) }
                else if state.hasPrefix("block") { entries.append(Entry(path: path, allowsIncoming: false)) }
                pending = nil
            } else if let colon = line.firstIndex(of: ":"),
                      Int(line[..<colon].trimmingCharacters(in: .whitespaces)) != nil {
                let path = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                pending = path.hasPrefix("/") ? path : nil
            }
        }
        return entries
    }

    /// Ist der Pfad mit „Allow incoming connections“ gelistet?
    static func isAllowed(_ path: String, in entries: [Entry]) -> Bool {
        entries.contains { $0.path == path && $0.allowsIncoming }
    }

    /// Einträge alter Caddy-Versionen (anderer Cellar-Ordner), die sich entfernen lassen.
    static func staleCaddyPaths(in entries: [Entry], current: String) -> [String] {
        entries.map(\.path).filter { $0 != current && $0.contains("/Cellar/caddy/") && $0.hasSuffix("/bin/caddy") }
    }

    /// Admin-Befehl: alte Einträge entfernen, Caddy hinzufügen und freigeben (ein einziger Passwortdialog).
    /// `replacing`: auch den bestehenden Eintrag des Pfads entfernen (er hängt an der alten bzw. fehlenden Signatur).
    static func allowCommand(path: String, removing stale: [String] = [], replacing: Bool = false) -> String {
        let fw = Shell.quote(socketfilterfw)
        var parts = (stale + (replacing ? [path] : [])).map { "\(fw) --remove \(Shell.quote($0)) >/dev/null 2>&1" }
        parts.append("\(fw) --add \(Shell.quote(path))")
        parts.append("\(fw) --unblockapp \(Shell.quote(path))")
        return parts.joined(separator: "; ")
    }

    /// Aufgelöster Pfad der echten Caddy-Binary (Homebrew verlinkt sie ins versionierte Cellar).
    static func caddyRealPath() -> String {
        URL(fileURLWithPath: CaddyService.binary).resolvingSymlinksInPath().path
    }

    /// Zustand der Firewall und der Caddy-Freigabe (ohne Administratorrechte abfragbar).
    struct Status {
        let enabled: Bool
        let caddyPath: String
        let entries: [Entry]
        /// Caddy-Binary trägt eine gültige (ggf. ad-hoc) Signatur.
        var caddySigned = true
        /// Firewall an und Caddy nicht freigegeben bzw. unsigniert (dann wirkt die Freigabe nicht).
        var needsAllowing: Bool { enabled && (!caddySigned || !FirewallService.isAllowed(caddyPath, in: entries)) }
    }

    static func status() async -> Status {
        let path = caddyRealPath()
        guard FileManager.default.isExecutableFile(atPath: socketfilterfw) else {
            return Status(enabled: false, caddyPath: path, entries: [])
        }
        let state = await Shell.run(socketfilterfw, ["--getglobalstate"])
        // „Firewall is enabled. (State = 1)“ bzw. „… disabled. (State = 0)“; State = 2: Zugriff pro Dienst blockiert.
        let on = state.ok && (state.output.contains("State = 1") || state.output.contains("State = 2"))
        guard on else { return Status(enabled: false, caddyPath: path, entries: []) }
        let list = await Shell.run(socketfilterfw, ["--listapps"])
        let signed = await isSigned(path)
        return Status(enabled: true, caddyPath: path, entries: list.ok ? parseListApps(list.output) : [], caddySigned: signed)
    }

    /// Prüft die Code-Signatur (ad-hoc genügt der Firewall).
    static func isSigned(_ path: String) async -> Bool {
        await Shell.run("/usr/bin/codesign", ["--verify", path]).ok
    }

    /// Ad-hoc-Signatur ohne Administratorrechte (die Homebrew-Binary gehört dem Nutzer).
    static func signAdHoc(_ path: String) async throws {
        let result = await Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", path])
        guard result.ok else {
            throw NSError(domain: "Hafen.Firewall", code: Int(result.status),
                          userInfo: [NSLocalizedDescriptionKey: result.output.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
    }

    /// Gibt Caddy frei (Passwortdialog). Wirft bei Abbruch oder Fehler.
    static func allow(_ status: Status) async throws {
        if !status.caddySigned { try await signAdHoc(status.caddyPath) }
        let listed = status.entries.contains { $0.path == status.caddyPath }
        let command = allowCommand(path: status.caddyPath,
                                   removing: staleCaddyPaths(in: status.entries, current: status.caddyPath),
                                   replacing: listed)
        try await Shell.runAsAdmin(command, prompt: String(localized: "Hafen wants to allow Caddy through the macOS firewall so other devices in your network can reach your projects."))
    }
}

extension Engine {
    /// Aktualisiert den Hinweis in der Einrichtung (Firewall an, Caddy nicht freigegeben).
    func refreshFirewall() async {
        guard caddyInstalled else { firewallBlocksCaddy = false; return }
        firewallBlocksCaddy = settings.lanAccess ? await FirewallService.status().needsAllowing : false
    }

    /// Stellt sicher, dass Caddy in der Firewall freigegeben ist, wenn der Netzwerkzugriff an ist.
    /// Fragt nur, wenn die Firewall aktiv und Caddy nicht freigegeben ist. Abbruch oder Fehler sind kein Abbruchgrund:
    /// der Server startet trotzdem, es wird nur geloggt. `userInitiated`: auch nach früherer Ablehnung erneut fragen.
    func ensureCaddyFirewallAllowed(userInitiated: Bool = false) async {
        guard settings.lanAccess, caddyInstalled else { firewallBlocksCaddy = false; return }
        let status = await FirewallService.status()
        guard status.needsAllowing else { firewallBlocksCaddy = false; return }
        // Pro Pfad nur einmal je App-Lauf automatisch nachfragen, damit nicht bei jedem Start derselbe Dialog erscheint.
        if !userInitiated, firewallDeclinedPath == status.caddyPath {
            firewallBlocksCaddy = true
            return
        }
        do {
            try await FirewallService.allow(status)
            firewallDeclinedPath = nil
            firewallBlocksCaddy = false
            log(String(localized: "✓ Caddy allowed in the macOS firewall\n"))
            // Ein laufendes Caddy behält seine alte (fehlende) Signatur – neu starten, damit die Freigabe greift.
            if isRunning {
                await processes.stop(CaddyService.processName)
                try? processes.start(CaddyService.processName, executable: CaddyService.binary,
                                     arguments: CaddyService.runArguments)
            }
        } catch {
            firewallDeclinedPath = status.caddyPath
            firewallBlocksCaddy = true
            log(String(localized: "Caddy was not allowed in the macOS firewall – other devices may not be able to connect. (\(error.localizedDescription))\n"))
        }
    }
}
