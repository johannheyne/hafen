import Foundation
import Network
import dnssd

/// Eine IP-Adresse eines Netzwerk-Interfaces (aus `getifaddrs`).
struct InterfaceAddress: Hashable, Comparable, CustomStringConvertible {
    var interface: String
    /// Textform ohne Zonen-Angabe (z. B. "192.168.1.20" oder "2001:db8::1").
    var ip: String
    var isIPv6: Bool
    var isUp = true
    var isLoopback = false
    var supportsMulticast = true

    var description: String { "\(ip) (\(interface))" }

    static func < (a: InterfaceAddress, b: InterfaceAddress) -> Bool {
        (a.interface, a.isIPv6 ? 1 : 0, a.ip) < (b.interface, b.isIPv6 ? 1 : 0, b.ip)
    }

    /// Adresse in Netzwerk-Byte-Reihenfolge (4 bzw. 16 Bytes) – die RDATA des A- bzw. AAAA-Records.
    var bytes: [UInt8]? {
        let plain = String(ip.split(separator: "%", maxSplits: 1).first ?? "")
        var buffer = [UInt8](repeating: 0, count: isIPv6 ? 16 : 4)
        guard inet_pton(isIPv6 ? AF_INET6 : AF_INET, plain, &buffer) == 1 else { return nil }
        return buffer
    }
}

/// Kündigt die `.local`-Domains der ausgelieferten Projekte per Bonjour (Multicast-DNS) als A-/AAAA-Records
/// mit den LAN-Adressen dieses Macs an, damit andere Geräte (z. B. ein iPad) sie ohne Eintrag in /etc/hosts
/// auflösen können. Nur aktiv bei „Zugriff aus dem lokalen Netzwerk erlauben“ und laufenden Servern.
///
/// Registriert wird über die dns_sd-API beim mDNSResponder des Systems (kein eigener Prozess): eine gemeinsame
/// Verbindung, pro Domain × Interface-Adresse ein Record. Beim Abbau der Verbindung entfernt mDNSResponder alle
/// Records (und sendet „Goodbye“-Pakete). Alle Zustände leben auf `queue`.
final class BonjourService: @unchecked Sendable {
    /// Name des Logs (`logs/bonjour.log`, im Log-Fenster sichtbar).
    static let logName = "bonjour"
    /// Empfohlene TTL für Host-Records laut RFC 6762.
    private static let ttl: UInt32 = 120
    /// Adressen regelmäßig prüfen – fängt IP-Wechsel ab, die NWPathMonitor nicht meldet (z. B. neue DHCP-Adresse).
    private static let recheckInterval: TimeInterval = 30

    private let queue = DispatchQueue(label: "Hafen.Bonjour")
    private var domains: [String] = []
    private var addresses: [InterfaceAddress] = []
    private var connection: DNSServiceRef?
    /// Kontexte der registrierten Records; müssen leben, bis die Verbindung freigegeben ist.
    private var records: [RecordContext] = []
    /// Wird bei jedem Auf-/Abbau erhöht: Rückmeldungen einer alten Verbindung werden ignoriert.
    private var generation = 0
    private var reportedConflicts: Set<String> = []
    /// Fehler des mDNSResponders: beim nächsten Prüfen neu registrieren.
    private var needsRetry = false
    private var monitor: NWPathMonitor?
    private var timer: DispatchSourceTimer?

    /// Sollzustand setzen: genau diese Domains ankündigen (leer = alles abmelden).
    func update(domains: [String]) {
        queue.async { self.setDomains(domains) }
    }

    /// Blockierend abmelden (beim Beenden der App).
    func stopSync() {
        queue.sync { self.setDomains([]) }
    }

    // MARK: Reine Logik (getestet)

