import Foundation

/// Angaben für eine neue WordPress-Installation (Dialog „Neues Projekt“ → „Neue WordPress-Installation“).
struct WordPressSetup: Equatable, Sendable {
    var title = ""
    var adminUser = "admin"
    var adminPassword = WordPressInstall.generatePassword()
    var adminEmail = ""
    /// WordPress-Locale, z. B. "en_US" oder "de_DE".
    var locale = "en_US"
    /// Präfix der Datenbank-Tabellen (wp-config.php), Vorgabe „wp_“.
    var tablePrefix = "wp_"
}

/// Reine Hilfsfunktionen der WordPress-Neuinstallation (testbar).
enum WordPressInstall {
    /// Angebotene Sprachen (Locale, Name in der jeweiligen Sprache).
    static let languages: [(code: String, name: String)] = [
        ("en_US", "English (United States)"),
        ("de_DE", "Deutsch"),
    ]

    /// Ausgabe des Installer-Skripts bei Erfolg bzw. wenn das Sprachpaket nicht geladen werden konnte.
    static let successMarker = "HAFEN_WP_INSTALL_OK"
    static let languageWarningMarker = "HAFEN_WP_LANGUAGE_FAILED"

    /// Starkes Zufallspasswort: Klein-/Großbuchstaben, Ziffern und Sonderzeichen (je mindestens eins),
    /// ohne Anführungszeichen, Backslash und Leerzeichen (leicht zu kopieren).
    static func generatePassword(length: Int = 20) -> String {
        let groups = [Array("abcdefghijkmnopqrstuvwxyz"), Array("ABCDEFGHJKLMNPQRSTUVWXYZ"),
                      Array("23456789"), Array("!#$%&()*+-.:;=?@[]^_{}~")]
        let all = groups.flatMap { $0 }
        var rng = SystemRandomNumberGenerator()
        var chars = groups.map { $0.randomElement(using: &rng)! }
        while chars.count < max(length, groups.count) { chars.append(all.randomElement(using: &rng)!) }
        return String(chars.shuffled(using: &rng))
    }

    /// PHP-Kommandozeile zur php-fpm-Binary derselben Installation: `…/sbin/php-fpm` → `…/bin/php`.
    static func phpCLI(forFPM fpm: String) -> String? {
        let url = URL(fileURLWithPath: fpm)
        guard url.lastPathComponent == "php-fpm", url.deletingLastPathComponent().lastPathComponent == "sbin" else { return nil }
        return url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bin/php").path
    }

    /// Vorschlag für die Admin-E-Mail: `admin@<erste Domain>`.
    static func defaultEmail(domains: [String]) -> String {
        "admin@\(domains.first ?? "example.test")"
    }

    /// Leere Felder mit den Vorgaben füllen (Titel = Projektname, Benutzer „admin“, E-Mail `admin@<Domain>`).
    static func resolved(_ setup: WordPressSetup, projectName: String, domains: [String]) -> WordPressSetup {
        var s = setup
        s.title = s.title.trimmingCharacters(in: .whitespaces)
        s.adminUser = s.adminUser.trimmingCharacters(in: .whitespaces)
        s.adminEmail = s.adminEmail.trimmingCharacters(in: .whitespaces)
        s.tablePrefix = s.tablePrefix.trimmingCharacters(in: .whitespaces)
        if s.tablePrefix.isEmpty { s.tablePrefix = "wp_" }
        if s.title.isEmpty { s.title = projectName.trimmingCharacters(in: .whitespaces) }
        if s.adminUser.isEmpty { s.adminUser = "admin" }
        if s.adminEmail.isEmpty { s.adminEmail = defaultEmail(domains: domains) }
        if !languages.contains(where: { $0.code == s.locale }) { s.locale = "en_US" }
        return s
    }

