import Foundation

enum Brew {
    /// Homebrew-Präfix: /opt/homebrew (Apple Silicon) oder /usr/local (Intel).
    /// Nicht zwischengespeichert, damit eine Installation während der Laufzeit sofort erkannt wird.
    /// Ohne Homebrew: Standard-Präfix der Architektur (dorthin installiert das offizielle Skript).
    static var prefix: String {
        for p in ["/opt/homebrew", "/usr/local"] where FileManager.default.isExecutableFile(atPath: "\(p)/bin/brew") {
            return p
        }
        return MySQLService.isIntelMac ? "/usr/local" : "/opt/homebrew"
    }

    static var brew: String { "\(prefix)/bin/brew" }
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: brew) }

    static func opt(_ formula: String) -> String { "\(prefix)/opt/\(formula)" }

    /// Git-Repository von Homebrew (enthält die Taps): /opt/homebrew bzw. /usr/local/Homebrew.
    static var repository: String { prefix == "/usr/local" ? "/usr/local/Homebrew" : prefix }

    /// Installierte Version einer Formel laut `opt`-Link (z. B. "8.4.10_1"), ohne brew aufzurufen.
    static func installedVersion(_ formula: String) -> String? {
        let short = formula.split(separator: "/").last.map(String.init) ?? formula
        let path = opt(short)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        // opt/php@8.5 kann ein Alias auf Cellar/php/… sein – dann ist php@8.5 selbst nicht installiert.
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard real.deletingLastPathComponent().lastPathComponent == short else { return nil }
        return real.lastPathComponent
    }

    /// Tap, aus dem die Formel installiert wurde (`source.tap` in der INSTALL_RECEIPT.json), z. B. "homebrew/core".
    static func installedTap(_ formula: String) -> String? {
        let short = formula.split(separator: "/").last.map(String.init) ?? formula
        let keg = URL(fileURLWithPath: opt(short)).resolvingSymlinksInPath()
        return receiptTap(at: keg.appendingPathComponent("INSTALL_RECEIPT.json"))
    }

    /// Liest `source.tap` aus einer INSTALL_RECEIPT.json.
    static func receiptTap(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let source = json["source"] as? [String: Any],
              let tap = source["tap"] as? String, !tap.isEmpty else { return nil }
        return tap
    }

    /// Stabile Version einer Formel laut `brew info --json=v2` (z. B. "8.6.0"), ohne Installation.
    static func stableVersion(_ formula: String) async -> String? {
        guard isInstalled else { return nil }
        let r = await Shell.run(brew, ["info", "--json=v2", formula])
        guard r.ok else { return nil }
        return stableVersion(fromInfoJSON: r.output)
    }

    /// Extrahiert `formulae[0].versions.stable` aus der Ausgabe von `brew info --json=v2`.
    static func stableVersion(fromInfoJSON text: String) -> String? {
        guard let start = text.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: Any],
              let formulae = json["formulae"] as? [[String: Any]],
              let versions = formulae.first?["versions"] as? [String: Any] else { return nil }
        return versions["stable"] as? String
    }

    // MARK: Homebrew selbst installieren

    static let installScriptURL = URL(string: "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh")!

    /// Homebrew darf nur von Mitgliedern der Gruppe „admin“ installiert werden (sudo).
    static var userIsAdmin: Bool {
        Shell.runSync("/usr/bin/id", ["-Gn"]).output.split(whereSeparator: \.isWhitespace).contains("admin")
    }

    /// Installiert Homebrew mit dem offiziellen Skript (`NONINTERACTIVE=1`).
    /// sudo-Abfragen beantwortet ein SUDO_ASKPASS-Helfer mit dem übergebenen Passwort, das nur für die Dauer der
    /// Installation in einem privaten temporären Ordner (0700/0600) liegt. Fehlen die Xcode Command Line Tools,
    /// installiert das Skript sie über `softwareupdate` mit.
    static func installHomebrew(password: String, onOutput: @escaping @MainActor (String) -> Void) async throws {
        guard !isInstalled else { return }
        guard userIsAdmin else {
            throw HafenError(String(localized: "Homebrew can only be installed by an administrator user (\(NSUserName()) isn’t one)."))
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("hafen-brew-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }

        let passwordFile = dir.appendingPathComponent("pw")
        let askpass = dir.appendingPathComponent("askpass")
        let script = dir.appendingPathComponent("install.sh")
        guard fm.createFile(atPath: passwordFile.path, contents: Data((password + "\n").utf8),
                            attributes: [.posixPermissions: 0o600]),
              fm.createFile(atPath: askpass.path,
                            contents: Data("#!/bin/sh\nexec /bin/cat \(Shell.quote(passwordFile.path))\n".utf8),
                            attributes: [.posixPermissions: 0o700]) else {
            throw HafenError(String(localized: "Couldn’t create temporary files for the installation."))
        }
        let env = ["SUDO_ASKPASS": askpass.path, "NONINTERACTIVE": "1"]

        await onOutput(String(localized: "Checking administrator password …\n"))
        let check = await Shell.run("/usr/bin/sudo", ["-k", "-A", "/usr/bin/true"], extraEnvironment: env)
        guard check.ok else { throw HafenError(String(localized: "The administrator password is incorrect.")) }

        await onOutput(String(localized: "Downloading \(installScriptURL.absoluteString) …\n"))
        let (data, response) = try await URLSession.shared.data(from: installScriptURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.starts(with: Data("#!/bin/bash".utf8)) else {
            throw HafenError(String(localized: "Couldn’t download the Homebrew install script."))
        }
        try data.write(to: script)

        await onOutput("$ /bin/bash install.sh   (NONINTERACTIVE=1)\n")
        let r = await Shell.run("/bin/bash", [script.path], extraEnvironment: env, onOutput: onOutput)
        guard r.ok, isInstalled else {
            throw HafenError(String(localized: "The Homebrew installation failed (code \(r.status)) – see the output for details."))
        }
    }

    /// `brew install …` mit Live-Ausgabe.
    static func install(_ formula: String, onOutput: @escaping @MainActor (String) -> Void) async throws {
        await onOutput("$ brew install \(formula)\n")
        let r = await Shell.run(brew, ["install", formula], onOutput: onOutput)
        guard r.ok else { throw HafenError(String(localized: "brew install \(formula) failed (code \(r.status)).")) }
    }

    /// `brew reinstall …` mit Live-Ausgabe (Reparatur einer abgebrochenen Installation).
    static func reinstall(_ formula: String, onOutput: @escaping @MainActor (String) -> Void) async throws {
        await onOutput("$ brew reinstall \(formula)\n")
        let r = await Shell.run(brew, ["reinstall", formula], onOutput: onOutput)
        guard r.ok else { throw HafenError(String(localized: "brew reinstall \(formula) failed (code \(r.status)).")) }
    }

    /// Ist die Formel laut Homebrew installiert (`brew list --versions`)? Auch Tap-Namen („user/tap/name“) sind erlaubt.
    static func isFormulaInstalled(_ formula: String) async -> Bool {
        guard isInstalled else { return false }
        let short = formula.split(separator: "/").last.map(String.init) ?? formula
        let r = await Shell.run(brew, ["list", "--versions", short])
        return r.ok && !r.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func tap(_ name: String, onOutput: @escaping @MainActor (String) -> Void) async throws {
        await onOutput("$ brew tap \(name)\n")
        let r = await Shell.run(brew, ["tap", name], onOutput: onOutput)
        guard r.ok else { throw HafenError(String(localized: "brew tap \(name) failed.")) }
    }

    static func upgrade(_ formula: String, onOutput: @escaping @MainActor (String) -> Void) async throws {
        await onOutput("$ brew upgrade \(formula)\n")
        let r = await Shell.run(brew, ["upgrade", formula], onOutput: onOutput)
        guard r.ok else { throw HafenError(String(localized: "brew upgrade \(formula) failed (code \(r.status)).")) }
    }

    /// Aktualisiert die Formel-Definitionen (`brew update`).
    static func update(onOutput: (@MainActor (String) -> Void)?) async throws {
        await onOutput?("$ brew update\n")
        let r = await Shell.run(brew, ["update"], onOutput: onOutput)
        guard r.ok else { throw HafenError(String(localized: "brew update failed (code \(r.status)).")) }
    }

    struct Outdated: Decodable {
        let name: String
        let installed_versions: [String]
        let current_version: String
    }

    /// Veraltete Formeln laut `brew outdated --json=v2`.
    static func outdated() async throws -> [Outdated] {
        struct Response: Decodable { let formulae: [Outdated] }
        let r = await Shell.run(brew, ["outdated", "--json=v2", "--formula"])
        // Bei Exit-Code ≠ 0 kann trotzdem JSON auf stdout stehen; Warnungen davor abschneiden.
        guard let start = r.output.firstIndex(of: "{"),
              let data = String(r.output[start...]).data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw HafenError(String(localized: "brew outdated returned an invalid response:\n\(r.output.suffix(400))"))
        }
        return response.formulae
    }
}