    /// Domains, die angekündigt werden: nur gültige Hostnamen auf `.local`, ohne Platzhalter (`*`),
    /// klein geschrieben, ohne Duplikate, sortiert.
    static func announceableDomains(_ domains: [String]) -> [String] {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        var result = Set<String>()
        for raw in domains {
            var domain = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if domain.hasSuffix(".") { domain.removeLast() }
            guard domain.hasSuffix(".local"), domain != ".local" else { continue }
            let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 63 && $0.allSatisfy(allowed.contains) }),
                  domain.utf8.count <= 253 else { continue }
            result.insert(domain)
        }
        return result.sorted()
    }

    /// Domains der ausgelieferten Projekte, die angekündigt werden sollen (leer, wenn LAN-Zugriff aus ist
    /// oder die Server nicht laufen).
    static func domainsToAnnounce(projects: [Project], lanAccess: Bool, running: Bool,
                                  stopped: Set<Project.ID>) -> [String] {
        guard lanAccess, running else { return [] }
        let served = projects.filter { $0.enabled && !stopped.contains($0.id) }
        return announceableDomains(served.flatMap(\.servedDomains))
    }

    /// Adressen, unter denen andere Geräte diesen Mac erreichen: aktive Interfaces mit Multicast (mDNS),
    /// kein Loopback, keine link-lokalen Adressen (169.254.0.0/16, fe80::/10).
    static func selectAddresses(_ all: [InterfaceAddress]) -> [InterfaceAddress] {
        var seen = Set<InterfaceAddress>()
        return all.filter { a in
            a.isUp && !a.isLoopback && a.supportsMulticast && isRoutable(a) && seen.insert(a).inserted
        }.sorted()
    }

    static func isRoutable(_ address: InterfaceAddress) -> Bool {
        guard let b = address.bytes else { return false }
        if address.isIPv6 {
            if b.allSatisfy({ $0 == 0 }) { return false }                         // ::
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return false }   // ::1
            if b[0] == 0xfe && b[1] & 0xc0 == 0x80 { return false }                // fe80::/10
            if b[0] == 0xff { return false }                                       // Multicast
            return true
        }
        if b[0] == 0 || b[0] == 127 { return false }                               // 0.0.0.0/8, Loopback
        if b[0] == 169 && b[1] == 254 { return false }                             // link-lokal
        if b[0] >= 224 { return false }                                            // Multicast/reserviert
        return true
    }

    /// Aktuelle, ankündbare Adressen dieses Macs.
    static func currentAddresses() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var found: [InterfaceAddress] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = pointer.pointee
            guard let sa = ifa.ifa_addr else { continue }
            let family = Int32(sa.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let flags = Int32(ifa.ifa_flags)
            let ip = String(cString: host).split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
            found.append(InterfaceAddress(interface: String(cString: ifa.ifa_name), ip: ip, isIPv6: family == AF_INET6,
                                          isUp: flags & IFF_UP != 0 && flags & IFF_RUNNING != 0,
                                          isLoopback: flags & IFF_LOOPBACK != 0,
                                          supportsMulticast: flags & IFF_MULTICAST != 0))
        }
        return selectAddresses(found)
    }

    // MARK: Registrierung (nur auf `queue`)

    private func setDomains(_ new: [String]) {
        guard new != domains else { return }
        let wasActive = !domains.isEmpty
        domains = new
        if new.isEmpty {
            unregister()
            stopMonitoring()
            if wasActive { log("Announcement stopped.") }
        } else {
            startMonitoring()
            addresses = Self.currentAddresses()
            register()
        }
    }

    private func register() {
        unregister()
        needsRetry = false
        guard !domains.isEmpty else { return }
        guard !addresses.isEmpty else {
            log("No network address found – \(domains.joined(separator: ", ")) not announced yet.")
            return
        }
        var ref: DNSServiceRef?
        var error = DNSServiceCreateConnection(&ref)
        guard error == kDNSServiceErr_NoError, let ref else {
            log("Could not connect to mDNSResponder (error \(error)); retrying later.")
            needsRetry = true
            return
        }
        error = DNSServiceSetDispatchQueue(ref, queue)
        guard error == kDNSServiceErr_NoError else {
            DNSServiceRefDeallocate(ref)
            log("Could not attach mDNSResponder connection (error \(error)); retrying later.")
            needsRetry = true
            return
        }
        connection = ref
        generation += 1
        reportedConflicts = []
        // Unique statt Shared: mDNSResponder prüft vorher, ob ein anderes Gerät den Namen schon verwendet,
        // und meldet das als Namenskonflikt (Shared-Records würden ungeprüft parallel veröffentlicht).
        let flags = DNSServiceFlags(kDNSServiceFlagsUnique)
        for address in addresses {
            let index = if_nametoindex(address.interface)
            guard index != 0, let rdata = address.bytes else { continue }
            let type = UInt16(address.isIPv6 ? kDNSServiceType_AAAA : kDNSServiceType_A)
            for domain in domains {
                let context = RecordContext(service: self, generation: generation, domain: domain, address: address)
                var record: DNSRecordRef?
                let result = rdata.withUnsafeBytes { raw in
                    DNSServiceRegisterRecord(ref, &record, flags, index, domain + ".", type, UInt16(kDNSServiceClass_IN),
                                             UInt16(raw.count), raw.baseAddress, Self.ttl, bonjourRecordCallback,
                                             Unmanaged.passUnretained(context).toOpaque())
                }
                if result == kDNSServiceErr_NoError {
                    records.append(context)
                } else {
                    log("Could not announce \(domain) at \(address) (error \(result)).")
                }
            }
        }
        log("Announcing \(domains.joined(separator: ", ")) at \(addresses.map(\.description).joined(separator: ", ")).")
    }

    /// Verbindung freigeben: mDNSResponder meldet alle Records ab. Auf `queue` aufgerufen, kommen danach
    /// garantiert keine Rückmeldungen mehr – die Kontexte können freigegeben werden.
    private func unregister() {
        if let connection { DNSServiceRefDeallocate(connection) }
        connection = nil
        records = []
        generation += 1
    }

    /// Rückmeldung des mDNSResponders zu einem Record (läuft auf `queue`).
    fileprivate func handleResult(_ error: DNSServiceErrorType, for record: RecordContext) {
        guard record.generation == generation, error != kDNSServiceErr_NoError else { return }
        if error == kDNSServiceErr_NameConflict {
            // Der Record wurde vom mDNSResponder entfernt; die übrigen bleiben bestehen.
            if reportedConflicts.insert(record.domain).inserted {
                log("Name conflict: “\(record.domain)” is already in use by another device on the network – not announced.")
            }
        } else if !needsRetry {
            // z. B. mDNSResponder neu gestartet: Verbindung beim nächsten Prüfen neu aufbauen.
            needsRetry = true
            log("mDNSResponder reported error \(error) for \(record.domain); re-registering shortly.")
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.recheck() }
        }
    }

    // MARK: Netzwerkwechsel

    private func startMonitoring() {
        if monitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] _ in
                guard let self else { return }
                self.recheck()
                // Neue Adressen (DHCP) erscheinen oft erst kurz nach der Pfadänderung.
                self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in self?.recheck() }
            }
            monitor.start(queue: queue)
            self.monitor = monitor
        }
        if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.recheckInterval, repeating: Self.recheckInterval)
            timer.setEventHandler { [weak self] in self?.recheck() }
            timer.resume()
            self.timer = timer
        }
    }

    private func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
        timer?.cancel()
        timer = nil
    }

    /// Adressen neu lesen; bei Änderung (oder nach einem Fehler) neu registrieren.
    private func recheck() {
        guard !domains.isEmpty else { return }
        let current = Self.currentAddresses()
        guard current != addresses || needsRetry else { return }
        if current != addresses { log("Network addresses changed.") }
        addresses = current
        register()
    }

    private func log(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        let url = Paths.log(Self.logName)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// Kontext eines registrierten Records für die C-Rückmeldung.
fileprivate final class RecordContext {
    weak var service: BonjourService?
    let generation: Int
    let domain: String
    let address: InterfaceAddress

    init(service: BonjourService, generation: Int, domain: String, address: InterfaceAddress) {
        self.service = service
        self.generation = generation
        self.domain = domain
        self.address = address
    }
}

private let bonjourRecordCallback: DNSServiceRegisterRecordReply = { _, _, _, error, context in
    guard let context else { return }
    let record = Unmanaged<RecordContext>.fromOpaque(context).takeUnretainedValue()
    record.service?.handleResult(error, for: record)
}

extension Engine {
    /// Sollzustand der Bonjour-Ankündigung herstellen. Unverändert ist der Aufruf billig, darf also oft kommen.
    func updateBonjour() {
        bonjour.update(domains: BonjourService.domainsToAnnounce(projects: projects, lanAccess: settings.lanAccess,
                                                                running: isRunning, stopped: stoppedProjects))
    }
}
