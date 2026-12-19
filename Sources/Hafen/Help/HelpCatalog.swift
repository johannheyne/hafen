// Inhalt der Hilfe: Kapitel und Themen (Info-Buttons und Hilfefenster nutzen dieselben Texte).
// Texte englisch (Quellsprache); die deutsche Übersetzung steht in Localizable.strings im Abschnitt „Hilfe“.
// Keine Platzhalter und kein Prozentzeichen in Hilfetexten (siehe scripts/check-localization.sh).
import Foundation

extension HelpTopic {
    /// Stabile Kennung eines Themas (auch für die Info-Buttons in den Ansichten).
    enum ID: String, CaseIterable, Hashable {
        case overview
        case firstSetup
        case firstProject
        case usingHelp
        case sidebar
        case projectName
        case listFolder
        case domains
        case documentRoot
        case phpVersion
        case https
        case webServer
        case rewriteRules
        case multisiteDomains
        case projectDatabase
        case projectActive
        case startWithAll
        case startStopProject
        case projectURLs
        case deleteProject
        case phpSettings
        case memoryLimit
        case uploadSize
        case maxRuntime
        case maxInputVars
        case displayErrors
        case xdebug
        case databaseServer
        case databaseCredentials
        case databaseExport
        case databaseImport
        case adminer
        case unassignedDatabases
        case databasePort
        case adminerPort
        case startAll
        case autoStart
        case startAllDefault
        case serviceStatus
        case menuBar
        case launchAtLogin
        case certificate
        case hostsFile
        case lanAccess
        case firewall
        case bonjour
        case homebrew
        case caddy
        case apache
        case mailpit
        case phpVersions
        case updates
        case uninstallComponents
        case interruptedTasks
        case wpressImport
        case wpressBackup
        case wpressTarget
        case wordpressInstall
        case logs
        case logLimit
        case internalsOverview
        case internalsPaths
        case internalsCaddy
        case internalsPHP
        case internalsApache
        case internalsDatabase
        case internalsHosts
        case internalsCertificates
        case internalsLogs
        case internalsManualChanges
        case internalsRunWithoutHafen
        case internalsOwnSetup
    }
}

extension HelpCatalog {
    /// Alle Kapitel in der Reihenfolge des Inhaltsverzeichnisses.
    static func makeChapters() -> [HelpChapter] {
        [chapterGettingStarted(), chapterProjects(), chapterPhp(), chapterDatabases(), chapterServers(), chapterNetwork(), chapterComponents(), chapterWordpress(), chapterLogs(), chapterInternals()]
    }

    private static func chapterGettingStarted() -> HelpChapter {
        HelpChapter(id: "gettingStarted", title: String(localized: "Getting Started"), topics: [
            HelpTopic(
                id: .overview,
                title: String(localized: "What Is Hafen?"),
                summary: String(localized: "Hafen runs local PHP websites on your Mac – each project with its own domain, PHP version, database and, if you like, HTTPS."),
                blocks: [
                    .heading(String(localized: "The components")),
                    .bullet(String(localized: "**Caddy** is the web server in front: it receives every request on ports 80 and 443, takes care of the local HTTPS certificates and passes PHP files to PHP-FPM.")),
                    .bullet(String(localized: "**PHP-FPM** runs once per PHP version you use. Several PHP versions can run side by side.")),
                    .bullet(String(localized: "**MySQL 8.4** or **MariaDB** stores the databases. It only listens on this Mac (127.0.0.1 and a local socket).")),
                    .bullet(String(localized: "Optional: **Adminer** for managing databases in the browser, **Mailpit** for catching emails, **Apache** for projects that need .htaccess files, and **Xdebug** for debugging.")),
                    .heading(String(localized: "How it fits together")),
                    .paragraph(String(localized: "Hafen writes the project domains into the system file /etc/hosts so they point to this Mac, generates the configuration for Caddy, PHP-FPM and Apache, and starts all services as child processes. When you quit Hafen, all servers stop. Closing the main window does not stop them – Hafen keeps running and stays reachable via the menu bar icon or the Dock.")),
                    .paragraph(String(localized: "Your project files stay where they are. Hafen keeps its own data – project list, settings, generated configuration, logs and the database files – in `~/Library/Application Support/Hafen`.")),
                ],
                related: [.firstSetup, .firstProject, .usingHelp, .internalsOverview]),
            HelpTopic(
                id: .firstSetup,
                title: String(localized: "Initial Setup"),
                summary: String(localized: "Before the first project, Hafen needs a few components. Setup opens automatically as long as something required is missing."),
                blocks: [
                    .paragraph(String(localized: "Open Setup at any time with the gear button in the toolbar of the main window.")),
                    .heading(String(localized: "Required")),
                    .bullet(String(localized: "**Homebrew** – the package manager Hafen uses to install Caddy, PHP and other components. If it is missing, Hafen offers to install it.")),
                    .bullet(String(localized: "**Caddy** – the web server.")),
                    .bullet(String(localized: "**A database server** – MySQL is recommended. One is enough.")),
                    .bullet(String(localized: "**At least one PHP version.**")),
                    .heading(String(localized: "After the first start")),
                    .paragraph(String(localized: "Caddy creates its local certificate authority the first time the servers start with an HTTPS project. Then click “Trust…” in Setup under “HTTPS” once, so browsers accept the local certificates without warnings.")),
                    .heading(String(localized: "Optional")),
                    .paragraph(String(localized: "Adminer, Mailpit, Apache and Xdebug can be added later at any time. Installations show their progress in a window; Hafen is locked until they finish.")),
                ],
                related: [.homebrew, .databaseServer, .phpVersions, .certificate, .firstProject]),
            HelpTopic(
                id: .firstProject,
                title: String(localized: "Your First Project"),
                summary: String(localized: "A project connects a folder on your Mac with one or more local domains."),
                blocks: [
                    .bullet(String(localized: "Click “+” (“New Project”) in the toolbar.")),
                    .bullet(String(localized: "Click “Choose…” next to “Folder (Document Root)” and select the folder the website is served from. If the name is still empty, Hafen suggests a name and a domain ending in .test from the folder name.")),
                    .bullet(String(localized: "Choose the PHP version and, if needed, “Create new database + user”.")),
                    .bullet(String(localized: "Click “Create”. macOS asks for your administrator password because Hafen adds the domain to /etc/hosts.")),
                    .bullet(String(localized: "Click “Start” in the toolbar, then “Open in Browser”.")),
                    .paragraph(String(localized: "The database credentials are shown in the project under “Database” – enter them in your application’s configuration (for WordPress: wp-config.php). To bring an existing WordPress site over or to start a fresh one, choose “WordPress backup (.wpress)” or “New WordPress installation” under “Start with” at the top of the dialog.")),
                ],
                related: [.domains, .documentRoot, .projectDatabase, .databaseCredentials, .wpressImport, .wordpressInstall]),
            HelpTopic(
                id: .usingHelp,
                title: String(localized: "Using This Help"),
                summary: String(localized: "Hafen explains every setting right where it is – with small info buttons – and in this help window."),
                blocks: [
                    .heading(String(localized: "Info buttons")),
                    .paragraph(String(localized: "When info buttons are on, an ⓘ symbol appears next to settings and important controls. Click it to read what the option does; “Open in Help” shows the same topic here.")),
                    .paragraph(String(localized: "Turn them on or off in the “Help” menu (“Show Info Buttons”), with the button in the toolbar of this window, or in Setup under “General”. They are off by default.")),
                    .heading(String(localized: "Opening the help")),
                    .paragraph(String(localized: "Choose “Hafen Help” in the “Help” menu (⌘?) or click the question mark in the toolbar of the main window.")),
                    .heading(String(localized: "Searching")),
                    .paragraph(String(localized: "The search field above the table of contents searches titles and text of all topics. Upper and lower case and accents are ignored; with several words, all of them must appear.")),
                ],
                related: [.overview]),
        ])
    }

