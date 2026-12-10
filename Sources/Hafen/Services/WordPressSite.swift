import Foundation

/// Was Hafen über eine WordPress-Installation im Document Root weiß.
struct WordPressInfo: Equatable {
    /// `.wordpress`, `.multisiteSubdirectory` oder `.multisiteSubdomain`.
    var mode: RewriteMode
    /// RewriteBase, beginnt und endet mit „/“.
    var base: String = "/"
    var tablePrefix: String = "wp_"
    var dbName: String?
}

/// Erkennt WordPress (inkl. Multisite) an .htaccess und wp-config.php, damit Caddy die
/// .htaccess-Regeln nachbilden kann.
enum WordPressSite {
    // MARK: Erkennung (rein, testbar)

    static func detect(htaccess: String?, wpConfig: String?) -> WordPressInfo? {
        let rules = htaccess.map(activeLines) ?? ""
        let config = wpConfig.map(activeLines) ?? ""
        var info: WordPressInfo

        if isTrue(define: "MULTISITE", in: config) {
            info = WordPressInfo(mode: isTrue(define: "SUBDOMAIN_INSTALL", in: config) ? .multisiteSubdomain : .multisiteSubdirectory)
        } else if rules.range(of: #"wp-\(content\|admin\|includes\)"#, options: .regularExpression) != nil {
            // Multisite-Block von WordPress: mit „([_0-9a-zA-Z-]+/)?“ = Unterverzeichnisse.
            info = WordPressInfo(mode: rules.contains("([_0-9a-zA-Z-]+/)?") ? .multisiteSubdirectory : .multisiteSubdomain)
        } else if rules.range(of: #"(?m)^\s*RewriteRule\s+\.\s+\S*index\.php"#, options: .regularExpression) != nil
                    || wpConfig != nil {
            info = WordPressInfo(mode: .wordpress)
        } else {
            return nil
        }

        if let base = firstMatch(#"(?mi)^\s*RewriteBase\s+(\S+)"#, in: rules) {
            info.base = normalizedBase(base)
        }
        if let prefix = firstMatch(#"\$table_prefix\s*=\s*['"]([A-Za-z0-9_]+)['"]"#, in: config) {
            info.tablePrefix = prefix
        }
        info.dbName = firstMatch(#"(?i)define\s*\(\s*['"]DB_NAME['"]\s*,\s*['"]([^'"]+)['"]"#, in: config)
        return info
    }

    /// Regeln für einen Modus: `.automatic` nimmt die Erkennung, `.none` schaltet ab.
    static func resolve(mode: RewriteMode, info: WordPressInfo?) -> RewriteRules? {
        switch mode {
        case .none: return nil
        case .automatic: return info.map { RewriteRules(mode: $0.mode, base: $0.base) }
        default: return RewriteRules(mode: mode, base: info?.base ?? "/")
        }
    }

    /// Multisite-Domains aus der Datenbank filtern. Übernommen werden nur gültige Domains, die eine
    /// Subdomain einer Projektdomain sind. Schutz: Live-Domains aus der Datenbank (z. B. „kunde.de“)
    /// dürfen nie per /etc/hosts auf diesen Mac umgebogen werden.
    static func acceptedDomains(found: [String], projectDomains: [String]) -> (accepted: [String], ignored: [String]) {
        var accepted: [String] = [], ignored: [String] = []
        var seen = Set(projectDomains)
        for raw in found {
            let domain = String(raw.trimmingCharacters(in: .whitespaces).lowercased().split(separator: ":").first ?? "")
            guard !domain.isEmpty, seen.insert(domain).inserted else { continue }
            if ProjectRules.isValidDomain(domain), projectDomains.contains(where: { domain.hasSuffix("." + $0) }) {
                accepted.append(domain)
            } else {
                ignored.append(domain)
            }
        }
        return (accepted.sorted(), ignored.sorted())
    }

    static func normalizedBase(_ base: String) -> String {
        let parts = base.split(separator: "/").filter { !$0.isEmpty }
        return parts.isEmpty ? "/" : "/" + parts.joined(separator: "/") + "/"
    }

    // MARK: Dateien

    /// Liest .htaccess im Document Root und die passende wp-config.php (Document Root, eine Ebene
    /// darüber – wie WordPress selbst – oder im RewriteBase-Ordner).
    static func load(documentRoot: String) -> WordPressInfo? {
        let root = URL(fileURLWithPath: documentRoot, isDirectory: true)
        let htaccess = try? String(contentsOf: root.appendingPathComponent(".htaccess"), encoding: .utf8)
        return detect(htaccess: htaccess, wpConfig: wpConfig(root: root, htaccess: htaccess))
    }

    /// `$table_prefix` aus der wp-config.php des Projekts – `nil`, wenn es keine wp-config.php gibt oder
    /// das Präfix darin nicht lesbar ist (dann gilt das Projekt beim SQL-Import nicht als WordPress).
    static func configuredTablePrefix(documentRoot: String) -> String? {
        let root = URL(fileURLWithPath: documentRoot, isDirectory: true)
        let htaccess = try? String(contentsOf: root.appendingPathComponent(".htaccess"), encoding: .utf8)
        return wpConfig(root: root, htaccess: htaccess).flatMap(tablePrefix(wpConfig:))
    }

    /// `$table_prefix` aus dem Text einer wp-config.php (auskommentierte Zeilen zählen nicht).
    static func tablePrefix(wpConfig: String) -> String? {
        firstMatch(#"\$table_prefix\s*=\s*['"]([A-Za-z0-9_]+)['"]"#, in: activeLines(wpConfig))
    }

    private static func wpConfig(root: URL, htaccess: String?) -> String? {
        wpConfigURL(root: root, htaccess: htaccess).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// Pfad der wp-config.php, die zum Projektordner gehört (gleiche Suche wie beim Erkennen) – `nil`, wenn keine existiert.
    static func wpConfigURL(documentRoot: String) -> URL? {
        let root = URL(fileURLWithPath: documentRoot, isDirectory: true)
        let htaccess = try? String(contentsOf: root.appendingPathComponent(".htaccess"), encoding: .utf8)
        return wpConfigURL(root: root, htaccess: htaccess)
    }

    private static func wpConfigURL(root: URL, htaccess: String?) -> URL? {
        var candidates = [root.appendingPathComponent("wp-config.php")]
        if let base = htaccess.flatMap({ firstMatch(#"(?mi)^\s*RewriteBase\s+(\S+)"#, in: activeLines($0)) }),
           normalizedBase(base) != "/" {
            candidates.append(root.appendingPathComponent(String(normalizedBase(base).dropFirst())).appendingPathComponent("wp-config.php"))
        }
        // Eine Ebene darüber nur wie WordPress selbst: WordPress liegt im Document Root, der Elternordner ist
        // keine eigene Installation. Sonst würde z. B. eine fremde wp-config.php jedes Nachbarprojekt erfassen.
        let parent = root.deletingLastPathComponent()
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("wp-settings.php").path),
           !fm.fileExists(atPath: parent.appendingPathComponent("wp-settings.php").path) {
            candidates.append(parent.appendingPathComponent("wp-config.php"))
        }
        return candidates.first { (try? String(contentsOf: $0, encoding: .utf8)) != nil }
    }

    /// Trägt neue Datenbank-Zugangsdaten in aktive `define('DB_…', '…')`-Zeilen einer wp-config.php ein; nur der Wert
    /// wird ersetzt. `nil`, wenn es keine DB_NAME-Definition gibt oder sich nichts ändert.
    static func updatingDatabaseCredentials(in config: String, database: DatabaseInfo, host: String = "localhost") -> String? {
        let values = ["DB_NAME": database.name, "DB_USER": database.user, "DB_PASSWORD": database.password, "DB_HOST": host]
        var hasName = false
        let lines = config.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") || t.hasPrefix("//") || t.hasPrefix("*") || t.hasPrefix("/*") { return line }
            var line = line
            for (key, value) in values {
                let pattern = #"(define\s*\(\s*['"]"# + key + #"['"]\s*,\s*)(['"])(?:\\.|(?!\2).)*\2"#
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                      let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let whole = Range(m.range, in: line), let prefix = Range(m.range(at: 1), in: line) else { continue }
                if key == "DB_NAME" { hasName = true }
                line.replaceSubrange(whole, with: line[prefix] + WordPressCore.phpQuoted(value))
            }
            return line
        }
        guard hasName else { return nil }
        let result = lines.joined(separator: "\n")
        return result == config ? nil : result
    }

    /// Regeln für ein Projekt (liest dafür die Dateien).
    static func rules(for project: Project) -> RewriteRules? {
        project.rewriteMode == .none ? nil
            : resolve(mode: project.rewriteMode, info: load(documentRoot: project.documentRoot))
    }

    // MARK: Hilfen

    /// Zeilen ohne Kommentare (#, //, Blockkommentar-Zeilen).
    private static func activeLines(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !(t.hasPrefix("#") || t.hasPrefix("//") || t.hasPrefix("*") || t.hasPrefix("/*"))
        }.joined(separator: "\n")
    }

    private static func isTrue(define name: String, in config: String) -> Bool {
        config.range(of: #"(?i)define\s*\(\s*['"]\#(name)['"]\s*,\s*(true|1|'1'|"1")\s*\)"#,
                     options: .regularExpression) != nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}
