import Foundation

/// Verwaltet einen eigenen Block in /etc/hosts.
enum HostsService {
    static let hostsPath = "/etc/hosts"
    static let beginMarker = "# BEGIN Hafen"
    static let endMarker = "# END Hafen"

    static func stripBlock(_ content: String) -> String {
        var lines: [Substring] = []
        /// Zeilen seit dem letzten BEGIN – werden erst mit dem passenden END verworfen.
        var block: [Substring]?
        for line in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == beginMarker {
                if let open = block { lines += open }   // vorheriges BEGIN ohne END: Inhalt behalten
                block = []
                continue
            }
            if t == endMarker, block != nil { block = nil; continue }
            if block != nil { block!.append(line) } else { lines.append(line) }
        }
        // BEGIN ohne END (z. B. von Hand bearbeitet): nur die Markierung entfernen, fremde Einträge behalten.
        if let open = block { lines += open }
        var result = lines.joined(separator: "\n")
        while result.hasSuffix("\n\n") { result.removeLast() }
        return result
    }

    static func render(current: String, domains: [String]) -> String {
        var result = stripBlock(current)
        if !result.hasSuffix("\n") { result += "\n" }
        guard !domains.isEmpty else { return result }
        result += "\n\(beginMarker)\n"
        for d in domains {
            result += "127.0.0.1\t\(d)\n::1\t\t\(d)\n"
        }
        result += "\(endMarker)\n"
        return result
    }

    /// Domains, die aktuell im Hafen-Block stehen.
    static func blockDomains(_ content: String) -> Set<String> {
        var inBlock = false
        var result: Set<String> = []
        for line in content.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == beginMarker { inBlock = true; continue }
            if t == endMarker { inBlock = false; continue }
            if inBlock, let host = t.split(whereSeparator: { $0 == " " || $0 == "\t" }).dropFirst().first {
                result.insert(String(host))
            }
        }
        return result
    }

    /// Erklärtext für den macOS-Passwortdialog.
    static func prompt(old: Set<String>, new: Set<String>) -> String {
        let added = new.subtracting(old).sorted()
        let removed = old.subtracting(new).sorted()
        var text = String(localized: "Hafen needs to modify the system file /etc/hosts so that local project domains point to this Mac (127.0.0.1).")
        if !added.isEmpty { text += String(localized: "\n\nAdd: ") + added.joined(separator: ", ") }
        if !removed.isEmpty { text += String(localized: "\n\nRemove: ") + removed.joined(separator: ", ") }
        text += String(localized: "\n\nYour administrator password is required for this.")
        return text
    }

    /// Schreibt /etc/hosts nur, wenn sich etwas ändert (dann mit Passwortabfrage).
    static func update(domains: [String]) async throws {
        let current = (try? String(contentsOfFile: hostsPath, encoding: .utf8)) ?? ""
        let desired = render(current: current, domains: domains.sorted())
        guard desired != current else { return }
        let tmp = Paths.run.appendingPathComponent("hosts.new")
        try desired.write(to: tmp, atomically: true, encoding: .utf8)
        try await Shell.runAsAdmin(
            "cat \(Shell.quote(tmp.path)) > /etc/hosts && dscacheutil -flushcache && killall -HUP mDNSResponder; true",
            prompt: prompt(old: blockDomains(current), new: Set(domains))
        )
        try? FileManager.default.removeItem(at: tmp)
    }
}