    private static func chapterProjects() -> HelpChapter {
        HelpChapter(id: "projects", title: String(localized: "Projects"), topics: [
            HelpTopic(
                id: .sidebar,
                title: String(localized: "Project List"),
                summary: String(localized: "The sidebar of the main window lists all projects, sorted into folders if you use them."),
                blocks: [
                    .heading(String(localized: "Status dot")),
                    .bullet(String(localized: "Green: the project is being served.")),
                    .bullet(String(localized: "Pale: the project is active but not running (servers stopped or project stopped individually).")),
                    .bullet(String(localized: "Orange: the project’s PHP version is not installed.")),
                    .bullet(String(localized: "Gray and dimmed: the project is inactive.")),
                    .paragraph(String(localized: "A lightning icon marks projects and folders that deviate from the default for “Start All Servers”. The labels on the right show the web server and the PHP version.")),
                    .heading(String(localized: "Search")),
                    .paragraph(String(localized: "“Search projects” looks at name, domains, folder path, list folder, PHP version, web server and database name. With several words, all of them must match. The “+” button next to the search field creates a new project.")),
                    .heading(String(localized: "Right-click")),
                    .paragraph(String(localized: "The context menu of a project starts or stops it, sets “On Start All”, moves it to a folder and opens the editor. The context menu of a folder offers the same for all its projects, plus rename, move and dissolve.")),
                    .paragraph(String(localized: "“Show in List” in the context menu hides or shows the status dot, the web server and the PHP version for all projects.")),
                    .heading(String(localized: "Overview")),
                    .paragraph(String(localized: "“Overview” at the top of the list shows the start page with the Hafen version and the most important actions: new project, databases, mail, logs and Setup. They work exactly like the buttons in the toolbar.")),
                    .paragraph(String(localized: "To return to the overview, click “Overview”, press Esc in the list or Command-click the selected project. Hafen remembers the selected project – or the overview – and restores it at the next start.")),
                ],
                related: [.listFolder, .startWithAll, .startStopProject]),
            HelpTopic(
                id: .projectName,
                title: String(localized: "Project Name"),
                summary: String(localized: "The name shown in the sidebar, the menu bar and the window title."),
                blocks: [
                    .paragraph(String(localized: "The name is required but can be changed at any time; it has no effect on files or domains.")),
                    .paragraph(String(localized: "When you create a new database without entering a database name, Hafen derives it from the project name: lower case, only letters, digits and underscores, at most 40 characters. If that name is already taken, a number is appended (for example `client_2`).")),
                ],
                related: [.projectDatabase]),
            HelpTopic(
                id: .listFolder,
                title: String(localized: "List Folders"),
                summary: String(localized: "Folders organize the project list. They only exist in Hafen – nothing is moved on your disk."),
                blocks: [
                    .paragraph(String(localized: "Enter a folder name in “List folder” or pick an existing one with the folder button. Separate subfolders with “/”, for example `Clients/Agency`. Names are merged regardless of upper and lower case.")),
                    .paragraph(String(localized: "In the sidebar you can drag projects and folders onto other folders or onto “No Folder”. A folder disappears automatically when it no longer contains projects.")),
                    .paragraph(String(localized: "To change the order of folders, drag a folder onto the upper or lower edge of another folder – a line shows where it will be placed. This also pulls a subfolder out of its folder, up to the top level; dropping it on “No Folder” puts it at the end of the top level. Alternatively, use “Move Up” and “Move Down” in the context menu. Hafen remembers the order.")),
                    .paragraph(String(localized: "Folders are also useful for running projects together: the play button next to a folder (or “Start Folder” in its context menu) starts all its projects including subfolders, and each folder can have its own “On Start All” setting.")),
                    .paragraph(String(localized: "“Dissolve Folder” moves its contents one level up; the projects themselves are kept.")),
                ],
                related: [.sidebar, .startWithAll, .startStopProject]),
            HelpTopic(
                id: .domains,
                title: String(localized: "Domains"),
                summary: String(localized: "The addresses under which the project opens in the browser. The first domain is the main address."),
                blocks: [
                    .paragraph(String(localized: "Domains are freely selectable. Separate several with commas; Hafen converts them to lower case. A domain needs at least one dot, may only contain letters, digits, hyphens and dots, and must not be used by another project. `localhost` is not allowed.")),
                    .paragraph(String(localized: "The first domain is used for “Open in Browser”, for the menu bar and as the new address when importing WordPress.")),
                    .heading(String(localized: "Which ending?")),
                    .bullet(String(localized: "**.test** is recommended: it is reserved for testing and never exists on the internet.")),
                    .bullet(String(localized: "**.local** is resolved by Bonjour and can be slow on this Mac. It is useful together with “Allow access from the local network”, because Hafen then announces .local domains to other devices.")),
                    .bullet(String(localized: "Avoid real domains such as your live site: as long as the entry exists in /etc/hosts, this Mac reaches your local copy instead of the live site. Endings like .dev or .app force HTTPS in browsers.")),
                    .paragraph(String(localized: "Changing domains updates /etc/hosts, which requires your administrator password.")),
                ],
                related: [.hostsFile, .https, .bonjour, .multisiteDomains]),
            HelpTopic(
                id: .documentRoot,
                title: String(localized: "Folder (Document Root)"),
                summary: String(localized: "The folder whose contents the web server delivers – the “root” of the website."),
                blocks: [
                    .paragraph(String(localized: "Choose the folder that contains the public entry point (usually index.php). For frameworks such as Laravel or Symfony, that is the `public` subfolder, not the project folder itself. If you pick a folder named `public`, Hafen suggests the name of the folder above it as the project name.")),
                    .paragraph(String(localized: "The folder must exist. Files starting with `.ht` (such as .htaccess or .htpasswd) are never delivered. Hafen never deletes anything in this folder – not even when you remove the project.")),
                    .paragraph(String(localized: "Hafen keeps a folder `.hafen` in the document root: `.hafen/project.json` holds all settings of the project, including the database credentials, and is always kept up to date; database backups made when removing the project go there too. The web server never delivers this folder, and Hafen puts a `.htaccess` file in it that blocks access on Apache web hosts if the folder is uploaded by mistake. On other servers (e.g. nginx) this file has no effect, so don’t upload `.hafen`: exclude it in your deploy tool or FTP client and in version control. If you later create a project from a folder that contains `.hafen/project.json` – also on another Mac – Hafen fills in the dialog from it and reuses the database if it still exists. If Hafen shouldn’t write into project folders, turn off “Keep project settings in a .hafen folder in the project” under Setup → General: Hafen then writes nothing there, leaves existing `.hafen` folders untouched and saves removal backups in its own data folder (Application Support/Hafen/backups).")),
                    .paragraph(String(localized: "When you choose a folder, Hafen checks it for WordPress (.htaccess and wp-config.php) to set up the rewrite rules.")),
                    .paragraph(String(localized: "If the folder already contains a WordPress installation and you create a new database for the project, Hafen enters the new database credentials in its wp-config.php (DB_NAME, DB_USER, DB_PASSWORD, DB_HOST). The rest of the file stays unchanged.")),
                    .paragraph(String(localized: "Folders on external drives work, but the project only runs while the drive is connected.")),
                ],
                related: [.rewriteRules, .deleteProject]),
            HelpTopic(
                id: .phpVersion,
                title: String(localized: "PHP Version"),
                summary: String(localized: "Which installed PHP version runs this project."),
                blocks: [
                    .paragraph(String(localized: "Each PHP version runs as its own PHP-FPM process on its own port: 9000 plus ten times the major version plus the minor version – PHP 8.3 uses port 9083, PHP 7.4 port 9074. Only the versions needed by running projects (and Adminer) are started.")),
                    .paragraph(String(localized: "Projects with different PHP versions can run at the same time. Switching the version takes effect as soon as you save.")),
                    .paragraph(String(localized: "Install further versions in Setup under “PHP Versions”. If the selected version is not installed (for example after uninstalling it), the project is marked orange and the browser shows an error message instead of the website.")),
                    .paragraph(String(localized: "Xdebug and the email setting apply per PHP version, i.e. to all projects that use it.")),
                ],
                related: [.phpVersions, .phpSettings, .xdebug]),
            HelpTopic(
                id: .https,
                title: String(localized: "HTTPS (Local Certificate)"),
                summary: String(localized: "With HTTPS on, the project is served encrypted under https:// – like a real website."),
                blocks: [
                    .paragraph(String(localized: "Caddy issues a certificate for each domain from its own local certificate authority (“Caddy Local Authority”). Requests to http:// are redirected to https://.")),
                    .paragraph(String(localized: "Browsers only accept these certificates after you have trusted the local certificate authority once in Setup under “HTTPS”. Firefox uses its own certificates and may still warn.")),
                    .paragraph(String(localized: "HTTPS is recommended because many applications (and browser features such as service workers or secure cookies) expect it.")),
                    .paragraph(String(localized: "Pitfall: WordPress and other applications store their own address in the database. If you switch HTTPS on or off later, adjust that address (for WordPress: “siteurl” and “home”), otherwise the site redirects to the old address.")),
                ],
                related: [.certificate, .domains]),
            HelpTopic(
                id: .webServer,
                title: String(localized: "Web Server: Caddy or Apache"),
                summary: String(localized: "Decides who delivers the project behind Caddy: Caddy itself or a local Apache."),
                blocks: [
                    .heading(String(localized: "Caddy (default)")),
                    .paragraph(String(localized: "Caddy serves static files directly and passes PHP to PHP-FPM. It is fast and needs no further component, but it does not read .htaccess files. For WordPress, Hafen recreates the necessary rules itself (see “.htaccess rules”).")),
                    .heading(String(localized: "Apache")),
                    .paragraph(String(localized: "Caddy stays in front (domains, HTTPS) and forwards the requests to a local Apache on port 8480. Apache reads the project’s .htaccess files itself and passes PHP to the same PHP-FPM process. Choose Apache if a project relies on its own .htaccess rules – redirects, password protection, custom rewrites.")),
                    .paragraph(String(localized: "Apache must be installed in Setup. It only runs while at least one running project uses it. If it is missing, the browser shows an error message.")),
                ],
                related: [.rewriteRules, .apache]),
            HelpTopic(
                id: .rewriteRules,
                title: String(localized: ".htaccess Rules"),
                summary: String(localized: "Caddy doesn’t read .htaccess files. This setting decides which WordPress rules Hafen recreates for Caddy."),
                blocks: [
                    .bullet(String(localized: "**Automatic** (recommended): Hafen detects the mode from .htaccess and wp-config.php – WordPress, or a multisite network with subdirectories or subdomains. The detected mode is shown in the list.")),
                    .bullet(String(localized: "**None**: no additional rules.")),
                    .bullet(String(localized: "**WordPress**, **WordPress Multisite (subdirectories)**, **WordPress Multisite (subdomains)**: set the mode explicitly, for example if detection fails.")),
                    .paragraph(String(localized: "Pretty permalinks work with Caddy anyway. The rules add what else WordPress needs: a WordPress installation in a subfolder (RewriteBase, shown if it isn’t “/”) and the special paths of multisite networks with subdirectories.")),
                    .paragraph(String(localized: "Other .htaccess rules – redirects, password protection, caching rules of plugins – are not applied. If a project needs them, switch the web server to Apache; then this section is not used.")),
                ],
                related: [.webServer, .multisiteDomains]),
            HelpTopic(
                id: .multisiteDomains,
                title: String(localized: "Multisite Domains"),
                summary: String(localized: "For WordPress multisite networks, Hafen reads the sites’ domains from the database and serves them as well."),
                blocks: [
                    .paragraph(String(localized: "Hafen reads the tables wp_blogs and wp_site (with the table prefix from wp-config.php) whenever the servers start, when you save the project while the database is running, and when you click “Read Domains from Database Again”. That button also starts the database server if necessary.")),
                    .paragraph(String(localized: "Only subdomains of the project’s own domains are accepted – for a project `client.test`, for example `shop.client.test`. Everything else is listed as “Ignored”. This protects live domains stored in the database from being redirected to this Mac. Domains that another project already uses are ignored as well.")),
                    .paragraph(String(localized: "Accepted domains are added to Caddy and /etc/hosts and saved with the project, so they keep working while the database is stopped.")),
                    .paragraph(String(localized: "Tip: after importing a multisite database, first replace the live domains in the database with subdomains of your local domain.")),
                ],
                related: [.rewriteRules, .domains, .hostsFile]),
            HelpTopic(
                id: .projectDatabase,
                title: String(localized: "Project Database"),
                summary: String(localized: "Each project can have its own database with its own user."),
                blocks: [
                    .bullet(String(localized: "**None**: the project has no database.")),
                    .bullet(String(localized: "**Create new database + user**: Hafen creates the database (utf8mb4) and a user with a random 20-character password who has all rights on this database only. Leave “Database name” empty to derive it from the project name.")),
                    .bullet(String(localized: "**Existing: …**: assigns a database that is on the server but doesn’t belong to any project. If Hafen still knows its credentials (from a removed project), they are reused. Otherwise Hafen sets a new password for its user – adjust existing configurations such as wp-config.php.")),
                    .paragraph(String(localized: "When you create a project from an existing folder with a new database and the folder, its .hafen folder (backups from removing a project) or its parent (for public, public_html, htdocs, web or www) contains a .sql or .sql.gz file, “Import dump” appears. The newest file is preselected and imported into the new database after the project is created; for WordPress, table prefix and URLs are adapted.")),
                    .paragraph(String(localized: "Once a project has a database, the editor only shows its name; the assignment can’t be changed. The database server is started automatically when the database is created.")),
                    .paragraph(String(localized: "Requirement: a database server must be installed in Setup.")),
                ],
                related: [.databaseCredentials, .unassignedDatabases, .databaseServer]),
            HelpTopic(
                id: .projectActive,
                title: String(localized: "Active"),
                summary: String(localized: "Inactive projects are switched off completely – as if they were removed, but with all settings kept."),
                blocks: [
                    .paragraph(String(localized: "An inactive project is not served, its domains are removed from /etc/hosts (administrator password) and it doesn’t start with “Start All Servers”. It appears dimmed in the sidebar and is missing from the menu bar.")),
                    .paragraph(String(localized: "Difference to “Stop”: stopping a project is temporary and only lasts until the servers are stopped; the domain stays in /etc/hosts. “Active” is saved permanently.")),
                    .paragraph(String(localized: "Use it for projects you don’t need for a while, or to free a domain without deleting anything.")),
                ],
                related: [.startStopProject, .startWithAll, .hostsFile]),
            HelpTopic(
                id: .startWithAll,
                title: String(localized: "On Start All"),
                summary: String(localized: "Decides whether a project or folder starts with “Start All Servers” and with the automatic start."),
                blocks: [
                    .bullet(String(localized: "**Same as …**: takes over the setting of the enclosing folder or, without a folder setting, the default setting from Setup. The current result is shown in brackets.")),
                    .bullet(String(localized: "**Start with all**: always starts with all.")),
                    .bullet(String(localized: "**Don't start with all**: stays off; start it individually or by folder when you need it.")),
                    .paragraph(String(localized: "The project setting wins over the folder, the innermost folder over outer folders, and those over the default setting. Set it for a project in its details, for projects and folders also via right-click in the sidebar. A lightning icon in the sidebar marks deviations from the default.")),
                    .paragraph(String(localized: "Only active projects can start. If nothing is set to start, “Start All Servers” shows a message.")),
                ],
                related: [.startAllDefault, .startAll, .autoStart, .listFolder]),
            HelpTopic(
                id: .startStopProject,
                title: String(localized: "Starting and Stopping Single Projects"),
                summary: String(localized: "Besides starting everything, you can run individual projects or folders."),
                blocks: [
                    .paragraph(String(localized: "“Start” and “Stop” in the project details, in the context menu and in the menu bar affect only this project. The play button next to a folder does the same for all projects in the folder and its subfolders.")),
                    .paragraph(String(localized: "If the servers are not running yet, starting a project starts the servers with only this project; all others stay off. If you stop the last running project, all servers stop.")),
                    .paragraph(String(localized: "Stopping is temporary: the domain stays in /etc/hosts, and the next “Start All Servers” follows the “On Start All” settings again. Inactive projects can’t be started.")),
                    .paragraph(String(localized: "“Open in Browser” opens the main domain and is only available while the project is being served.")),
                ],
                related: [.startAll, .projectActive, .startWithAll]),
            HelpTopic(
                id: .projectURLs,
                title: String(localized: "Project Addresses"),
                summary: String(localized: "The “URLs” section lists the project’s domains with http:// or https://."),
                blocks: [
                    .paragraph(String(localized: "Click an address to open it in the default browser, or copy it with the button next to it. A note tells you if the servers or the project are stopped.")),
                    .paragraph(String(localized: "Domains read from a multisite database are not listed here but in the editor under “Multisite domains”.")),
                ],
                related: [.domains, .https, .multisiteDomains]),
            HelpTopic(
                id: .deleteProject,
                title: String(localized: "Deleting a Project"),
                summary: String(localized: "“Delete…” removes the project from Hafen. The files in its folder are always kept."),
                blocks: [
                    .bullet(String(localized: "**Remove Project Only (Keep Database)**: the database stays on the server. Hafen remembers its credentials; it then appears under “Unassigned Databases” and can be assigned to a project again later, with the same password.")),
                    .bullet(String(localized: "**Delete Project and Database**: also deletes the database and its user permanently.")),
                    .paragraph(String(localized: "In both cases Hafen first updates the settings file .hafen/project.json and saves a SQL backup of the database as “.hafen/<database name>-<date-time>.sql” in the project folder. If the backup fails, nothing is removed. The web server never delivers the .hafen folder, and its .htaccess file blocks access on Apache web hosts – but not on other servers such as nginx. Delete old backups when you no longer need them and don’t upload the folder with the project. If “Keep project settings in a .hafen folder in the project” is turned off in Setup, the backup goes to Hafen’s data folder (Application Support/Hafen/backups/<project name>) instead and the settings file isn’t updated.")),
                    .paragraph(String(localized: "In both cases the domains are removed from /etc/hosts (administrator password) and from the web server configuration.")),
                ],
                related: [.unassignedDatabases, .databaseExport, .projectActive]),
        ])
    }

