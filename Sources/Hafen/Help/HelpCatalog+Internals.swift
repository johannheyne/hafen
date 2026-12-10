// Hilfe-Kapitel „Unter der Haube“: wo alles liegt, die erzeugten Konfigurationen und wie man die Dienste
// von Hand bzw. ganz ohne Hafen betreibt.
// Texte englisch (Quellsprache), Übersetzung in Localizable.strings (Abschnitt „Hilfe – Unter der Haube“).
// Code-Blöcke (.code) werden nicht übersetzt und zeigen das echte Format der erzeugten Dateien bzw. die echten
// Startargumente – Beispielwerte: Projekt „Client“ (client.test) in /Users/you/Sites/client, PHP 8.3.
// HelpCatalogTests vergleicht die Ausschnitte mit den Generatoren (CaddyService, PHPService, ApacheService …).
// Keine Platzhalter und kein Prozentzeichen in den übersetzten Texten (siehe scripts/check-localization.sh).
import Foundation

extension HelpCatalog {
    static func chapterInternals() -> HelpChapter {
        HelpChapter(id: "internals", title: String(localized: "Under the Hood"), topics: [
            internalsOverview(),
            internalsPaths(),
            internalsCaddy(),
            internalsPHP(),
            internalsApache(),
            internalsDatabase(),
            internalsHosts(),
            internalsCertificates(),
            internalsLogs(),
            internalsManualChanges(),
            internalsRunWithoutHafen(),
            internalsOwnSetup(),
        ])
    }

    // MARK: Überblick

