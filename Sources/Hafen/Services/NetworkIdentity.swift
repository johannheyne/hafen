import Foundation
import Network

/// Erkennt, in welchem Netzwerk sich der Mac befindet – ohne Zusatzrechte: WLAN-Name (SSID) liefert macOS 14+
/// nur mit Ortungsdienste-Freigabe, daher dient die MAC-Adresse des Standard-Gateways (Router) als Kennung.
enum NetworkIdentity {
    /// Ergebnis der Prüfung „Netz gewechselt?“.
    enum Decision: Equatable {
        /// Nichts tun.
        case keep
        /// Altbestand: aktuelle Kennung als Ursprungsnetz übernehmen.
        case adopt(String)
        /// Anderes Netz erkannt: LAN-Zugriff abschalten.
        case disable
    }

    /// Entscheidungslogik als reine Funktion. Abgeschaltet wird nur bei einem erkannten, ANDEREN Netz.
    static func decide(lanAccess: Bool, stored: String?, current: String?) -> Decision {
        guard lanAccess, let current else { return .keep }
        guard let stored else { return .adopt(current) }
        // Nur gleichartige Kennungen vergleichen: fehlt die Router-MAC nur gerade im ARP-Cache (z. B. nach dem
        // Aufwachen), ist „ip:…“ gegen eine gespeicherte MAC kein Beleg für ein anderes Netz.
        guard stored.hasPrefix("ip:") == current.hasPrefix("ip:") else { return .keep }
        return stored == current ? .keep : .disable
    }

    /// Liest Gateway und Interface aus `route -n get default` (Zeilen „gateway:“ und „interface:“).
    static func parseDefaultRoute(_ output: String) -> (gateway: String, interface: String?)? {
        var gateway: String?
        var interface: String?
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[1].isEmpty else { continue }
            if parts[0] == "gateway" { gateway = parts[1] }
            else if parts[0] == "interface" { interface = parts[1] }
        }
        // „link#14“ o. Ä. (Punkt-zu-Punkt) ist keine Adresse.
        guard let gateway, gateway.contains(".") || gateway.contains(":") else { return nil }
        return (gateway, interface)
    }

    /// Liest die MAC-Adresse aus `arp -n <ip>` („? (192.168.2.1) at 3c:a6:2f:1:2:3 on en0 …“) und normalisiert sie
    /// auf zweistellige Kleinbuchstaben-Bytes. Bevorzugt die Zeile des angegebenen Interfaces.
    /// „(incomplete)“ bzw. kein Eintrag → nil.
    static func parseARP(_ output: String, interface: String? = nil) -> String? {
        var found: [(mac: String, interface: String?)] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ").map(String.init)
            guard let at = words.firstIndex(of: "at"), at + 1 < words.count,
                  let mac = normalizedMAC(words[at + 1]) else { continue }
            let iface = words.firstIndex(of: "on").flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil }
            found.append((mac, iface))
        }
        return (found.first { interface != nil && $0.interface == interface } ?? found.first)?.mac
    }

    /// "50:6f:c:fe:37:e0" → "50:6f:0c:fe:37:e0"; ungültige Eingaben (z. B. "(incomplete)") → nil.
    static func normalizedMAC(_ text: String) -> String? {
        let bytes = text.split(separator: ":", omittingEmptySubsequences: false)
        guard bytes.count == 6 else { return nil }
        var out: [String] = []
        for b in bytes {
            guard (1...2).contains(b.count), b.allSatisfy(\.isHexDigit) else { return nil }
            out.append(b.count == 1 ? "0" + b.lowercased() : b.lowercased())
        }
        let mac = out.joined(separator: ":")
        return mac == "00:00:00:00:00:00" ? nil : mac
    }

    /// Kennung des aktuellen Netzes: Gateway-MAC, ersatzweise „ip:<Gateway>“; nil = offline/unbekannt.
    static func current() async -> String? {
        let route = await Shell.run("/sbin/route", ["-n", "get", "default"])
        guard route.ok, let hop = parseDefaultRoute(route.output) else { return nil }
        let arp = await Shell.run("/usr/sbin/arp", ["-n", hop.gateway])
        if arp.ok, let mac = parseARP(arp.output, interface: hop.interface) { return mac }
        // Router noch nicht im ARP-Cache: einmal anpingen, damit die MAC aufgelöst wird, dann erneut lesen.
        _ = await Shell.run("/sbin/ping", ["-c", "1", "-t", "1", hop.gateway])
        let retry = await Shell.run("/usr/sbin/arp", ["-n", hop.gateway])
        if retry.ok, let mac = parseARP(retry.output, interface: hop.interface) { return mac }
        return "ip:\(hop.gateway)"
    }
}

/// Meldet Netzwerkwechsel (NWPathMonitor) mit kurzer Verzögerung, weil Route und ARP erst etwas später stimmen.
@MainActor
final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private var pending: Task<Void, Never>?
    private var onChange: (@MainActor (String?) -> Void)?

    /// Startet die Überwachung; `onChange` erhält die neu ermittelte Kennung (auch beim Start).
    func start(onChange: @escaping @MainActor (String?) -> Void) {
        self.onChange = onChange
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.schedule(delay: 2.5) }
        }
        monitor.start(queue: DispatchQueue(label: "hafen.network-monitor"))
        schedule(delay: 0.5)
    }

    private func schedule(delay: Double) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let id = await NetworkIdentity.current()
            guard !Task.isCancelled, let self else { return }
            self.onChange?(id)
        }
    }
}