    private static func chapterPhp() -> HelpChapter {
        HelpChapter(id: "php", title: String(localized: "PHP"), topics: [
            HelpTopic(
                id: .phpSettings,
                title: String(localized: "PHP Settings"),
                summary: String(localized: "Limits and options of PHP for this project only."),
                blocks: [
                    .paragraph(String(localized: "Hafen passes these values with every request to PHP-FPM (as FastCGI parameter PHP_VALUE) – always all of them, so values of another project running in the same PHP process don’t carry over. Changes take effect immediately after saving; PHP doesn’t need to restart.")),
                    .paragraph(String(localized: "Defaults: memory limit 512M, upload size 256M, runtime 300 seconds, 5000 input variables, errors shown in the browser. “Default” in the section header resets all values. The project details show the current values; they appear gray as long as they equal the defaults.")),
                    .paragraph(String(localized: "Sizes are entered as a number with an optional unit K, M or G (for example 256M or 1G).")),
                ],
                related: [.memoryLimit, .uploadSize, .maxRuntime, .maxInputVars, .displayErrors, .internalsPHP]),
            HelpTopic(
                id: .memoryLimit,
                title: String(localized: "Memory Limit (memory_limit)"),
                summary: String(localized: "The maximum memory a single PHP request may use."),
                blocks: [
                    .paragraph(String(localized: "If a script needs more, it aborts with “Allowed memory size … exhausted”. Raise the value for memory-hungry tasks such as imports, image processing or page builders.")),
                    .paragraph(String(localized: "Format: a number with K, M or G, for example 512M or 1G. -1 means unlimited – convenient, but a faulty script can then use up a lot of memory. Default: 512M.")),
                    .paragraph(String(localized: "Applications can set their own limit at runtime (WordPress, for example, with WP_MEMORY_LIMIT).")),
                ],
                related: [.phpSettings]),
            HelpTopic(
                id: .uploadSize,
                title: String(localized: "Max. Upload Size"),
                summary: String(localized: "The largest file that can be uploaded via a form – and the maximum size of the whole form submission."),
                blocks: [
                    .paragraph(String(localized: "Hafen sets both upload_max_filesize and post_max_size to this value. Raise it if large media files or backups (for example with backup plugins) fail to upload.")),
                    .paragraph(String(localized: "Format: a number with K, M or G, for example 256M or 2G. Unlimited is not possible. Default: 256M.")),
                    .paragraph(String(localized: "Large uploads can also take longer than the maximum runtime – raise that as well if needed.")),
                ],
                related: [.maxRuntime, .phpSettings]),
            HelpTopic(
                id: .maxRuntime,
                title: String(localized: "Max. Runtime (max_execution_time)"),
                summary: String(localized: "How many seconds a PHP script may run before PHP aborts it."),
                blocks: [
                    .paragraph(String(localized: "Long imports, migrations or update routines may need more time. 0 means unlimited. Allowed are 0 to 86400 seconds (one day). Default: 300 seconds.")),
                    .paragraph(String(localized: "While you step through code with Xdebug, a short limit can end the request unexpectedly – a higher value or 0 helps.")),
                ],
                related: [.phpSettings, .xdebug]),
            HelpTopic(
                id: .maxInputVars,
                title: String(localized: "Max. Input Variables (max_input_vars)"),
                summary: String(localized: "The maximum number of form fields PHP accepts in a single request."),
                blocks: [
                    .paragraph(String(localized: "If a form has more fields, PHP silently drops the rest. Typical symptoms: large WordPress menus or product variations are only partly saved. Raise the value in that case.")),
                    .paragraph(String(localized: "Allowed are 1 to 1000000. Default: 5000.")),
                ],
                related: [.phpSettings]),
            HelpTopic(
                id: .displayErrors,
                title: String(localized: "Show Errors in Browser (display_errors)"),
                summary: String(localized: "Shows PHP errors, warnings and notices directly in the page."),
                blocks: [
                    .paragraph(String(localized: "On (default): practical while developing, because you see problems immediately. Off: the page looks like it would on a live server; errors are only logged.")),
                    .paragraph(String(localized: "Either way, PHP writes errors to the log “php-X.Y-errors” of the PHP version (in the “Logs” window) unless the application sets its own log file – WordPress with WP_DEBUG_LOG, for example, writes to wp-content/debug.log.")),
                    .paragraph(String(localized: "Pitfall: error output in the page can break JSON responses and AJAX requests, or cause “headers already sent”. Turn it off if that happens.")),
                ],
                related: [.logs, .phpSettings]),
            HelpTopic(
                id: .xdebug,
                title: String(localized: "Xdebug"),
                summary: String(localized: "Xdebug lets you debug PHP step by step in your editor (for example VS Code or PhpStorm)."),
                blocks: [
                    .paragraph(String(localized: "Install Xdebug in Setup under “PHP Versions”, separately for each PHP version (Homebrew formula xdebug@X.Y from the tap shivammathur/extensions). Then turn it on or off with the switch; the PHP version restarts briefly. The setting applies to all projects using this PHP version.")),
                    .paragraph(String(localized: "When on, Xdebug runs in debug mode and only starts on a trigger: with a browser extension (Xdebug Helper) or by adding `?XDEBUG_TRIGGER=1` to the address. It connects to 127.0.0.1 on port 9003 – your editor must listen there.")),
                    .paragraph(String(localized: "When off, Xdebug is completely disabled (mode off), so it doesn’t slow anything down even though it is installed.")),
                ],
                related: [.phpVersions, .maxRuntime, .internalsPHP]),
        ])
    }

