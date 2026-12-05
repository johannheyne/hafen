import Foundation

/// Unterstützte Datenbank-Server.
/// - MySQL 8.4: offizieller Build von Oracle, lädt Hafen selbst herunter (keine Kompilierung).
/// - MariaDB: über Homebrew (auf Intel-Macs nicht mehr baubar wegen openjdk).
struct DatabaseServer: Hashable {
    enum Flavor: String { case mariadb, mysql }

    let flavor: Flavor

    static let mysql = DatabaseServer(flavor: .mysql)
    static let mariadb = DatabaseServer(flavor: .mariadb)
    /// Reihenfolge = Priorität, falls beide installiert sind.
    static let all = [mysql, mariadb]

    /// Name inkl. installierter Version (MySQL) – ändert sich nach einem Update.
    var displayName: String {
        switch flavor {
        case .mysql: return "MySQL \(MySQLDistribution.installedVersion ?? MySQLDistribution.current.version)"
        case .mariadb: return "MariaDB"
        }
    }

    var home: String {
        switch flavor {
        case .mysql: return MySQLDistribution.installDir(for: MySQLDistribution.installedVersion ?? MySQLDistribution.current.version).path
        case .mariadb: return Brew.opt("mariadb")
        }
    }
    var server: String { "\(home)/bin/" + (flavor == .mariadb ? "mariadbd" : "mysqld") }
    var client: String { "\(home)/bin/" + (flavor == .mariadb ? "mariadb" : "mysql") }
    var admin: String { "\(home)/bin/" + (flavor == .mariadb ? "mariadb-admin" : "mysqladmin") }
    var dump: String { "\(home)/bin/" + (flavor == .mariadb ? "mariadb-dump" : "mysqldump") }
    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: server) }

    /// Getrennte Datenverzeichnisse – MariaDB- und MySQL-Daten sind nicht kompatibel.
    var dataDir: URL { Paths.base.appendingPathComponent("data-\(flavor.rawValue)", isDirectory: true) }
    private var marker: URL { dataDir.appendingPathComponent(".hafen-initialized") }
    var isInitialized: Bool { FileManager.default.fileExists(atPath: marker.path) }

    /// Legt das Datenverzeichnis an. root@localhost hat danach kein Passwort.
    func initialize() async throws {
        let r: ShellResult
        switch flavor {
        case .mariadb:
            try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            r = await Shell.run("\(home)/bin/mariadb-install-db", [
                "--no-defaults", "--basedir=\(home)", "--datadir=\(dataDir.path)",
                "--auth-root-authentication-method=normal",
            ])
        case .mysql:
            // mysqld --initialize verlangt ein leeres bzw. nicht existierendes Verzeichnis.
            try? FileManager.default.removeItem(at: dataDir)
            r = await Shell.run(server, [
                "--no-defaults", "--initialize-insecure",
                "--basedir=\(home)", "--datadir=\(dataDir.path)",
            ])
        }
        try? r.output.write(to: Paths.log("database-init"), atomically: true, encoding: .utf8)
        guard r.ok else { throw HafenError(String(localized: "\(displayName) initialization failed:\n\(r.output.suffix(800))")) }
        try "".write(to: marker, atomically: true, encoding: .utf8)
    }

    func serverArguments(port: Int) -> [String] {
        var args = [
            "--no-defaults",
            "--basedir=\(home)",
            "--datadir=\(dataDir.path)",
            "--socket=\(Paths.mysqlSocket.path)",
            "--port=\(port)",
            "--bind-address=127.0.0.1",
            "--pid-file=\(Paths.run.appendingPathComponent("database-server.pid").path)",
            "--character-set-server=utf8mb4",
            "--collation-server=utf8mb4_unicode_ci",
            "--max-allowed-packet=256M",
        ]
        if flavor == .mysql {
            // X-Protokoll (Port 33060) wird nicht gebraucht; native Passwörter für ältere PHP-Versionen.
            args += ["--mysqlx=OFF", "--mysql-native-password=ON"]
        }
        return args
    }

    private var rootArgs: [String] { ["--no-defaults", "-uroot", "--socket=\(Paths.mysqlSocket.path)"] }

    func waitUntilReady(timeout: TimeInterval = 30) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await Shell.run(admin, rootArgs + ["ping"]).ok { return true }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return false
    }

    /// Aktualisiert Systemtabellen nach einem MariaDB-Update (Server muss laufen).
    func upgradeSystemTables() async throws {
        guard flavor == .mariadb else { return }
        let r = await Shell.run("\(home)/bin/mariadb-upgrade", rootArgs)
        try? r.output.write(to: Paths.log("database-upgrade"), atomically: true, encoding: .utf8)
        guard r.ok else { throw HafenError(String(localized: "mariadb-upgrade failed:\n\(r.output.suffix(800))")) }
    }

    func execute(_ sql: String) async throws {
        let r = await Shell.run(client, rootArgs + ["-e", sql])
        guard r.ok else { throw HafenError(String(localized: "SQL error: \(r.output)")) }
    }

    func createDatabase(_ db: DatabaseInfo) async throws {
        let auth = flavor == .mysql ? "IDENTIFIED WITH mysql_native_password BY" : "IDENTIFIED BY"
        var sql = "CREATE DATABASE IF NOT EXISTS `\(db.name)` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\n"
        for host in ["localhost", "127.0.0.1"] {
            sql += "CREATE USER IF NOT EXISTS '\(db.user)'@'\(host)' \(auth) '\(db.password)';\n"
            // Bestehender Benutzer (zugeordnete Datenbank): Passwort auf den Projektwert setzen.
            sql += "ALTER USER '\(db.user)'@'\(host)' \(auth) '\(db.password)';\n"
            sql += "GRANT ALL PRIVILEGES ON `\(db.name)`.* TO '\(db.user)'@'\(host)';\n"
        }
        sql += "FLUSH PRIVILEGES;"
        try await execute(sql)
    }

    /// Führt eine Abfrage aus und liefert die Zeilen (Spalten durch Tab getrennt).
    func query(_ sql: String) async throws -> [[String]] {
        let r = await Shell.run(client, rootArgs + ["-N", "-B", "-r", "-e", sql])
        guard r.ok else { throw HafenError(String(localized: "SQL error: \(r.output)")) }
        return r.output.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    static let systemDatabases: Set<String> = ["mysql", "information_schema", "performance_schema", "sys"]

    /// Alle Benutzer-Datenbanken mit den Benutzern, die Rechte auf genau diese Datenbank haben.
    func userDatabases() async throws -> [(name: String, users: [String])] {
        let names = try await query("SELECT SCHEMA_NAME FROM information_schema.SCHEMATA ORDER BY SCHEMA_NAME")
            .compactMap(\.first).filter { !Self.systemDatabases.contains($0) }
        // In mysql.db können Unterstriche als \_ maskiert sein.
        let grants = try await query("SELECT DISTINCT Db, User FROM mysql.db WHERE User <> ''")
        return names.map { name in
            let users = grants.filter { $0.count == 2 && $0[0].replacingOccurrences(of: "\\_", with: "_") == name }.map { $0[1] }
            return (name, Array(Set(users)).sorted())
        }
    }

    /// Löscht eine Datenbank samt ihren Benutzern (alle Hosts). Benutzer, die auch Rechte auf
    /// andere Datenbanken haben, bleiben erhalten.
    func dropDatabase(named name: String, users: [String]) async throws {
        var sql = "DROP DATABASE IF EXISTS `\(name)`;\n"
        let grants = try await query("SELECT DISTINCT Db, User FROM mysql.db WHERE User <> ''")
        let shared = Set(grants.filter { $0.count == 2 && $0[0].replacingOccurrences(of: "\\_", with: "_") != name }.map { $0[1] })
        let hosts = try await query("SELECT User, Host FROM mysql.user")
        for row in hosts where row.count == 2 && users.contains(row[0]) && !shared.contains(row[0]) {
            sql += "DROP USER IF EXISTS '\(row[0])'@'\(row[1])';\n"
        }
        sql += "FLUSH PRIVILEGES;"
        try await execute(sql)
    }

    // MARK: Export / Import

    /// Exportiert eine Datenbank als SQL-Datei (bei Endung `.gz` komprimiert).
    /// Ohne `CREATE DATABASE`/`USE` – der Dump lässt sich in jede Datenbank importieren.
    func export(database name: String, to file: URL) async throws {
        let compress = file.pathExtension.lowercased() == "gz"
        let script = """
        set -o pipefail
        "$1" --no-defaults -uroot --socket="$2" --single-transaction --routines --triggers --events \
             --default-character-set=utf8mb4 "$3" \(compress ? "| gzip -c" : "") > "$4"
        """
        let r = await Shell.run("/bin/bash", ["-c", script, "bash", dump, Paths.mysqlSocket.path, name, file.path])
        guard r.ok else {
            try? FileManager.default.removeItem(at: file)
            throw HafenError(String(localized: "Export of \(name) failed:\n\(r.output.suffix(800))"))
        }
    }

    /// Importiert eine SQL-Datei (`.sql` oder `.sql.gz`) in eine Datenbank.
    /// `replace`: Datenbank vorher leeren (Benutzer und Rechte bleiben erhalten).
    /// `continueOnError`: bei SQL-Fehlern weitermachen (`--force`); die Ausgabe (Fehlermeldungen) wird
    /// zurückgegeben statt eine Ausnahme zu werfen. Nur ein nicht startbarer Client wirft weiterhin.
    @discardableResult
    func importDump(_ file: URL, into name: String, replace: Bool, continueOnError: Bool = false) async throws -> String {
        if replace {
            try await execute("""
            DROP DATABASE IF EXISTS `\(name)`;
            CREATE DATABASE `\(name)` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
            """)
        }
        let reader = file.pathExtension.lowercased() == "gz" ? "gzip -dc" : "cat"
        let script = """
        set -o pipefail
        \(reader) "$4" | "$1" --no-defaults -uroot --socket="$2" --default-character-set=utf8mb4 \
            --max-allowed-packet=256M \(continueOnError ? "--force" : "") "$3"
        """
        let r = await Shell.run("/bin/bash", ["-c", script, "bash", client, Paths.mysqlSocket.path, name, file.path])
        if continueOnError {
            if r.status == -1 { throw HafenError(String(localized: "Import into \(name) failed:\n\(r.output.suffix(800))")) }
            return r.output
        }
        guard r.ok else { throw HafenError(String(localized: "Import into \(name) failed:\n\(r.output.suffix(800))")) }
        return r.output
    }

    /// Kollationen, die der Server kennt (`SHOW COLLATION`).
    func supportedCollations() async throws -> Set<String> {
        Set(try await query("SHOW COLLATION").compactMap(\.first))
    }

    func dropDatabase(_ db: DatabaseInfo) async throws {
        try await execute("""
        DROP DATABASE IF EXISTS `\(db.name)`;
        DROP USER IF EXISTS '\(db.user)'@'localhost';
        DROP USER IF EXISTS '\(db.user)'@'127.0.0.1';
        FLUSH PRIVILEGES;
        """)
    }
}

enum MySQLService {
    static let processName = "database"

    /// Der zu verwendende Server: MariaDB, falls installiert, sonst MySQL 8.4.
    static var current: DatabaseServer? { DatabaseServer.all.first(where: \.isInstalled) }

    static var isIntelMac: Bool {
        #if arch(x86_64)
        return true
        #else
        return false
        #endif
    }
}