    /// Prüft die (bereits aufgelösten) Angaben; nil = in Ordnung.
    static func validationError(_ setup: WordPressSetup) -> String? {
        if setup.adminUser.count > 60 || setup.adminUser.range(of: #"^[A-Za-z0-9 _.@-]+$"#, options: .regularExpression) == nil {
            return String(localized: "The username may only contain letters, digits, spaces and the characters _ . - @.")
        }
        if setup.adminPassword.isEmpty { return String(localized: "Please enter a password for the administrator.") }
        if setup.adminEmail.range(of: #"^[^@\s]+@[^@\s]+$"#, options: .regularExpression) == nil {
            return String(localized: "Please enter a valid email address for the administrator.")
        }
        if setup.tablePrefix.count > 20 || setup.tablePrefix.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) == nil {
            return String(localized: "The table prefix may only contain letters, digits and underscores (at most 20 characters).")
        }
        return nil
    }

    /// Argumente für die PHP-Kommandozeile. Die Datenbank-Sockets entsprechen denen aus der php-fpm-Konfiguration
    /// (`PHPService.config`), damit `DB_HOST 'localhost'` wie im Browser über den Socket verbindet.
    static func phpArguments(script: String, socket: String) -> [String] {
        ["-d", "mysqli.default_socket=\(socket)",
         "-d", "pdo_mysql.default_socket=\(socket)",
         "-d", "mysql.default_socket=\(socket)",
         "-d", "memory_limit=512M",
         "-d", "max_execution_time=0",
         "-d", "display_errors=stderr",
         "-d", "log_errors=0",
         "-d", "xdebug.mode=off",
         script]
    }

    /// Alle Angaben gelangen nur über Umgebungsvariablen in das Skript (nie in den PHP-Quelltext).
    static func environment(project: Project, setup: WordPressSetup) -> [String: String] {
        let scheme = project.https ? "https" : "http"
        return [
            "HAFEN_WP_ROOT": project.documentRoot,
            "HAFEN_WP_URL": "\(scheme)://\(project.primaryDomain)",
            "HAFEN_WP_HOST": project.primaryDomain,
            "HAFEN_WP_HTTPS": project.https ? "1" : "0",
            "HAFEN_WP_TITLE": setup.title,
            "HAFEN_WP_USER": setup.adminUser,
            "HAFEN_WP_PASSWORD": setup.adminPassword,
            "HAFEN_WP_EMAIL": setup.adminEmail,
            "HAFEN_WP_LOCALE": setup.locale,
        ]
    }

    /// Ruft den Installer von WordPress selbst auf (wie wp-admin/install.php). Fester Text ohne Benutzereingaben.
    static let installerScript = #"""
    <?php
    // Generated by Hafen: runs the WordPress installer. All values come from environment variables.
    error_reporting(E_ALL & ~E_DEPRECATED & ~E_NOTICE);

    function hafen_env($name) {
        $value = getenv($name);
        if ($value === false) {
            fwrite(STDERR, "Missing environment variable $name\n");
            exit(2);
        }
        return $value;
    }

    function hafen_fail($message) {
        fwrite(STDERR, "Error: $message\n");
        exit(1);
    }

    $root     = rtrim(hafen_env('HAFEN_WP_ROOT'), '/');
    $url      = hafen_env('HAFEN_WP_URL');
    $host     = hafen_env('HAFEN_WP_HOST');
    $https    = hafen_env('HAFEN_WP_HTTPS') === '1';
    $title    = hafen_env('HAFEN_WP_TITLE');
    $user     = hafen_env('HAFEN_WP_USER');
    $password = hafen_env('HAFEN_WP_PASSWORD');
    $email    = hafen_env('HAFEN_WP_EMAIL');
    $locale   = hafen_env('HAFEN_WP_LOCALE');

    // Request wie im Browser nachbilden. "Apache", damit WordPress die .htaccess-Regeln schreibt.
    $_SERVER['HTTP_HOST']       = $host;
    $_SERVER['SERVER_NAME']     = $host;
    $_SERVER['SERVER_PORT']     = $https ? '443' : '80';
    $_SERVER['SERVER_PROTOCOL'] = 'HTTP/1.1';
    $_SERVER['SERVER_SOFTWARE'] = 'Apache';
    $_SERVER['REQUEST_METHOD']  = 'GET';
    $_SERVER['REQUEST_URI']     = '/wp-admin/install.php';
    $_SERVER['SCRIPT_NAME']     = '/wp-admin/install.php';
    $_SERVER['PHP_SELF']        = '/wp-admin/install.php';
    $_SERVER['SCRIPT_FILENAME'] = $root . '/wp-admin/install.php';
    $_SERVER['REMOTE_ADDR']     = '127.0.0.1';
    if ($https) {
        $_SERVER['HTTPS'] = 'on';
    } else {
        unset($_SERVER['HTTPS']);
    }

    define('WP_INSTALLING', true);
    define('WP_SITEURL', $url);
    define('WP_HOME', $url);

    // No welcome email (the function is pluggable in upgrade.php).
    function wp_new_blog_notification($blog_title, $blog_url, $user_id, $password) {}

    require $root . '/wp-load.php';
    require_once ABSPATH . 'wp-admin/includes/upgrade.php';
    require_once ABSPATH . 'wp-admin/includes/translation-install.php';

    if (is_blog_installed()) {
        hafen_fail('WordPress is already installed in this database.');
    }

    // Like wp-admin/install.php: download the language pack first, then install in that language.
    $loaded = '';
    if ($locale !== '' && $locale !== 'en_US') {
        $result = false;
        try {
            $result = wp_download_language_pack($locale);
        } catch (Throwable $e) {
            echo 'Language pack: ' . $e->getMessage() . "\n";
        }
        if ($result) {
            $loaded = $result;
            load_default_textdomain($loaded);
            $GLOBALS['wp_locale'] = new WP_Locale();
            echo "Language pack installed: $loaded\n";
        } else {
            echo "HAFEN_WP_LANGUAGE_FAILED: $locale\n";
        }
    }

    $result = wp_install($title, $user, $email, true, '', wp_slash($password), $loaded);
    if (is_wp_error($result)) {
        hafen_fail($result->get_error_message());
    }
    if (!is_array($result) || empty($result['user_id']) || is_wp_error($result['user_id']) || !get_user_by('login', $user)) {
        hafen_fail('The administrator account could not be created.');
    }

    update_option('siteurl', $url);
    update_option('home', $url);
    if ($loaded !== '') {
        update_option('WPLANG', $loaded);
    }

    global $wp_rewrite;
    $wp_rewrite->set_permalink_structure('/%postname%/');
    flush_rewrite_rules(true);

    echo "WordPress " . get_bloginfo('version') . " installed: $url\n";
    echo "HAFEN_WP_INSTALL_OK\n";
    exit(0);

    """#
}

extension Engine {
    /// Installiert ein frisches WordPress (aktuelle Version) als neues Projekt und richtet es mit dem Installer
    /// von WordPress ein. Liefert das Projekt bei Erfolg, sonst nil (Fehler in `errorMessage`; angelegte Teile
    /// werden wieder entfernt).
    func installWordPress(project input: Project, setup input2: WordPressSetup) async -> Project? {
        var project = input
        let fm = FileManager.default
        let log = ImportLog(name: "wordpress-install", title: "WordPress installation")
        let root = URL(fileURLWithPath: project.documentRoot, isDirectory: true)
        let folderExisted = fm.fileExists(atPath: root.path)
        // Ein vorhandener .hafen-Ordner (Einstellungen/Sicherungen) bleibt beim Aufräumen erhalten.
        let hafenExisted = fm.fileExists(atPath: ProjectConfigFile.folderURL(documentRoot: root.path).path)
        var projectAdded = false
        var scriptFile: URL?
        defer { busy = nil }

        func step(_ label: String) { busy = label; log.line(label) }

        do {
            if let error = validate(project, requireFolder: false) { throw HafenError(error) }
            if !WPressImport.isFolderEmpty(root) { throw HafenError(String(localized: "The target folder is not empty: \(root.path)")) }
            guard let db = project.database else { throw HafenError(String(localized: "A database is required for the WordPress installation.")) }
            let setup = WordPressInstall.resolved(input2, projectName: project.name, domains: project.domains)
            if let error = WordPressInstall.validationError(setup) { throw HafenError(error) }
            guard let fpm = phpInstalled[project.phpVersion] else {
                throw HafenError(String(localized: "PHP \(project.phpVersion) is not installed."))
            }
            guard let php = WordPressInstall.phpCLI(forFPM: fpm), fm.isExecutableFile(atPath: php) else {
                throw HafenError(String(localized: "The PHP command line program for PHP \(project.phpVersion) wasn’t found next to \(fpm) (expected: bin/php)."))
            }
            log.line("PHP: \(php)\nUser: \(setup.adminUser), email: \(setup.adminEmail), language: \(setup.locale), table prefix: \(setup.tablePrefix)")

            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.createDirectory(at: Paths.tmp, withIntermediateDirectories: true)

            step(String(localized: "Downloading WordPress …"))
            let installed = try await WordPressCore.install(version: nil, into: root, fullContent: true)
            log.line(String(localized: "WordPress installed: \(installed)"))
            for dir in ["wp-content/plugins", "wp-content/uploads", "wp-content/languages"] {
                try fm.createDirectory(at: root.appendingPathComponent(dir, isDirectory: true), withIntermediateDirectories: true)
            }

            step(String(localized: "Creating project …"))
            let added = await add(project)
            projectAdded = projects.contains { $0.id == project.id }
            guard added else { throw CancelledImport() }
            busy = String(localized: "Preparing database …")
            _ = try await startDatabase()

            try WordPressCore.wpConfig(database: db, tablePrefix: setup.tablePrefix)
                .write(to: root.appendingPathComponent("wp-config.php"), atomically: true, encoding: .utf8)

            step(String(localized: "Setting up WordPress …"))
            let script = Paths.tmp.appendingPathComponent("wp-install-\(UUID().uuidString).php")
            scriptFile = script
            try WordPressInstall.installerScript.write(to: script, atomically: true, encoding: .utf8)
            let result = await Shell.run(php, WordPressInstall.phpArguments(script: script.path, socket: Paths.mysqlSocket.path),
                                         extraEnvironment: WordPressInstall.environment(project: project, setup: setup))
            try? fm.removeItem(at: script)
            scriptFile = nil
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !output.isEmpty { log.line(String(localized: "Installer output:\n\(output)")) }
            guard result.ok, output.contains(WordPressInstall.successMarker) else {
                let lines = output.split(separator: "\n").filter { !$0.contains(WordPressInstall.languageWarningMarker) }
                throw HafenError(String(localized: "WordPress’s installer failed (exit code \(Int(result.status))):\n\(String(lines.joined(separator: "\n").suffix(600)))"))
            }

            if output.contains(WordPressInstall.languageWarningMarker) {
                errorMessage = String(localized: "WordPress is installed, but the language pack “\(setup.locale)” couldn’t be downloaded. The site stays in English for now – you can add the language later in WordPress under Settings → General. Details are in the “wordpress-install” log (“Logs” window).")
            }
            log.line(String(localized: "Installation complete."))
            // Erst jetzt gibt es wp-config.php und .htaccess: Umschreiberegeln (Automatik) neu ermitteln.
            do { try await apply() } catch { log.line(error.localizedDescription) }
            project.enabled = true
            return project
        } catch {
            let failed = error is CancelledImport ? nil : error.localizedDescription
            if let failed { log.line(String(localized: "Error: \(failed)")) }
            if let scriptFile { try? fm.removeItem(at: scriptFile) }
            if projectAdded { await delete(project, dropDatabase: true, backupDatabase: false) }
            // Ordner war neu oder leer: wieder entfernen bzw. leeren.
            if folderExisted {
                for item in (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
                    where !(hafenExisted && item == ProjectConfigFile.folderName) {
                    try? fm.removeItem(at: root.appendingPathComponent(item))
                }
            } else {
                try? fm.removeItem(at: root)
            }
            if let failed { errorMessage = String(localized: "WordPress installation failed:\n\(failed)") }
            return nil
        }
    }
}