    private static func chapterDatabases() -> HelpChapter {
        HelpChapter(id: "databases", title: String(localized: "Databases"), topics: [
            HelpTopic(
                id: .databaseServer,
                title: String(localized: "MySQL or MariaDB"),
                summary: String(localized: "Hafen needs one database server. MySQL 8.4 is recommended."),
                blocks: [
                    .bullet(String(localized: "**MySQL 8.4**: Hafen downloads the official build from Oracle (about 160 MB) – no compiling, also on Intel Macs. Program files are stored in Hafen’s folder (mysql-dist).")),
                    .bullet(String(localized: "**MariaDB**: installed via Homebrew. On Intel Macs it currently can’t be built (“Try Anyway” is possible).")),
                    .paragraph(String(localized: "If both are installed, Hafen uses MySQL. The two keep their data in separate folders (data-mysql and data-mariadb) because their files are not compatible – switching servers does not take databases along. Move them by exporting and importing.")),
                    .paragraph(String(localized: "The data folder is created on the first start. The server only listens on 127.0.0.1 and on a local socket; the user root has no password. Uninstalling removes the program but keeps the data folder. The server in use can’t be uninstalled while projects have databases.")),
                ],
                related: [.databaseCredentials, .databasePort, .uninstallComponents, .internalsDatabase]),
            HelpTopic(
                id: .databaseCredentials,
                title: String(localized: "Database Credentials"),
                summary: String(localized: "Host, port, database name, user, password and socket – everything your application needs to connect."),
                blocks: [
                    .paragraph(String(localized: "Copy each value with the button next to it. In PHP you can use `localhost` as host as well: then PHP connects via the socket, which Hafen has set as the default socket for PHP. For WordPress, enter the values in wp-config.php (DB_NAME, DB_USER, DB_PASSWORD, DB_HOST).")),
                    .paragraph(String(localized: "Database tools such as TablePlus or Sequel Ace connect with host 127.0.0.1 and the port shown. The user only has rights on this one database; for all databases use root without a password.")),
                    .paragraph(String(localized: "The database server is only reachable from this Mac – even with “Allow access from the local network”.")),
                ],
                related: [.databaseExport, .databaseImport, .adminer, .databasePort]),
            HelpTopic(
                id: .databaseExport,
                title: String(localized: "Exporting a Database"),
                summary: String(localized: "“Export…” saves the project database as an SQL file."),
                blocks: [
                    .paragraph(String(localized: "The file name ending decides the format: .sql.gz is compressed (suggested), .sql is plain text. The suggested name contains the database name, date and time.")),
                    .paragraph(String(localized: "The export contains tables, data, stored procedures, triggers and events, in a consistent state, but no CREATE DATABASE – so you can import it into any database. The database server is started if necessary.")),
                    .paragraph(String(localized: "Tip: export before importing, deleting or trying risky changes.")),
                ],
                related: [.databaseImport, .deleteProject, .internalsDatabase]),
            HelpTopic(
                id: .databaseImport,
                title: String(localized: "Importing into a Database"),
                summary: String(localized: "“Import…” loads an SQL file (.sql or .sql.gz) into the project database."),
                blocks: [
                    .bullet(String(localized: "**Empty Database and Import**: deletes all tables of the database first, then imports. User and rights are kept. Use this to replace the database completely.")),
                    .bullet(String(localized: "**Import Without Emptying**: only tables contained in the dump are replaced; other tables stay.")),
                    .paragraph(String(localized: "The import stops at the first SQL error. The file is read as utf8mb4.")),
                    .paragraph(String(localized: "Pitfall: a dump of a live website still contains its live addresses. Hafen does not replace them here – for WordPress use a search-and-replace tool afterwards, or create the project from a .wpress backup (“+”, “Start with: WordPress backup”), which adjusts the addresses automatically.")),
                ],
                related: [.databaseExport, .wpressImport]),
            HelpTopic(
                id: .adminer,
                title: String(localized: "Adminer"),
                summary: String(localized: "Adminer manages databases in the browser: browse tables, edit data, run SQL."),
                blocks: [
                    .paragraph(String(localized: "Install it in Setup. Hafen downloads the single PHP file (about 0.5 MB), checks its checksum and serves it via Caddy at http://127.0.0.1:8090 – reachable only from this Mac. It uses the newest installed PHP version, at least PHP 7.4. The servers must be running.")),
                    .bullet(String(localized: "“Open in Adminer” in a project logs in automatically with the project user – you only see this database.")),
                    .bullet(String(localized: "“Databases” in the toolbar and “All Databases (Adminer)” in the menu bar log in as root and show all databases.")),
                    .paragraph(String(localized: "The automatic login only works with links from Hafen (they contain a token that changes with every launch of Hafen).")),
                ],
                related: [.adminerPort, .databaseCredentials]),
            HelpTopic(
                id: .unassignedDatabases,
                title: String(localized: "Unassigned Databases"),
                summary: String(localized: "Databases on the server that don’t belong to any Hafen project."),
                blocks: [
                    .paragraph(String(localized: "They come, for example, from removed projects or were created by hand (for instance in Adminer). Open the list in Setup with “Show…”; the database server is started if necessary. System databases are not shown.")),
                    .paragraph(String(localized: "Each entry shows the users with rights on exactly this database and “Credentials saved” if Hafen still knows the password.")),
                    .bullet(String(localized: "**Assign**: in the project editor under “Database”, choose “Existing: …”.")),
                    .bullet(String(localized: "**Delete** (trash button): deletes the database and all users who have no rights on other databases. This cannot be undone.")),
                ],
                related: [.projectDatabase, .deleteProject, .adminer]),
            HelpTopic(
                id: .databasePort,
                title: String(localized: "Database Port"),
                summary: String(localized: "The TCP port of the database server. Default: 3306."),
                blocks: [
                    .paragraph(String(localized: "Change it if another database server (for example from MAMP or Homebrew) already uses port 3306. Enter a value between 1 and 65535 and click “Apply”; invalid values are ignored.")),
                    .paragraph(String(localized: "The new port is used the next time the database server starts – stop and start the servers. Connections via 127.0.0.1 must use the new port; connections via `localhost` (socket) are not affected.")),
                ],
                related: [.databaseCredentials, .startAll]),
            HelpTopic(
                id: .adminerPort,
                title: String(localized: "Adminer Port"),
                summary: String(localized: "The port under which Adminer runs on this Mac. Default: 8090."),
                blocks: [
                    .paragraph(String(localized: "Change it only if another program uses port 8090. Allowed are 1024 to 65535; click “Apply”. The new port is used the next time the servers start.")),
                ],
                related: [.adminer]),
        ])
    }