    private static func internalsOverview() -> HelpTopic {
        HelpTopic(
            id: .internalsOverview,
            title: String(localized: "What Runs Behind the Scenes"),
            summary: String(localized: "Hafen is not a server of its own: it writes configuration files for well-known open-source programs and starts them. Everything it does, you can read – and do yourself."),
            blocks: [
                .heading(String(localized: "The processes")),
                .paragraph(String(localized: "While the servers are running, Hafen starts these programs as child processes – each with the arguments shown here (paths shortened). The exact commands are in the topic “Running the Services Without Hafen”.")),
                .code(#"""
                caddy run --config …/Hafen/Caddyfile --adapter caddyfile
                php-fpm -F -y …/Hafen/php/8.3/php-fpm.conf -d xdebug.mode=off
                mysqld --no-defaults --datadir=…/Hafen/data-mysql --port=3306 …
                httpd -f …/Hafen/apache/httpd.conf -DFOREGROUND
                mailpit --listen 127.0.0.1:8025 --smtp 127.0.0.1:1025
                """#),
                .paragraph(String(localized: "PHP-FPM runs once per PHP version in use, Apache only while a running project uses it, Mailpit only if it is installed and switched on. With MariaDB the database server is called `mariadbd`. In Activity Monitor PHP-FPM appears as “php-fpm: master process” with several “pool www” workers.")),
                .heading(String(localized: "Ports")),
                .bullet(String(localized: "**Caddy**: 80 and 443 on all network interfaces (connections from other devices are dropped unless you allow them), admin API on localhost port 2019.")),
                .bullet(String(localized: "**PHP-FPM**: 127.0.0.1, port 9000 plus ten times the major plus the minor version – PHP 8.3 uses 9083.")),
                .bullet(String(localized: "**MySQL or MariaDB**: 127.0.0.1 port 3306 (adjustable in Setup) and the socket `run/mysql.sock` in Hafen’s folder.")),
                .bullet(String(localized: "**Apache**: 127.0.0.1 port 8480. **Adminer**: its own Caddy site on 127.0.0.1 port 8090 (adjustable).")),
                .bullet(String(localized: "**Mailpit**: SMTP on 127.0.0.1 port 1025, web inbox on 127.0.0.1 port 8025. **Xdebug**: PHP connects to your editor on 127.0.0.1 port 9003.")),
                .heading(String(localized: "The path of a request")),
                .bullet(String(localized: "The browser asks for `client.test`. The Hafen block in /etc/hosts answers with 127.0.0.1 and ::1 – no DNS server is involved.")),
                .bullet(String(localized: "Caddy accepts the connection on port 443, presents the certificate for the domain from its local certificate authority and picks the project’s site block in the Caddyfile.")),
                .bullet(String(localized: "Caddy delivers static files itself. PHP files go via FastCGI to the PHP-FPM process of the project’s PHP version, together with the project’s PHP settings. For Apache projects Caddy forwards the request to Apache instead, which uses the same PHP-FPM process.")),
                .bullet(String(localized: "PHP connects to the database server with the project’s own user – via the socket (host `localhost`) or via TCP (host `127.0.0.1`).")),
                .heading(String(localized: "What Hafen itself does")),
                .paragraph(String(localized: "Hafen writes configuration files, manages its block in /etc/hosts, starts and stops the processes and restarts a crashed service once. It doesn’t modify the programs and uses no hidden settings – everything is in the files and command-line arguments described in this chapter. When you quit Hafen, all these processes stop; nothing keeps running in the background.")),
                .paragraph(String(localized: "The examples in this chapter use a project “Client” with the domains client.test and www.client.test in /Users/you/Sites/client/public and PHP 8.3, on an Apple silicon Mac. Lines with “…” are shortened.")),
            ],
            related: [.internalsPaths, .internalsCaddy, .internalsRunWithoutHafen, .overview])
    }

    // MARK: Pfade

    private static func internalsPaths() -> HelpTopic {
        HelpTopic(
            id: .internalsPaths,
            title: String(localized: "Where Everything Lives"),
            summary: String(localized: "All files and folders Hafen creates or uses on your Mac – and what each of them is for."),
            blocks: [
                .heading(String(localized: "Hafen’s folder")),
                .paragraph(String(localized: "Everything Hafen generates and stores is in `~/Library/Application Support/Hafen`. The Library folder is hidden in the Finder: choose Go → Go to Folder and enter the path, or click “Show in Finder” in the Logs window.")),
                .code(#"""
                ~/Library/Application Support/Hafen/
                ├── Caddyfile
                ├── apache/httpd.conf
                ├── php/8.3/php-fpm.conf
                ├── php/8.3/php-fpm.pid
                ├── data-mysql/
                ├── data-mariadb/
                ├── mysql-dist/8.4.13.1/bin/
                ├── run/mysql.sock
                ├── run/*.pid
                ├── logs/*.log
                ├── adminer/www/adminer.php
                ├── adminer/www/index.php
                ├── adminer/credentials.json
                ├── adminer/VERSION
                ├── projects.json
                ├── projects.json.bak
                ├── settings.json
                ├── detached-databases.json
                ├── updates.json
                ├── cache/
                └── tmp/
                """#),
                .bullet(String(localized: "**Caddyfile**: configuration of Caddy – one site block per running project, plus Adminer. Generated.")),
                .bullet(String(localized: "**apache/httpd.conf**: configuration of Apache, only if Apache is installed. Generated.")),
                .bullet(String(localized: "**php/X.Y/php-fpm.conf**: configuration of the PHP-FPM process of one PHP version. Generated whenever this version starts. PHP-FPM itself writes php-fpm.pid next to it.")),
                .bullet(String(localized: "**data-mysql** or **data-mariadb**: the database files – your databases. Never edit or copy them while the database server is running.")),
                .bullet(String(localized: "**mysql-dist**: the MySQL program downloaded from Oracle, in a folder named after its version. In its bin folder are the server mysqld and the tools mysql, mysqldump and mysqladmin.")),
                .bullet(String(localized: "**run**: files that only exist while services run – the database socket mysql.sock and the PID files.")),
                .bullet(String(localized: "**logs**: one log file per service.")),
                .bullet(String(localized: "**adminer**: Adminer itself (adminer.php, downloaded), the login wrapper index.php (generated) and credentials.json with the access data for the automatic login. VERSION holds the installed version.")),
                .bullet(String(localized: "**projects.json**: your projects – name, domains, folder, PHP version, settings and database credentials. projects.json.bak is the state before the last save.")),
                .bullet(String(localized: "**settings.json**: the settings from Setup – ports, Mailpit, Xdebug, network access and more.")),
                .bullet(String(localized: "**detached-databases.json**: credentials of databases whose project was removed. **updates.json**: the result of the last update check. **interrupted-task.json** only exists while an installation runs or after it was interrupted.")),
                .bullet(String(localized: "**cache** and **tmp**: downloaded WordPress versions and temporary files of the WordPress import.")),
                .paragraph(String(localized: "Files with passwords (projects.json, detached-databases.json, credentials.json) can only be read by your user.")),
                .heading(String(localized: "Programs from Homebrew")),
                .paragraph(String(localized: "Homebrew installs to `/opt/homebrew` on Apple silicon and to `/usr/local` on Intel Macs. The command `brew --prefix` prints the path on your Mac. Hafen uses these programs and files there:")),
                .code(#"""
                /opt/homebrew/bin/caddy
                /opt/homebrew/opt/php@8.3/sbin/php-fpm
                /opt/homebrew/opt/php@8.3/bin/php
                /opt/homebrew/etc/php/8.3/php.ini
                /opt/homebrew/etc/php/8.3/conf.d/
                /opt/homebrew/opt/httpd/bin/httpd
                /opt/homebrew/etc/httpd/mime.types
                /opt/homebrew/bin/mailpit
                /opt/homebrew/opt/mariadb/bin/mariadbd
                """#),
                .paragraph(String(localized: "PHP comes from the tap shivammathur/php. The newest PHP version is sometimes installed as formula `php` instead of `php@X.Y` – then its path is `opt/php/sbin/php-fpm`; Hafen asks each php-fpm for its actual version. Xdebug comes from the tap shivammathur/extensions and is loaded via an ini file in the conf.d folder of its PHP version.")),
                .paragraph(String(localized: "If `php` is already installed from another tap (e.g. homebrew/core), Homebrew refuses to install `shivammathur/php/php` next to it. When that tap offers the requested version, Hafen runs `brew upgrade php` instead; otherwise `php` has to be uninstalled first.")),
                .heading(String(localized: "Elsewhere on the system")),
                .bullet(String(localized: "**/etc/hosts**: the block between `# BEGIN Hafen` and `# END Hafen` with the domains of all active projects.")),
                .bullet(String(localized: "**~/Library/Application Support/Caddy**: Caddy’s own data – the local certificate authority, the issued certificates and autosave.json, a copy of the configuration loaded last.")),
                .bullet(String(localized: "**Login keychain**: Caddy’s root certificate with a trust setting, after you clicked “Trust…” in Setup.")),
                .bullet(String(localized: "**macOS firewall**: an entry that allows incoming connections for the Caddy program, if you turned on access from the local network while the firewall is on.")),
                .bullet(String(localized: "**Login items**: Hafen itself, if “Open Hafen at login” is on.")),
            ],
            related: [.internalsLogs, .internalsManualChanges, .homebrew, .internalsCertificates])
    }

    // MARK: Caddy

    private static func internalsCaddy() -> HelpTopic {
        HelpTopic(
            id: .internalsCaddy,
            title: String(localized: "The Caddyfile Explained"),
            summary: String(localized: "The Caddyfile tells Caddy which domains to serve, where the files are and where PHP runs. Hafen generates it from your projects."),
            blocks: [
                .paragraph(String(localized: "Path: `~/Library/Application Support/Hafen/Caddyfile`. It contains only the projects currently being served. Here with a Caddy project with HTTPS, an Apache project and Adminer:")),
                .code(#"""
                # Generated by Hafen – changes will be overwritten.
                {
                    admin localhost:2019
                    local_certs
                    skip_install_trust
                    http_port 80
                    https_port 443
                }

                # Client
                client.test, www.client.test {
                    @hafen_lan not remote_ip 127.0.0.0/8 ::1
                    abort @hafen_lan
                    root * "/Users/you/Sites/client/public"
                    encode gzip
                    @hafen_hidden path_regexp hafen_hidden /\.ht
                    respond @hafen_hidden 403
                    php_fastcgi 127.0.0.1:9083 {
                        env PHP_VALUE "memory_limit=512M
                upload_max_filesize=256M
                post_max_size=256M
                max_execution_time=300
                max_input_vars=5000
                display_errors=On"
                    }
                    file_server
                }

                # Shop
                shop.test, www.shop.test {
                    @hafen_lan not remote_ip 127.0.0.0/8 ::1
                    abort @hafen_lan
                    reverse_proxy 127.0.0.1:8480
                }

                # Adminer (database management) – local access only
                http://127.0.0.1:8090 {
                    bind 127.0.0.1
                    root * "/Users/you/Library/Application Support/Hafen/adminer/www"
                    php_fastcgi 127.0.0.1:9083 {
                        env PHP_VALUE "memory_limit=512M
                …
                display_errors=On"
                    }
                    file_server
                }
                """#, caption: "~/Library/Application Support/Hafen/Caddyfile"),
                .heading(String(localized: "Global options")),
                .bullet(String(localized: "`admin localhost:2019`: Caddy’s admin API. The commands `caddy reload` and `caddy stop` use it to talk to the running Caddy.")),
                .bullet(String(localized: "`local_certs`: every certificate comes from Caddy’s own local certificate authority – Caddy never contacts a public one such as Let’s Encrypt.")),
                .bullet(String(localized: "`skip_install_trust`: Caddy doesn’t try to add its root certificate to the system trust store on its own. Hafen does that once, when you click “Trust…”.")),
                .bullet(String(localized: "`http_port` and `https_port`: the standard ports 80 and 443.")),
                .heading(String(localized: "The site block of a project")),
                .bullet(String(localized: "**Address line**: all domains of the project, separated by commas, including multisite domains. With HTTPS, Caddy issues a certificate for each domain and redirects http:// to https://. Without HTTPS, every domain starts with `http://` and Caddy only serves plain HTTP.")),
                .bullet(String(localized: "`@hafen_lan` and `abort`: a matcher for every connection that doesn’t come from this Mac, and the instruction to drop it without an answer. macOS only lets normal users open ports below 1024 on all interfaces, so Caddy has to listen everywhere and filters like this. With “Allow access from the local network”, these two lines are left out.")),
                .bullet(String(localized: "`root`: the document root of the project. `encode gzip` compresses responses.")),
                .bullet(String(localized: "`@hafen_hidden` and `respond … 403`: just like Apache, Caddy never delivers files whose path contains `/.ht`, such as .htaccess or .htpasswd.")),
                .bullet(String(localized: "`php_fastcgi`: passes PHP requests to PHP-FPM of the project’s PHP version, here PHP 8.3 on port 9083. It also sends requests for paths that don’t exist as files to index.php – which is all pretty permalinks need.")),
                .bullet(String(localized: "`env PHP_VALUE`: the project’s PHP settings, one php.ini line per line in a single quoted string – that is why the following lines start at the very beginning of the line. Caddy sends all of them with every request, so projects that share a PHP version never inherit each other’s values.")),
                .bullet(String(localized: "`file_server`: delivers all other files – images, CSS, JavaScript – directly.")),
                .paragraph(String(localized: "Depending on the project, more lines appear: for WordPress in a subfolder and for multisite networks with subdirectories, `rewrite` rules that recreate the .htaccess rules (matchers such as `@wp_front` or `@wpms_files`). If the project’s PHP version is missing, a `respond` with status 502 and an explanation replaces the PHP lines.")),
                .heading(String(localized: "Apache projects")),
                .paragraph(String(localized: "For projects with web server Apache, Caddy stays in front – it handles the domains and HTTPS – and forwards everything with `reverse_proxy` to Apache on 127.0.0.1 port 8480. The original host name is passed on unchanged, and Caddy adds the headers X-Forwarded-For, X-Forwarded-Proto and X-Forwarded-Host.")),
                .heading(String(localized: "Adminer")),
                .paragraph(String(localized: "Adminer has its own site without HTTPS. `bind 127.0.0.1` makes Caddy listen on this port only on this Mac – for ports above 1023 that is allowed. Adminer uses the newest installed PHP version (at least PHP 7.4) with the default PHP settings.")),
                .heading(String(localized: "Checking and reloading by hand")),
                .paragraph(String(localized: "Check the file for errors, then load it into the running Caddy without interrupting it – Hafen does the same after every change:")),
                .code(#"""
                H="$HOME/Library/Application Support/Hafen"
                caddy validate --config "$H/Caddyfile" --adapter caddyfile
                caddy reload --config "$H/Caddyfile" --adapter caddyfile --force
                """#),
                .paragraph(String(localized: "Hafen rewrites the Caddyfile whenever the servers start, a project is saved, started or stopped, or network access is switched – edits by hand only last until then. Homebrew’s own Caddyfile in `/opt/homebrew/etc` is not used.")),
            ],
            related: [.caddy, .webServer, .rewriteRules, .lanAccess, .internalsCertificates, .internalsManualChanges])
    }

    // MARK: PHP-FPM

    private static func internalsPHP() -> HelpTopic {
        HelpTopic(
            id: .internalsPHP,
            title: String(localized: "PHP-FPM Configuration"),
            summary: String(localized: "Every PHP version runs as its own PHP-FPM process with a configuration file generated by Hafen."),
            blocks: [
                .paragraph(String(localized: "Path: `~/Library/Application Support/Hafen/php/8.3/php-fpm.conf` – one folder per PHP version. Hafen writes the file every time this version starts.")),
                .code(#"""
                ; Generated by Hafen – changes will be overwritten.
                [global]
                pid = "/Users/you/Library/Application Support/Hafen/php/8.3/php-fpm.pid"
                error_log = "/Users/you/Library/Application Support/Hafen/logs/php-8.3-fpm.log"
                daemonize = no

                [www]
                listen = 127.0.0.1:9083
                pm = dynamic
                pm.max_children = 10
                pm.start_servers = 2
                pm.min_spare_servers = 1
                pm.max_spare_servers = 4
                catch_workers_output = yes
                clear_env = no
                ; Defaults only (php_*, not php_admin_*), so projects can override them with ini_set()
                ; – e.g. WordPress with WP_DEBUG_LOG → wp-content/debug.log.
                php_flag[log_errors] = on
                php_value[error_log] = "/Users/you/Library/Application Support/Hafen/logs/php-8.3-errors.log"
                php_value[display_errors] = On
                php_value[memory_limit] = 512M
                php_value[upload_max_filesize] = 256M
                php_value[post_max_size] = 256M
                php_value[max_execution_time] = 300
                php_value[max_input_vars] = 5000
                php_admin_value[mysqli.default_socket] = "/Users/you/Library/Application Support/Hafen/run/mysql.sock"
                php_admin_value[pdo_mysql.default_socket] = "/Users/you/Library/Application Support/Hafen/run/mysql.sock"
                php_admin_value[mysql.default_socket] = "/Users/you/Library/Application Support/Hafen/run/mysql.sock"
                php_admin_value[sendmail_path] = "/opt/homebrew/bin/mailpit sendmail -S 127.0.0.1:1025"
                """#, caption: "~/Library/Application Support/Hafen/php/8.3/php-fpm.conf"),
                .heading(String(localized: "What the lines mean")),
                .bullet(String(localized: "`[global]`: the PID file, the log of the PHP-FPM process itself, and `daemonize = no` – PHP-FPM stays in the foreground so Hafen can supervise it.")),
                .bullet(String(localized: "`[www]`: the single pool of this version. `listen` is the FastCGI port Caddy and Apache connect to.")),
                .bullet(String(localized: "`pm` lines: a dynamic number of worker processes – at most 10 requests of this PHP version are handled at the same time, across all projects using it.")),
                .bullet(String(localized: "`catch_workers_output` sends what workers print to the PHP-FPM log. `clear_env = no` passes the environment variables on to PHP.")),
                .bullet(String(localized: "`php_flag` and `php_value`: defaults for all projects of this version. A project’s PHP settings override them per request, applications at runtime with ini_set() – WordPress, for example, sets its own error log with WP_DEBUG_LOG.")),
                .bullet(String(localized: "`php_admin_value`: fixed values scripts can’t change: the database socket as default for mysqli and PDO – that is why `localhost` works as database host – and, with Mailpit on, `sendmail_path`.")),
                .heading(String(localized: "PHP settings per project")),
                .paragraph(String(localized: "The values from a project’s “PHP Settings” are not in this file. Caddy sends them with every request as FastCGI parameter `PHP_VALUE`, Apache with `ProxyFCGISetEnvIf`; they apply to this one request only. That’s why changes take effect without restarting PHP.")),
                .paragraph(String(localized: "Everything Hafen doesn’t set comes from the normal php.ini of the version, for example `/opt/homebrew/etc/php/8.3/php.ini` plus the files in conf.d next to it. Hafen never changes these files. Check which ones are loaded with `php --ini` (using the php of that version).")),
                .heading(String(localized: "Xdebug")),
                .paragraph(String(localized: "Hafen controls Xdebug with command-line options when it starts php-fpm, not through a file. With Xdebug switched on, the command is:")),
                .code(#"""
                "$(brew --prefix)/opt/php@8.3/sbin/php-fpm" -F \
                    -y "$HOME/Library/Application Support/Hafen/php/8.3/php-fpm.conf" \
                    -d xdebug.mode=debug \
                    -d xdebug.start_with_request=trigger \
                    -d xdebug.client_host=127.0.0.1 \
                    -d xdebug.client_port=9003
                """#),
                .paragraph(String(localized: "Switched off (or not installed), only `-d xdebug.mode=off` is passed, so an installed Xdebug costs no speed. `-F` keeps PHP-FPM in the foreground, `-y` names the configuration file.")),
                .heading(String(localized: "Mailpit")),
                .paragraph(String(localized: "With Mailpit on, `sendmail_path` points to Mailpit’s sendmail mode: PHP’s mail() hands every email to `mailpit sendmail`, which delivers it to Mailpit on SMTP port 1025. Without Mailpit the line is missing and PHP uses the system’s sendmail. Mailpit runs with `mailpit --listen 127.0.0.1:8025 --smtp 127.0.0.1:1025` and keeps emails only until it stops.")),
            ],
            related: [.phpSettings, .phpVersion, .xdebug, .mailpit, .internalsManualChanges])
    }

    // MARK: Apache

    private static func internalsApache() -> HelpTopic {
        HelpTopic(
            id: .internalsApache,
            title: String(localized: "Apache Configuration (httpd.conf)"),
            summary: String(localized: "For projects with web server Apache, Hafen generates a complete, self-contained Apache configuration."),
            blocks: [
                .paragraph(String(localized: "Path: `~/Library/Application Support/Hafen/apache/httpd.conf`. Hafen doesn’t use Homebrew’s httpd.conf – Apache is started with `-f` and this file, which contains only what is needed, plus one virtual host per running Apache project. It is written together with the Caddyfile.")),
                .code(#"""
                # Generated by Hafen – changes will be overwritten.
                ServerRoot "/opt/homebrew/opt/httpd"
                LoadModule mpm_event_module lib/httpd/modules/mod_mpm_event.so
                LoadModule authz_core_module lib/httpd/modules/mod_authz_core.so
                …
                LoadModule proxy_fcgi_module lib/httpd/modules/mod_proxy_fcgi.so
                LoadModule log_config_module lib/httpd/modules/mod_log_config.so

                Listen 127.0.0.1:8480
                ServerName localhost
                ServerTokens Prod
                PidFile "/Users/you/Library/Application Support/Hafen/run/httpd.pid"
                DefaultRuntimeDir "/Users/you/Library/Application Support/Hafen/run"
                ErrorLog "/Users/you/Library/Application Support/Hafen/logs/apache-error.log"
                LogLevel warn
                TypesConfig "/opt/homebrew/etc/httpd/mime.types"
                DirectoryIndex index.php index.html index.htm

                <FilesMatch "^\.ht">
                    Require all denied
                </FilesMatch>
                <Directory />
                    AllowOverride None
                    Require all denied
                </Directory>

                # Behind Caddy: pass HTTPS on to PHP ($_SERVER['HTTPS']).
                SetEnvIf X-Forwarded-Proto https HTTPS=on

                # Unknown hosts
                <VirtualHost 127.0.0.1:8480>
                    ServerName hafen-default.invalid
                    Redirect 404 /
                </VirtualHost>

                # Shop
                <VirtualHost 127.0.0.1:8480>
                    ServerName "https://shop.test"
                    ServerAlias "www.shop.test"
                    DocumentRoot "/Users/you/Sites/shop"
                    <Directory "/Users/you/Sites/shop">
                        Options FollowSymLinks
                        AllowOverride All
                        Require all granted
                    </Directory>
                    <FilesMatch "\.php$">
                        SetHandler "proxy:fcgi://127.0.0.1:9083"
                    </FilesMatch>
                    ProxyFCGISetEnvIf "true" PHP_VALUE "memory_limit=512M\nupload_max_filesize=256M\npost_max_size=256M\nmax_execution_time=300\nmax_input_vars=5000\ndisplay_errors=On"
                </VirtualHost>
                """#, caption: "~/Library/Application Support/Hafen/apache/httpd.conf"),
                .bullet(String(localized: "`ServerRoot` and `LoadModule`: Apache from Homebrew with a small set of modules – including rewrite, headers, expires and deflate for .htaccess rules, and proxy_fcgi for PHP.")),
                .bullet(String(localized: "`Listen 127.0.0.1:8480`: Apache is only reachable from this Mac; its requests come from Caddy.")),
                .bullet(String(localized: "`SetEnvIf X-Forwarded-Proto https HTTPS=on`: Caddy talks to Apache unencrypted. This line tells PHP that the original request used HTTPS, so `$_SERVER['HTTPS']` is set.")),
                .bullet(String(localized: "The first virtual host answers requests for unknown host names with 404.")),
                .bullet(String(localized: "`ServerName` contains the scheme for HTTPS projects, so redirects that Apache builds itself (mod_rewrite, missing trailing slashes) lead to https://. Further domains become `ServerAlias`.")),
                .bullet(String(localized: "`AllowOverride All`: Apache reads the project’s .htaccess files – the reason to choose Apache.")),
                .bullet(String(localized: "`SetHandler proxy:fcgi`: PHP files go to the same PHP-FPM process Caddy would use.")),
                .bullet(String(localized: "`ProxyFCGISetEnvIf … PHP_VALUE`: the project’s PHP settings, like `env PHP_VALUE` in the Caddyfile, written in one line.")),
                .paragraph(String(localized: "Before every start or reload, Hafen checks the file; changes are loaded with a graceful restart, without dropping running requests:")),
                .code(#"""
                B="$(brew --prefix)"
                H="$HOME/Library/Application Support/Hafen"
                "$B/opt/httpd/bin/httpd" -t -f "$H/apache/httpd.conf"
                "$B/opt/httpd/bin/httpd" -f "$H/apache/httpd.conf" -k graceful
                """#),
                .paragraph(String(localized: "There is no access log; errors go to apache-error.log, Apache’s other output to the log “apache”. Rules for a single project belong in its .htaccess – Hafen never touches it.")),
            ],
            related: [.apache, .webServer, .internalsCaddy, .internalsPHP])
    }

    // MARK: Datenbank

    private static func internalsDatabase() -> HelpTopic {
        HelpTopic(
            id: .internalsDatabase,
            title: String(localized: "The Database Server by Hand"),
            summary: String(localized: "MySQL or MariaDB runs with command-line arguments only – there is no my.cnf. With the same arguments and the client programs you can work with it directly."),
            blocks: [
                .heading(String(localized: "How Hafen starts the server")),
                .code(#"""
                H="$HOME/Library/Application Support/Hafen"
                "$H/mysql-dist/8.4.13.1/bin/mysqld" \
                    --no-defaults \
                    --basedir="$H/mysql-dist/8.4.13.1" \
                    --datadir="$H/data-mysql" \
                    --socket="$H/run/mysql.sock" \
                    --port=3306 \
                    --bind-address=127.0.0.1 \
                    --pid-file="$H/run/database-server.pid" \
                    --character-set-server=utf8mb4 \
                    --collation-server=utf8mb4_unicode_ci \
                    --max-allowed-packet=256M \
                    --mysqlx=OFF \
                    --mysql-native-password=ON
                """#),
                .paragraph(String(localized: "8.4.13.1 stands for the installed version – use the name of the folder in mysql-dist.")),
                .bullet(String(localized: "`--no-defaults`: no my.cnf is read – neither /etc/my.cnf nor one from Homebrew. These arguments are the complete configuration. Changes with SET GLOBAL only last until the next start.")),
                .bullet(String(localized: "`--datadir`: the databases. MySQL uses data-mysql, MariaDB data-mariadb. On the first start Hafen creates the folder with `mysqld --initialize-insecure` or `mariadb-install-db`; the user root@localhost has no password.")),
                .bullet(String(localized: "`--socket` and `--bind-address=127.0.0.1`: reachable only from this Mac – via the socket or via TCP on 127.0.0.1 and the port from Setup.")),
                .bullet(String(localized: "utf8mb4 with the collation utf8mb4_unicode_ci is the default for new databases. `--max-allowed-packet=256M` allows large rows, for example when importing.")),
                .bullet(String(localized: "MySQL only: `--mysqlx=OFF` turns off the X protocol (port 33060). `--mysql-native-password=ON` enables the older password method Hafen uses for project users, so older PHP versions can connect too.")),
                .bullet(String(localized: "MariaDB: the server is `$B/opt/mariadb/bin/mariadbd` (B is the Homebrew prefix) with `--basedir` set to `$B/opt/mariadb`, the data folder data-mariadb and without the last two options.")),
                .heading(String(localized: "Connecting by hand")),
                .paragraph(String(localized: "The client programs are next to the server in the same bin folder (for MariaDB: mariadb, mariadb-dump and mariadb-admin). As root via the socket, or as a project user via TCP like a database app would:")),
                .code(#"""
                H="$HOME/Library/Application Support/Hafen"
                M="$H/mysql-dist/8.4.13.1/bin"
                "$M/mysql" --no-defaults -uroot --socket="$H/run/mysql.sock"
                "$M/mysql" --no-defaults -h 127.0.0.1 -P 3306 -u client -p client
                """#),
                .heading(String(localized: "Export and import")),
                .paragraph(String(localized: "“Export…” and “Import…” in Hafen run these commands (with the variables from above):")),
                .code(#"""
                "$M/mysqldump" --no-defaults -uroot --socket="$H/run/mysql.sock" \
                    --single-transaction --routines --triggers --events \
                    --default-character-set=utf8mb4 client | gzip -c > client.sql.gz

                gzip -dc client.sql.gz | "$M/mysql" --no-defaults -uroot --socket="$H/run/mysql.sock" \
                    --default-character-set=utf8mb4 --max-allowed-packet=256M client
                """#),
                .paragraph(String(localized: "The dump contains no CREATE DATABASE, so you can import it into any existing database. “Empty Database and Import” first drops the database and creates it again – the users and their rights stay:")),
                .code(#"""
                DROP DATABASE IF EXISTS `client`;
                CREATE DATABASE `client` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
                """#),
                .heading(String(localized: "Database and user of a project")),
                .paragraph(String(localized: "“Create new database + user” runs this SQL. The user exists twice – for connections via the socket (localhost) and via TCP (127.0.0.1). With MariaDB it says `IDENTIFIED BY` without the password method.")),
                .code(#"""
                CREATE DATABASE IF NOT EXISTS `client` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
                CREATE USER IF NOT EXISTS 'client'@'localhost' IDENTIFIED WITH mysql_native_password BY '…';
                GRANT ALL PRIVILEGES ON `client`.* TO 'client'@'localhost';
                CREATE USER IF NOT EXISTS 'client'@'127.0.0.1' IDENTIFIED WITH mysql_native_password BY '…';
                GRANT ALL PRIVILEGES ON `client`.* TO 'client'@'127.0.0.1';
                FLUSH PRIVILEGES;
                """#),
                .heading(String(localized: "Stopping")),
                .code(#"""
                "$M/mysqladmin" --no-defaults -uroot --socket="$H/run/mysql.sock" shutdown
                """#),
                .paragraph(String(localized: "Never copy or edit the data folder while the server is running. To move databases to another server, export and import them – the data folders of MySQL and MariaDB are not compatible with each other.")),
            ],
            related: [.databaseServer, .databaseCredentials, .databaseExport, .databaseImport, .databasePort])
    }

    // MARK: /etc/hosts

    private static func internalsHosts() -> HelpTopic {
        HelpTopic(
            id: .internalsHosts,
            title: String(localized: "/etc/hosts by Hand"),
            summary: String(localized: "Hafen’s domains are an ordinary block of lines in /etc/hosts that you can read, change or remove."),
            blocks: [
                .code(#"""
                ##
                # Host Database
                …
                127.0.0.1       localhost
                ::1             localhost

                # BEGIN Hafen
                127.0.0.1       client.test
                ::1             client.test
                127.0.0.1       www.client.test
                ::1             www.client.test
                # END Hafen
                """#, caption: "/etc/hosts"),
                .paragraph(String(localized: "Each domain of an active project gets two lines, one for IPv4 and one for IPv6, sorted alphabetically. Whenever the list of domains changes, Hafen rewrites the whole block with administrator rights and then flushes the DNS cache. Lines outside the block are never touched.")),
                .paragraph(String(localized: "Changes inside the block are overwritten the next time Hafen writes it. Put your own entries outside the block.")),
                .heading(String(localized: "Editing by hand")),
                .paragraph(String(localized: "Open the file with administrator rights, save it, then flush the DNS cache:")),
                .code(#"""
                sudo nano /etc/hosts
                sudo dscacheutil -flushcache
                sudo killall -HUP mDNSResponder
                """#),
                .paragraph(String(localized: "To remove Hafen’s domains, delete everything from `# BEGIN Hafen` to `# END Hafen`. As long as Hafen still has active projects, it writes the block again at the next start – deactivate or delete those projects in Hafen if they should stay gone.")),
                .paragraph(String(localized: "To keep using the domains without Hafen, simply leave the block in place – it works on its own. Hafen only removes entries when you deactivate or delete projects.")),
            ],
            related: [.hostsFile, .domains, .projectActive, .internalsOwnSetup])
    }

    // MARK: Zertifikate

    private static func internalsCertificates() -> HelpTopic {
        HelpTopic(
            id: .internalsCertificates,
            title: String(localized: "Certificates and Trust by Hand"),
            summary: String(localized: "The local HTTPS certificates belong to Caddy, not to Hafen. Hafen only marks Caddy’s root certificate as trusted."),
            blocks: [
                .paragraph(String(localized: "Caddy keeps its certificate authority in its own data folder:")),
                .code(#"""
                ~/Library/Application Support/Caddy/
                ├── pki/authorities/local/root.crt
                ├── pki/authorities/local/root.key
                ├── pki/authorities/local/intermediate.crt
                ├── pki/authorities/local/intermediate.key
                ├── certificates/local/client.test/
                └── autosave.json
                """#),
                .bullet(String(localized: "**root.crt** and **root.key**: the root certificate “Caddy Local Authority - YEAR ECC Root”, valid for ten years. Only this one has to be trusted.")),
                .bullet(String(localized: "**intermediate.crt** and **intermediate.key**: an intermediate certificate, valid for a few days and renewed by Caddy automatically. It signs the website certificates.")),
                .bullet(String(localized: "**certificates/local**: one folder per domain with certificate and key, also renewed automatically.")),
                .paragraph(String(localized: "Keep the .key files private: anyone who has them can create certificates your Mac trusts.")),
                .heading(String(localized: "What “Trust…” does")),
                .code(#"""
                security add-trusted-cert -r trustRoot \
                    -k ~/Library/Keychains/login.keychain-db \
                    ~/Library/Application\ Support/Caddy/pki/authorities/local/root.crt
                """#),
                .paragraph(String(localized: "This adds the root certificate to your login keychain with a trust setting for your user; macOS asks for your password. The certificate is then listed in Keychain Access under “login” as “Always Trust”. Firefox may use its own certificate store – if it still warns, import root.crt in its certificate settings under “Authorities”.")),
                .heading(String(localized: "Undoing it")),
                .code(#"""
                security remove-trusted-cert ~/Library/Application\ Support/Caddy/pki/authorities/local/root.crt
                security delete-certificate -c "Caddy Local Authority - 2026 ECC Root" ~/Library/Keychains/login.keychain-db
                """#),
                .paragraph(String(localized: "The first command removes the trust setting, the second deletes the certificate from the keychain – use the exact name shown in Keychain Access. You can also delete it there by hand. Deleting the whole Caddy folder discards the certificate authority; Caddy creates a new one at its next start, which then has to be trusted again.")),
            ],
            related: [.certificate, .https, .internalsOwnSetup])
    }

    // MARK: Logs

    private static func internalsLogs() -> HelpTopic {
        HelpTopic(
            id: .internalsLogs,
            title: String(localized: "Log and PID Files"),
            summary: String(localized: "Every service writes to its own file in the logs folder. PID files in the run folder record which processes belong to Hafen."),
            blocks: [
                .code(#"""
                ~/Library/Application Support/Hafen/logs/
                ├── caddy.log
                ├── database.log
                ├── database-init.log
                ├── database-upgrade.log
                ├── php-8.3.log
                ├── php-8.3-fpm.log
                ├── php-8.3-errors.log
                ├── apache.log
                ├── apache-error.log
                ├── mailpit.log
                ├── bonjour.log
                ├── wpress-import.log
                └── wordpress-install.log
                """#),
                .bullet(String(localized: "**caddy**, **database**, **php-X.Y**, **apache**, **mailpit**: everything the program prints. Hafen adds a line with date and service name at every start.")),
                .bullet(String(localized: "**php-X.Y-fpm**: the log of the PHP-FPM process itself (`error_log` in the global section), including output of its workers.")),
                .bullet(String(localized: "**php-X.Y-errors**: PHP errors of your projects (`php_value[error_log]`), unless the application sets its own log file.")),
                .bullet(String(localized: "**apache-error**: Apache’s ErrorLog. No access log is written.")),
                .bullet(String(localized: "**database-init** and **database-upgrade**: output when the data folder is created and after a MariaDB update.")),
                .bullet(String(localized: "**bonjour**, **wpress-import** and **wordpress-install**: announcing .local domains, the WordPress import and the installation of a new WordPress.")),
                .paragraph(String(localized: "Follow a log live in Terminal:")),
                .code(#"""
                tail -f "$HOME/Library/Application Support/Hafen/logs/php-8.3-errors.log"
                """#),
                .paragraph(String(localized: "Hafen opens the logs in append mode, so emptying them while services are running is safe. It trims them to the maximum size set in Setup.")),
                .heading(String(localized: "PID files")),
                .code(#"""
                ~/Library/Application Support/Hafen/run/
                ├── caddy.pid
                ├── php-8.3.pid
                ├── database.pid
                ├── database-server.pid
                ├── apache.pid
                ├── httpd.pid
                ├── mailpit.pid
                └── mysql.sock
                """#),
                .paragraph(String(localized: "Hafen writes a PID file with the process ID for each service it starts and deletes it when the service ends. database-server.pid and httpd.pid are written by the database server and Apache themselves; PHP-FPM keeps its own in php/X.Y/php-fpm.pid.")),
                .paragraph(String(localized: "When Hafen launches, it ends every process still listed in a PID file in run – for example after the app crashed – and deletes the files. That also applies to a database server or Apache you started yourself with Hafen’s configuration, because they write their PID files there.")),
            ],
            related: [.logs, .logLimit, .serviceStatus, .internalsRunWithoutHafen])
    }

    // MARK: Von Hand ändern

    private static func internalsManualChanges() -> HelpTopic {
        HelpTopic(
            id: .internalsManualChanges,
            title: String(localized: "Changing Things by Hand"),
            summary: String(localized: "Some files are regenerated by Hafen – changes there are lost. Others belong to you and are never touched."),
            blocks: [
                .heading(String(localized: "Overwritten by Hafen")),
                .bullet(String(localized: "**Caddyfile** and **apache/httpd.conf**: at every start of the servers, when a project is saved, started or stopped, when network access is switched and when a PHP version is installed while the servers run.")),
                .bullet(String(localized: "**php/X.Y/php-fpm.conf**: whenever this PHP version starts – with the servers, when Xdebug or Mailpit is switched and after updates.")),
                .bullet(String(localized: "**adminer/www/index.php**: at every start of the servers. **adminer/credentials.json**: whenever you open Adminer from Hafen.")),
                .bullet(String(localized: "**The Hafen block in /etc/hosts**: whenever the list of domains changes.")),
                .bullet(String(localized: "**projects.json** and **settings.json**: whenever you change something in Hafen.")),
                .paragraph(String(localized: "Editing these files is fine for a quick test – for example a Caddy directive followed by `caddy reload` – but the change disappears the next time Hafen writes the file. Make lasting changes with the settings in Hafen.")),
                .heading(String(localized: "Yours – never changed by Hafen")),
                .bullet(String(localized: "**php.ini and conf.d of each PHP version** (in `etc/php/X.Y` of the Homebrew prefix): the place for lasting PHP settings Hafen doesn’t set itself, such as date.timezone, OPcache or additional extensions. Restart the servers afterwards. The values Hafen sets – the project PHP settings, error_log, log_errors, the database sockets and sendmail_path – always win.")),
                .bullet(String(localized: "**.user.ini** in a project’s document root: PHP-FPM reads it for Caddy and Apache projects alike – useful for per-project PHP values Hafen doesn’t offer. PHP rereads it after up to five minutes.")),
                .bullet(String(localized: "**.htaccess** of Apache projects: redirects, password protection and rewrite rules per project.")),
                .bullet(String(localized: "**wp-config.php** and all other project files.")),
                .bullet(String(localized: "**Your databases**: tables, data and users – unless you delete a project together with its database.")),
                .bullet(String(localized: "**Everything outside the Hafen block in /etc/hosts**, Caddy’s certificate folder and the keychain.")),
                .heading(String(localized: "Editing projects.json")),
                .paragraph(String(localized: "projects.json is plain JSON. Quit Hafen first: it reads the file only at launch and overwrites it when saving. Missing optional keys get their default values. If the file can’t be read, Hafen sets it aside as projects.broken-….json and loads projects.json.bak instead. One entry looks like this:")),
                .code(#"""
                [
                  {
                    "backend" : "caddy",
                    "database" : {
                      "name" : "client",
                      "password" : "…",
                      "user" : "client"
                    },
                    "documentRoot" : "/Users/you/Sites/client/public",
                    "domains" : [
                      "client.test",
                      "www.client.test"
                    ],
                    "enabled" : true,
                    "https" : true,
                    "id" : "6C13F066-4A94-4578-9C5F-2E1B5AFD57EB",
                    "name" : "Client",
                    "php" : {
                      "displayErrors" : true,
                      "maxExecutionTime" : 300,
                      "maxInputVars" : 5000,
                      "memoryLimit" : "512M",
                      "uploadMaxSize" : "256M"
                    },
                    "phpVersion" : "8.3",
                    "rewriteMode" : "automatic"
                  }
                ]
                """#, caption: "~/Library/Application Support/Hafen/projects.json"),
                .paragraph(String(localized: "`backend` is caddy or apache. Further optional keys: `group` (list folder), `startWithAll` (true or false) and `multisiteDomains`.")),
            ],
            related: [.internalsCaddy, .internalsPHP, .internalsApache, .phpSettings, .rewriteRules])
    }

    // MARK: Ohne Hafen

    private static func internalsRunWithoutHafen() -> HelpTopic {
        HelpTopic(
            id: .internalsRunWithoutHafen,
            title: String(localized: "Running the Services Without Hafen"),
            summary: String(localized: "With the generated files you can start every service yourself – exactly as Hafen does. Useful for troubleshooting, or to keep working without Hafen."),
            blocks: [
                .paragraph(String(localized: "Quit Hafen first: that stops all services, and the ports have to be free. The commands use two variables – enter these lines first in every Terminal window:")),
                .code(#"""
                H="$HOME/Library/Application Support/Hafen"
                B="$(brew --prefix)"
                """#),
                .paragraph(String(localized: "Start the services in this order. A trailing `&` runs the program in the background of the Terminal window.")),
                .heading(String(localized: "1. Database server")),
                .code(#"""
                "$H/mysql-dist/8.4.13.1/bin/mysqld" --no-defaults \
                    --basedir="$H/mysql-dist/8.4.13.1" --datadir="$H/data-mysql" \
                    --socket="$H/run/mysql.sock" --port=3306 --bind-address=127.0.0.1 \
                    --pid-file="$H/run/database-server.pid" \
                    --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci \
                    --max-allowed-packet=256M --mysqlx=OFF --mysql-native-password=ON &

                "$H/mysql-dist/8.4.13.1/bin/mysqladmin" --no-defaults -uroot --socket="$H/run/mysql.sock" shutdown
                """#),
                .paragraph(String(localized: "Use the folder name in mysql-dist instead of 8.4.13.1, and the port from Setup. The last line stops the server again. MariaDB: see “The Database Server by Hand”.")),
                .heading(String(localized: "2. PHP-FPM, once per PHP version")),
                .code(#"""
                "$B/opt/php@8.3/sbin/php-fpm" -F -y "$H/php/8.3/php-fpm.conf" -d xdebug.mode=off &

                kill "$(cat "$H/php/8.3/php-fpm.pid")"
                """#),
                .paragraph(String(localized: "Start one for each PHP version your projects use; the configuration of each version is in its own folder in php. For Xdebug, replace `-d xdebug.mode=off` with the four options from “PHP-FPM Configuration”. The kill line stops it.")),
                .heading(String(localized: "3. Apache, if a project uses it")),
                .code(#"""
                "$B/opt/httpd/bin/httpd" -f "$H/apache/httpd.conf" -k start
                "$B/opt/httpd/bin/httpd" -f "$H/apache/httpd.conf" -k stop
                """#),
                .paragraph(String(localized: "Hafen runs Apache in the foreground with `-DFOREGROUND`; `-k start` starts it in the background instead.")),
                .heading(String(localized: "4. Mailpit, if you use it")),
                .code(#"""
                "$B/bin/mailpit" --listen 127.0.0.1:8025 --smtp 127.0.0.1:1025 &
                """#),
                .heading(String(localized: "5. Caddy")),
                .code(#"""
                "$B/bin/caddy" start --config "$H/Caddyfile" --adapter caddyfile
                "$B/bin/caddy" reload --config "$H/Caddyfile" --adapter caddyfile
                "$B/bin/caddy" stop
                """#),
                .paragraph(String(localized: "`caddy start` runs Caddy in the background, `caddy run` – as Hafen does – in the foreground. `reload` applies changes to the Caddyfile, `stop` ends Caddy. Caddy uses the same certificate authority as before, so the certificates stay trusted. /etc/hosts needs nothing: the Hafen block is still there.")),
                .heading(String(localized: "Good to know")),
                .bullet(String(localized: "Programs started with `&` end when you close the Terminal window. Put `nohup` in front, or set up a launchd agent, for services that should keep running.")),
                .bullet(String(localized: "The Caddyfile and httpd.conf contain the projects that were running at the last start in Hafen. From now on you maintain them yourself – for a new project, copy a site block, add the domain to /etc/hosts and reload Caddy.")),
                .bullet(String(localized: "PHP-FPM and Apache keep writing to the log files from their configuration. Caddy, the database server and Mailpit print to the Terminal window instead of the logs folder.")),
                .bullet(String(localized: "Before you open Hafen again, stop everything you started by hand. Hafen needs the ports, and at launch it ends processes whose PID files are in the run folder.")),
            ],
            related: [.internalsOwnSetup, .internalsDatabase, .internalsPHP, .internalsLogs])
    }

    // MARK: Eigenes Setup

    private static func internalsOwnSetup() -> HelpTopic {
        HelpTopic(
            id: .internalsOwnSetup,
            title: String(localized: "Moving to Your Own Setup"),
            summary: String(localized: "Hafen doesn’t lock you in: projects, databases and configuration can be taken over into a setup you run yourself – or removed completely."),
            blocks: [
                .heading(String(localized: "With Homebrew services")),
                .paragraph(String(localized: "`brew services` registers Homebrew programs as background services that start again after a restart. They use Homebrew’s own configuration files, not Hafen’s, so a few things need adjusting:")),
                .bullet(String(localized: "**Caddy** reads `etc/Caddyfile` in the Homebrew prefix – copy Hafen’s Caddyfile there. The service keeps its data in `var/lib/caddy` and therefore creates a new certificate authority: trust its root.crt from `var/lib/caddy/pki/authorities/local` with the command from “Certificates and Trust by Hand”.")),
                .bullet(String(localized: "**PHP** reads `etc/php/X.Y/php-fpm.conf` and the pool file `php-fpm.d/www.conf`, which listens on 127.0.0.1 port 9000 for every version. Change `listen` to the port in your Caddyfile (for example 127.0.0.1:9083) and take over the php_value and php_admin_value lines you need.")),
                .bullet(String(localized: "**Apache** reads `etc/httpd/httpd.conf` and listens on port 8080. Replace it with Hafen’s httpd.conf, and change PidFile, DefaultRuntimeDir and ErrorLog if Hafen’s folder is going away.")),
                .bullet(String(localized: "**Mailpit** as a service listens on all network interfaces, so other devices can reach it. Hafen limits it to 127.0.0.1.")),
                .code(#"""
                brew services start caddy
                brew services start php@8.3
                brew services start httpd
                brew services start mailpit
                brew services list
                """#),
                .paragraph(String(localized: "The MySQL build from Oracle has no Homebrew service. Start it as shown in “Running the Services Without Hafen”, or install `mysql@8.4` with Homebrew and move the databases over by exporting and importing them.")),
                .heading(String(localized: "Taking the databases along")),
                .bullet(String(localized: "Export every project database – with “Export…” in Hafen or with mysqldump – and import it on the new server.")),
                .bullet(String(localized: "Create the users again with the credentials from the projects (CREATE USER and GRANT, see “The Database Server by Hand”), so wp-config.php and similar files keep working – or enter new credentials there.")),
                .bullet(String(localized: "`localhost` as database host only works if PHP knows the server’s socket – Hafen set it in its php-fpm.conf. Set mysqli.default_socket and pdo_mysql.default_socket in php.ini, or use 127.0.0.1 and the port as host.")),
                .heading(String(localized: "What else stays on the Mac")),
                .bullet(String(localized: "**/etc/hosts**: the Hafen block keeps working without Hafen. Remove it once you no longer need the domains.")),
                .bullet(String(localized: "**Certificate**: keep the trust as long as you use Caddy’s certificate authority, otherwise undo it.")),
                .bullet(String(localized: "**Firewall**: an entry for Caddy may remain in System Settings under Network → Firewall → Options.")),
                .bullet(String(localized: "**Login item**: turn off “Open Hafen at login” before deleting the app, or remove Hafen in System Settings under General → Login Items.")),
                .heading(String(localized: "Removing everything")),
                .paragraph(String(localized: "Export your databases first. Then uninstall the components and delete the folders – your project folders are not affected:")),
                .code(#"""
                brew uninstall caddy httpd mailpit mariadb
                brew uninstall shivammathur/php/php@8.3 shivammathur/extensions/xdebug@8.3
                brew untap shivammathur/extensions shivammathur/php
                rm -rf "$HOME/Library/Application Support/Hafen"
                rm -rf "$HOME/Library/Application Support/Caddy"
                """#),
                .paragraph(String(localized: "Only list what is actually installed and isn’t needed by other programs (`brew list` shows what is installed). The rm commands irrevocably delete the database files, logs and the certificate authority. Homebrew itself stays – it has its own uninstall script on brew.sh.")),
            ],
            related: [.internalsRunWithoutHafen, .internalsCertificates, .internalsHosts, .uninstallComponents, .databaseExport])
    }
}