    private static func chapterServers() -> HelpChapter {
        HelpChapter(id: "servers", title: String(localized: "Servers"), topics: [
            HelpTopic(
                id: .startAll,
                title: String(localized: "Start and Stop All Servers"),
                summary: String(localized: "The Start/Stop button in the toolbar (and in the menu bar) runs all services together."),
                blocks: [
                    .paragraph(String(localized: "On start, Hafen starts the database server (and creates its data folder the first time), reads multisite domains, starts the needed PHP versions, writes the Caddy configuration, checks that the ports are free, starts Apache and Mailpit if needed, then Caddy, and finally updates /etc/hosts. Which projects run is decided by “On Start All”.")),
                    .paragraph(String(localized: "Caddy needs ports 80 and 443 and its admin port 2019. If another program uses them (for example MAMP, another web server or Docker), Hafen names it if possible – quit that program and try again.")),
                    .paragraph(String(localized: "Stop ends all services including the database. Quitting Hafen also stops everything.")),
                ],
                related: [.startWithAll, .startAllDefault, .autoStart, .serviceStatus, .startStopProject]),
            HelpTopic(
                id: .autoStart,
                title: String(localized: "Start Servers Automatically"),
                summary: String(localized: "“Start servers automatically when Hafen opens” runs “Start All Servers” right after launch."),
                blocks: [
                    .paragraph(String(localized: "This only happens if setup is complete. The same “On Start All” rules apply; if no project is set to start, nothing happens and no message appears.")),
                    .paragraph(String(localized: "Together with “Open Hafen at login”, your projects are available as soon as you log in. If domains changed, macOS may ask for the administrator password for /etc/hosts.")),
                ],
                related: [.launchAtLogin, .startAllDefault, .startWithAll]),
            HelpTopic(
                id: .startAllDefault,
                title: String(localized: "What “Start All Servers” Starts"),
                summary: String(localized: "The default setting for which projects start with “Start All Servers” and with the automatic start."),
                blocks: [
                    .bullet(String(localized: "**All projects – except excluded ones**: every active project starts unless it or its folder is set to “Don't start with all”.")),
                    .bullet(String(localized: "**Only selected projects and folders**: only projects or folders set to “Start with all” start. Useful with many projects of which you only need a few at a time.")),
                    .paragraph(String(localized: "Set exceptions per project and folder via right-click in the sidebar or under “On Start All” in the project details. Projects that don’t start can be started individually at any time.")),
                ],
                related: [.startWithAll, .startAll]),
            HelpTopic(
                id: .serviceStatus,
                title: String(localized: "Service Status"),
                summary: String(localized: "The box at the bottom of the sidebar shows which services are running."),
                blocks: [
                    .paragraph(String(localized: "Listed are the web server Caddy (ports 80 and 443), the database server with its port, Apache (if used), Mailpit (if active) and each running PHP version with its port (and “Xdebug” if it is on). Green means running.")),
                    .paragraph(String(localized: "If a service quits unexpectedly after running for at least 30 seconds, Hafen restarts it once automatically. Otherwise a red message appears here – the service’s log in the “Logs” window usually tells you why.")),
                ],
                related: [.logs, .startAll]),
            HelpTopic(
                id: .menuBar,
                title: String(localized: "Menu Bar Icon"),
                summary: String(localized: "The sailboat in the menu bar controls Hafen without the main window. It is filled while the servers are running."),
                blocks: [
                    .paragraph(String(localized: "The menu shows the status, starts or stops all servers and lists every active project with a submenu: open in the browser, start or stop, show the folder in the Finder and open the database in Adminer. It also opens Mailpit, all databases in Adminer and the main window, and quits Hafen.")),
                    .paragraph(String(localized: "Turn it on or off with “Show icon in menu bar” in Setup. You can also remove it by dragging it out of the menu bar while holding ⌘.")),
                    .paragraph(String(localized: "Without the icon, reopen the main window via the Dock.")),
                ],
                related: [.startAll, .startStopProject]),
            HelpTopic(
                id: .launchAtLogin,
                title: String(localized: "Open Hafen at Login"),
                summary: String(localized: "Registers Hafen as a login item so it opens automatically when you log in to your Mac."),
                blocks: [
                    .paragraph(String(localized: "macOS may require your approval: in that case Hafen opens System Settings under “General → Login Items”, where you allow Hafen.")),
                    .paragraph(String(localized: "Opening alone doesn’t start the servers – combine it with “Start servers automatically when Hafen opens”.")),
                ],
                related: [.autoStart]),
        ])
    }

    private static func chapterNetwork() -> HelpChapter {
        HelpChapter(id: "network", title: String(localized: "HTTPS and Network"), topics: [
            HelpTopic(
                id: .certificate,
                title: String(localized: "Trusting the Local Certificate"),
                summary: String(localized: "For HTTPS without browser warnings, macOS must trust Caddy’s local certificate authority once."),
                blocks: [
                    .paragraph(String(localized: "Caddy creates the certificate authority “Caddy Local Authority” the first time the servers start with an HTTPS project. Then click “Trust…” in Setup under “HTTPS”: Hafen adds the root certificate to your login keychain and marks it as trusted; macOS asks for your password.")),
                    .paragraph(String(localized: "Safari and Chrome then accept the certificates of all projects. Firefox uses its own certificates and may still warn.")),
                    .paragraph(String(localized: "If it doesn’t work: open Keychain Access, select the certificate “Caddy Local Authority” under “login” and set it to “Always Trust”.")),
                    .paragraph(String(localized: "The certificate authority only exists on this Mac and belongs to your user. Other devices (for example an iPad on the local network) don’t trust it and show a warning once.")),
                ],
                related: [.https, .lanAccess, .internalsCertificates]),
            HelpTopic(
                id: .hostsFile,
                title: String(localized: "Domains and /etc/hosts"),
                summary: String(localized: "So that your local domains point to this Mac, Hafen writes them into the system file /etc/hosts."),
                blocks: [
                    .paragraph(String(localized: "Hafen manages its own block between “# BEGIN Hafen” and “# END Hafen”; each domain points to 127.0.0.1 and ::1. Other entries in the file stay untouched.")),
                    .paragraph(String(localized: "The file is only written when something changes – when creating, editing, deleting or (de)activating projects and when starting the servers. Because it is a system file, macOS asks for your administrator password; Hafen explains which domains are added or removed. Afterwards the DNS cache is flushed.")),
                    .paragraph(String(localized: "Contained are the domains of all active projects, including multisite domains – also while the servers are stopped. If you cancel the password prompt, the action fails and the domain doesn’t resolve.")),
                ],
                related: [.domains, .projectActive, .multisiteDomains, .internalsHosts]),
            HelpTopic(
                id: .lanAccess,
                title: String(localized: "Access from the Local Network"),
                summary: String(localized: "Lets other devices – phones, tablets, other computers – open your projects, for example to test on real devices."),
                blocks: [
                    .paragraph(String(localized: "Off (default): Caddy rejects every connection that doesn’t come from this Mac (127.0.0.1 and ::1). On: Caddy accepts connections from the network. The change applies immediately while the servers are running.")),
                    .paragraph(String(localized: "The other device must resolve the project domain to this Mac’s IP address. For .local domains Hafen does this automatically via Bonjour. Other domains such as .test need an entry on the other device (for example in its hosts file or in your local DNS).")),
                    .paragraph(String(localized: "Only the projects are shared. The database, Adminer and Mailpit stay reachable from this Mac only.")),
                    .paragraph(String(localized: "Safety: only use this in trusted networks. Hafen remembers the network in which you turned it on (by the router’s hardware address) and turns it off automatically as soon as this Mac joins a different network; a note in Setup tells you.")),
                ],
                related: [.firewall, .bonjour, .certificate]),
            HelpTopic(
                id: .firewall,
                title: String(localized: "macOS Firewall"),
                summary: String(localized: "If the macOS firewall is on, it blocks connections from the network to Caddy unless Caddy is allowed."),
                blocks: [
                    .paragraph(String(localized: "This only matters with “Allow access from the local network”. Hafen checks it when you turn the option on and at every start of the servers, and asks for your administrator password to allow Caddy. If the Caddy program isn’t signed (as with Homebrew on Intel Macs), Hafen signs it locally first, because the firewall ignores the permission otherwise. Entries of older Caddy versions are removed.")),
                    .paragraph(String(localized: "If you cancel, Hafen doesn’t ask again automatically until it is relaunched; the servers run anyway, but other devices can’t connect. A note in Setup offers “Allow in firewall …” to try again.")),
                    .paragraph(String(localized: "After a Caddy update the program path changes, so the permission may be requested again.")),
                ],
                related: [.lanAccess, .caddy]),
            HelpTopic(
                id: .bonjour,
                title: String(localized: ".local Domains and Bonjour"),
                summary: String(localized: "With access from the local network on, Hafen announces the .local domains of running projects via Bonjour."),
                blocks: [
                    .paragraph(String(localized: "Other devices on the same network (iPhone, iPad, other Macs) can then open, for example, `client.local` directly – no configuration needed. Hafen registers the domains with this Mac’s network addresses through the system’s Bonjour service and checks every 30 seconds whether the addresses have changed.")),
                    .paragraph(String(localized: "With HTTPS, other devices show a certificate warning once, because they don’t trust the local certificate authority.")),
                    .paragraph(String(localized: "On this Mac itself, .local names can resolve slowly because macOS asks the network via Bonjour. For projects only used on this Mac, .test is the better choice. Name conflicts with other devices and announcement problems are written to the log “bonjour”.")),
                ],
                related: [.lanAccess, .domains, .logs]),
        ])
    }

    private static func chapterComponents() -> HelpChapter {
        HelpChapter(id: "components", title: String(localized: "Components and Updates"), topics: [
            HelpTopic(
                id: .homebrew,
                title: String(localized: "Homebrew"),
                summary: String(localized: "Homebrew is the package manager Hafen uses to install and update Caddy, PHP, Xdebug, Mailpit, MariaDB and Apache."),
                blocks: [
                    .paragraph(String(localized: "If Homebrew is missing, Setup offers “Install…”. Hafen downloads the official installation script from brew.sh and runs it. The administrator password is only used for the sudo prompts of this installation and is not stored. Only administrators can install Homebrew.")),
                    .paragraph(String(localized: "If the Xcode Command Line Tools are missing, they are installed as well (several hundred MB). Expect about 5 to 15 minutes. Homebrew is installed to /opt/homebrew on Apple silicon and to /usr/local on Intel Macs.")),
                    .paragraph(String(localized: "MySQL and Adminer don’t need Homebrew – Hafen downloads them directly.")),
                ],
                related: [.firstSetup, .updates, .internalsPaths]),
            HelpTopic(
                id: .caddy,
                title: String(localized: "Caddy (Web Server)"),
                summary: String(localized: "Caddy is required. It receives all requests and takes care of the HTTPS certificates for all projects."),
                blocks: [
                    .paragraph(String(localized: "Hafen installs Caddy via Homebrew and generates its configuration (the Caddyfile in Hafen’s folder) from your projects – manual changes there are overwritten. Changes to projects are applied while running, without a restart.")),
                    .paragraph(String(localized: "Caddy uses ports 80 and 443 and the admin port 2019 on this Mac. Its output is in the log “caddy”.")),
                ],
                related: [.webServer, .certificate, .startAll, .internalsCaddy]),
            HelpTopic(
                id: .apache,
                title: String(localized: "Apache"),
                summary: String(localized: "Optional: serves projects that need .htaccess files – behind Caddy."),
                blocks: [
                    .paragraph(String(localized: "Install Apache here (Homebrew formula httpd) and select “Apache” as web server in the project. Hafen generates Apache’s configuration itself; Apache only listens on 127.0.0.1 port 8480 and only runs while a running project uses it. Errors are in the log “apache-error”.")),
                    .paragraph(String(localized: "Apache can only be uninstalled when no project uses it – switch those projects to Caddy first.")),
                ],
                related: [.webServer, .uninstallComponents, .internalsApache]),
            HelpTopic(
                id: .mailpit,
                title: String(localized: "Mailpit (Catching Emails)"),
                summary: String(localized: "Mailpit catches all emails your projects send, instead of delivering them – nobody receives test emails by accident."),
                blocks: [
                    .paragraph(String(localized: "After installing (Homebrew formula mailpit), PHP’s mail() function hands every email to Mailpit. Applications that send via SMTP can use 127.0.0.1 port 1025 without authentication.")),
                    .paragraph(String(localized: "Read the emails with “Mail” in the toolbar or “Show Mail” in the menu bar (http://127.0.0.1:8025, only on this Mac). Emails are not stored permanently – they are gone when Mailpit stops.")),
                    .heading(String(localized: "Use Mailpit")),
                    .paragraph(String(localized: "With this switch you turn Mailpit off without uninstalling it. Then PHP’s mail() uses the system’s sendmail again and emails are no longer caught. While the servers are running, switching restarts the PHP versions and starts or stops Mailpit.")),
                ],
                related: [.phpVersion, .uninstallComponents, .internalsPHP]),
            HelpTopic(
                id: .phpVersions,
                title: String(localized: "Installing PHP Versions"),
                summary: String(localized: "Setup lists all PHP versions that can be installed – from PHP 7.4 to the newest."),
                blocks: [
                    .paragraph(String(localized: "Hafen installs PHP via Homebrew from the tap shivammathur/php, which offers old and new versions side by side. Each row shows the full version, the PHP-FPM port and how many projects use it.")),
                    .paragraph(String(localized: "On Apple silicon, prebuilt packages are installed within minutes. On Intel Macs PHP is compiled from source – about 20 to 40 minutes at high CPU load. Start installations and updates one after another there.")),
                    .paragraph(String(localized: "Uninstall a version with the trash button. This is only possible if no project uses it, and it can fail if other Homebrew packages (such as composer) need it. Xdebug is installed per version in the row below.")),
                    .paragraph(String(localized: "New PHP versions appear after “Check for Updates”.")),
                ],
                related: [.phpVersion, .xdebug, .updates, .internalsPHP]),
            HelpTopic(
                id: .updates,
                title: String(localized: "Updates"),
                summary: String(localized: "Hafen checks the installed components for new versions and installs updates on request or automatically."),
                blocks: [
                    .paragraph(String(localized: "“Check for Updates” updates Homebrew’s package lists and looks for new versions of Caddy, PHP, Xdebug, Mailpit, MariaDB and Apache, a newer MySQL 8.4 build from Oracle and a new Adminer release. When Homebrew is installed, Hafen also checks silently once a day while it is running, at the time set under Setup → General (12:00 by default). If Hafen was closed or the Mac was asleep then, the check is made up for later.")),
                    .paragraph(String(localized: "Available updates appear in orange at the component, and the Setup button in the toolbar turns orange. Install them one by one with “Update” or all with “Update All”. Running services are restarted afterwards.")),
                    .paragraph(String(localized: "Under Setup → General, “Install updates automatically after checking” installs available updates without further action. It is off by default and runs after the daily check and after “Check for Updates”. The updates are installed one after another and stop at the first error. On Intel Macs PHP updates are compiled and can take 20–40 minutes.")),
                    .paragraph(String(localized: "PHP stays on its minor version: an update of PHP 8.4 never turns it into 8.5. A MySQL update keeps your data and upgrades the system tables on the first start.")),
                ],
                related: [.homebrew, .interruptedTasks]),
            HelpTopic(
                id: .uninstallComponents,
                title: String(localized: "Uninstalling Components"),
                summary: String(localized: "Installed optional components, PHP versions and database servers have a trash button."),
                blocks: [
                    .paragraph(String(localized: "After a confirmation Hafen removes the component. The button is disabled while the component is still in use; its tooltip names the projects.")),
                    .bullet(String(localized: "**PHP, Apache, Mailpit, MariaDB**: the Homebrew formula is removed (for Apache also Hafen’s Apache configuration).")),
                    .bullet(String(localized: "**MySQL**: the downloaded program files are removed.")),
                    .bullet(String(localized: "**Adminer**: its files are removed.")),
                    .paragraph(String(localized: "The data folders of the database servers are always kept. Everything can be installed again at any time.")),
                ],
                related: [.databaseServer, .phpVersions, .internalsOwnSetup]),
            HelpTopic(
                id: .interruptedTasks,
                title: String(localized: "Interrupted Installations and Repair"),
                summary: String(localized: "If Hafen was quit during an installation, uninstallation or update, Setup offers a repair."),
                blocks: [
                    .paragraph(String(localized: "While such a task runs, a progress window locks Setup. If you quit Hafen then, it asks: “Quit When Finished”, “Cancel and Quit” or “Don’t Quit”.")),
                    .paragraph(String(localized: "If the task was interrupted, a warning appears at the top of Setup. “Repair” repeats it cleanly: Homebrew formulas are reinstalled, leftovers of downloads removed, uninstallations completed. For Homebrew itself, the installation dialog opens. “Dismiss” only hides the message.")),
                    .paragraph(String(localized: "An interrupted MySQL or Adminer update leaves the previous version intact; the update stays available.")),
                ],
                related: [.updates, .homebrew]),
        ])
    }

    private static func chapterWordpress() -> HelpChapter {
        HelpChapter(id: "wordpress", title: String(localized: "WordPress"), topics: [
            HelpTopic(
                id: .wpressImport,
                title: String(localized: "Importing a WordPress Backup"),
                summary: String(localized: "A backup of the plugin All-in-One WP Migration (.wpress file) becomes a ready-to-run local project."),
                blocks: [
                    .paragraph(String(localized: "Click “+” (“New Project”) and choose “WordPress backup (.wpress)” under “Start with”. Choose the backup, check the suggested name, domain and PHP version, choose an empty target folder and click “Create”.")),
                    .heading(String(localized: "What Hafen does")),
                    .bullet(String(localized: "Checks the backup and downloads WordPress in the version of the backup from wordpress.org (checksum verified; if that version isn’t available, the current one).")),
                    .bullet(String(localized: "Extracts plugins, themes and uploads into the target folder.")),
                    .bullet(String(localized: "Creates the project with a new database and writes a fresh wp-config.php.")),
                    .bullet(String(localized: "Rewrites the database: old addresses and paths are replaced with the new domain and folder – also inside serialized data – and character sets the server doesn’t know are adjusted. Then it is imported.")),
                    .bullet(String(localized: "Re-activates the plugins and the theme. Plugins that would get in the way locally (login hiding, security firewalls and, without HTTPS, SSL-forcing plugins) stay deactivated. Page builder caches such as Elementor’s are cleared.")),
                    .paragraph(String(localized: "If something fails, Hafen removes everything it created (project, database, files). Details are in the log “wpress-import”. If individual SQL statements fail, the import still completes and Hafen tells you how many errors occurred.")),
                    .paragraph(String(localized: "Log in afterwards with the user and password of the original site.")),
                ],
                related: [.wpressBackup, .wpressTarget, .wordpressInstall, .databaseImport]),
            HelpTopic(
                id: .wpressBackup,
                title: String(localized: "Choosing the Backup"),
                summary: String(localized: "Choose the .wpress file exported with All-in-One WP Migration."),
                blocks: [
                    .paragraph(String(localized: "Hafen reads the backup right away and shows the old address, the WordPress and PHP version, the size and the compression. From that it suggests a name (the old domain without www), a domain ending in .test and – if installed – the matching PHP version.")),
                    .heading(String(localized: "Requirements")),
                    .bullet(String(localized: "Not encrypted – export without a password.")),
                    .bullet(String(localized: "Uncompressed or gzip compression (other methods are not supported).")),
                    .bullet(String(localized: "A single site – multisite backups are not supported.")),
                    .bullet(String(localized: "Contains a database.")),
                ],
                related: [.wpressImport, .wpressTarget]),
            HelpTopic(
                id: .wpressTarget,
                title: String(localized: "Target of the Import"),
                summary: String(localized: "The folder, domains and settings of the new project."),
                blocks: [
                    .paragraph(String(localized: "The **folder (document root)** is the target: WordPress is installed there. It must be new or empty (only a .DS_Store file and a .hafen folder are allowed) and is created if necessary.")),
                    .paragraph(String(localized: "The first **domain** and **HTTPS** together form the new address of the site (https:// or http://), which replaces the old address in the database. Changing HTTPS later requires adjusting the address in WordPress.")),
                    .paragraph(String(localized: "Choose a **PHP version** close to that of the live site. A new database with its own user is always created; you can choose its name. All other settings of the dialog – web server, rewrite rules, PHP settings – apply as for any project.")),
                ],
                related: [.domains, .https, .phpVersion, .listFolder, .wordpressInstall]),
            HelpTopic(
                id: .wordpressInstall,
                title: String(localized: "Installing a New WordPress"),
                summary: String(localized: "“New WordPress installation” creates a project with a fresh, ready-to-use WordPress site."),
                blocks: [
                    .paragraph(String(localized: "Click “+” (“New Project”) and choose “New WordPress installation” under “Start with”. Enter name and domain, choose a new or empty folder and fill in the WordPress fields.")),
                    .heading(String(localized: "WordPress fields")),
                    .bullet(String(localized: "**Site title**: the name of the site; empty uses the project name.")),
                    .bullet(String(localized: "**Admin username** and **Admin password**: the login for the WordPress dashboard. Hafen suggests a strong random password – “Generate” creates a new one. Note it down; Hafen doesn’t save it.")),
                    .bullet(String(localized: "**Admin email**: empty uses admin@ and the first domain. Emails stay local; with Mailpit you can read them.")),
                    .bullet(String(localized: "**Table prefix**: the start of all database table names; empty uses wp_. Only letters, digits and underscores, at most 20 characters.")),
                    .bullet(String(localized: "**Language**: English or German. For German, Hafen downloads the language pack from wordpress.org; if that fails, the site is installed in English and Hafen tells you.")),
                    .heading(String(localized: "What Hafen does")),
                    .bullet(String(localized: "Downloads the current WordPress version from wordpress.org (checksum verified) into the folder.")),
                    .bullet(String(localized: "Creates the project with a new database and writes wp-config.php.")),
                    .bullet(String(localized: "Runs WordPress’s own installer with the command line PHP of the chosen version, sets the address from domain and HTTPS and turns on pretty permalinks (/post-name/).")),
                    .paragraph(String(localized: "If something fails, Hafen removes everything it created (project, database, files). Details are in the log “wordpress-install”.")),
                ],
                related: [.wpressImport, .wpressTarget, .domains, .https, .phpVersion]),
        ])
    }

    private static func chapterLogs() -> HelpChapter {
        HelpChapter(id: "logs", title: String(localized: "Logs"), topics: [
            HelpTopic(
                id: .logs,
                title: String(localized: "Logs Window"),
                summary: String(localized: "The “Logs” window shows the output of all services – the first place to look when something doesn’t work."),
                blocks: [
                    .paragraph(String(localized: "Open it with the button in the toolbar of the main window. Choose a log at the top; the newest lines (up to about 200 KB) are shown at the end.")),
                    .bullet(String(localized: "**caddy**: web server, certificates, configuration errors.")),
                    .bullet(String(localized: "**database**: MySQL or MariaDB.")),
                    .bullet(String(localized: "**php-X.Y-errors**: PHP errors of your projects. **php-X.Y** and **php-X.Y-fpm**: output of the PHP-FPM process.")),
                    .bullet(String(localized: "**apache**, **apache-error**, **mailpit**, **bonjour**, **wpress-import**, **wordpress-install**: the respective component.")),
                    .paragraph(String(localized: "“Refresh” reloads the list and content. “Clear” empties the selected log, “Clear All” all logs – this is safe while the services are running. “Show in Finder” opens the logs folder.")),
                ],
                related: [.logLimit, .serviceStatus, .displayErrors, .internalsLogs]),
            HelpTopic(
                id: .logLimit,
                title: String(localized: "Maximum Size per Log File"),
                summary: String(localized: "Keeps log files from growing without limit."),
                blocks: [
                    .paragraph(String(localized: "If a log is larger than the chosen size (1, 5, 10, 50 or 100 MB), Hafen keeps only its newer half. This is checked at launch, every hour and right after changing the setting. Default: 5 MB.")),
                    .paragraph(String(localized: "“Unlimited” turns trimming off – then clear large logs yourself in the “Logs” window.")),
                ],
                related: [.logs]),
        ])
    }
}
