<p align="center">
  <img src="docs/img/hafen-icon-256.png" alt="Hafen app icon" width="128" height="128">
</p>

<h1 align="center">Hafen</h1>

<p align="center">
  A native macOS app that runs multiple PHP/MySQL projects locally under freely chosen domains
  (e.g. <code>https://client.test</code>), each with its own PHP version and its own database.
</p>

<p align="center">
  <a href="https://johannheyne.github.io/hafen/"><strong>Website</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/johannheyne/hafen/releases/latest">Download</a>
</p>

Hafen is built on Caddy, PHP-FPM and MySQL 8.4. No Docker, no VM, no account.
The project website lives in [`docs/`](docs/index.html) and is published via GitHub Pages at [johannheyne.github.io/hafen](https://johannheyne.github.io/hafen/).

## Features

- Any number of projects side by side, each with its own domains, document root, PHP version, HTTPS and optional database.
- Per-project PHP settings: memory limit, upload size (also sets `post_max_size`), max execution time, `max_input_vars` (default 5000) and `display_errors`.
- Local HTTPS through Caddy's local CA, trusted once from the setup sheet.
- Optional Apache per project ("Web server" setting) for projects that rely on `.htaccess` files; Caddy stays in front and handles domains and HTTPS.
- WordPress backup import: turns an All-in-One WP Migration `.wpress` file into a ready-to-run project with its own database, with the old addresses replaced automatically.
- Database export/import (`.sql.gz` or `.sql`) and [Adminer](https://www.adminer.org) integration.
- Optional Xdebug per PHP version and optional [Mailpit](https://mailpit.axllent.org) to catch all outgoing mail.
- Folders (including nested folders) for grouping projects, with start/stop per project or folder.
- Menu bar item, launch at login and automatic server start.
- Optional access from the local network, including Bonjour (mDNS) announcements for `.local` domains.
- Built-in update check for Caddy, PHP, MariaDB, MySQL and Adminer.
- Available in English and German; follows the system language.

## Requirements

- macOS 14 or later
- Xcode with Swift 5.10 or later (to build from source; the full Xcode is needed for the universal binary, not just the Command Line Tools)
- [Homebrew](https://brew.sh) (Hafen can offer to install it on first setup)

## Installation / Building from source

```bash
git clone <repository-url> hafen
cd hafen
swift build                   # debug build
swift test                    # run the tests
./scripts/build-app.sh        # creates build/Hafen.app (universal binary: arm64 + x86_64)
open build/Hafen.app
```

`<repository-url>` is the URL of this repository.

### Signing and notarizing

For distribution to other Macs you need a paid Apple Developer account with a "Developer ID Application" certificate in your keychain.

```bash
# once: store notarization credentials in the keychain
xcrun notarytool store-credentials hafen-notary --apple-id <apple-id> --team-id <TEAMID> --password <app-specific-password>

SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=hafen-notary \
VERSION=1.1 BUILD_NUMBER=2 ./scripts/build-app.sh   # -> build/Hafen.app (stapled) + build/Hafen.dmg (notarized, stapled)
```

- `SIGN_IDENTITY` alone signs with the Hardened Runtime without notarizing; `NOTARY_PROFILE` only works together with it.
- `DMG=1` additionally builds `build/Hafen.dmg` (app plus an Applications shortcut) without notarizing, e.g. for a local test DMG. With `NOTARY_PROFILE` the DMG is always built, signed, notarized and stapled.
- To publish: attach `Hafen.dmg` under exactly that filename to a published (not draft, not pre-release) GitHub release, so the website link `/releases/latest/download/Hafen.dmg` works.
- `VERSION` and `BUILD_NUMBER` are optional (defaults: 1.0 / 1).
- Without these variables the app is signed ad hoc: it runs only on the Mac that built it, or on other Macs after right-click -> "Open".

## Usage

1. **Setup** (gear icon): install Caddy, a database and the PHP versions you need. Optionally Adminer, Mailpit, Xdebug and Apache (for projects that need `.htaccess`).
   - If Homebrew is missing, Hafen offers to install it the first time you open Setup. You enter the administrator password, and Hafen runs the official script from brew.sh (`NONINTERACTIVE=1`, sudo via a temporary `SUDO_ASKPASS` helper). Missing Xcode Command Line Tools are installed along with it.
   - Caddy and PHP come from Homebrew (PHP via the `shivammathur/php` tap). Apache (optional) is the Homebrew formula `httpd`.
   - **MySQL 8.4** is downloaded by Hafen as the official Oracle build (MD5-verified, no compilation) to `~/Library/Application Support/Hafen/mysql-dist/`. Intel Macs: 8.4.11 (last Intel build); Apple Silicon: 8.4.13.1.
   - Alternatively, MariaDB via Homebrew. It can no longer be built on Intel Macs (openjdk requires arm64).
2. **"+"**: create a project with a name, domains, folder (document root), PHP version, HTTPS and optionally a database. When you save, macOS asks for the administrator password to update `/etc/hosts`.
3. **Start**: Caddy (ports 80/443), the database and the required PHP-FPM instances start.
   Projects are served to this Mac only: Caddy has to listen on all interfaces as a regular user (macOS only allows ports below 1024 for root otherwise), but it drops requests from other machines without a response. All other services listen on `127.0.0.1` only.
   To test projects from other devices (e.g. a smartphone), turn on **"Allow access from the local network"** under Setup -> General.
   - If the macOS firewall is active, Hafen allows Caddy through itself (and again after Caddy updates when the server starts), after confirmation with the administrator password and without a terminal. If you cancel, the server still starts.
   - For safety, Hafen turns the access off again automatically as soon as the Mac joins a different network (detected via the MAC address of the default gateway, without Location Services). A notice appears in Setup.
   - For `.local` domains, Hafen additionally announces them via Bonjour (mDNS) with the Mac's LAN addresses, so other devices (e.g. an iPad) can open `https://project.local` directly, with no terminal or installation (for HTTPS, confirm the certificate warning once). `.test` domains stay local. Log: `logs/bonjour.log`.
4. Click **"Trust ..."** once in Setup so browsers accept the local HTTPS certificate.
5. **Editing databases**: install **Adminer** in Setup. Then "Open in Adminer" (project -> database) opens the project's database with automatic login, and the toolbar button **"Databases"** opens all databases as `root`.
6. **Unassigned databases** (Setup -> Database -> "Show ..."): databases without a project, for example after "Remove Project Only (Keep Database)", can be deleted there. When creating or editing a project they can be chosen under "Database" as "Existing". Hafen remembers the credentials of removed projects (`detached-databases.json`) and reuses them; for foreign databases a new password is set.

Quit the app to stop all servers. Ports 80/443 must not be in use by other tools (MAMP, Local, Valet, ...).

### Folders

Projects can be grouped into folders in the sidebar:

- Right-click a project ("Move to Folder" -> existing folder or "New Folder ..."), drag and drop it onto a folder heading or a project in the target folder, or use the "List folder" field in the project editor. Right-click a folder to rename it, dissolve it, or create a new project in it.
- A folder exists as long as it contains projects. The expanded/collapsed state is remembered.
- Folders can be nested: create subfolders with a "/" in the name (e.g. "Clients/Agency") in the "List folder" field or under "New Folder ...", or right-click a project in a folder -> "Move to Folder" -> "New Subfolder in ...".
- Move a folder by dragging it onto another folder (or onto "No Folder" for the top level), or right-click -> "Move to".
- Renaming changes only the last part of the name and subfolders move along. Dissolving moves projects and subfolders up one level. Starting/stopping a folder includes its subfolders.
- The play/stop icon on a folder heading (or right-click -> "Start Folder" / "Stop Folder") starts or stops only that folder's sites: if the servers are not running yet, only this folder starts; otherwise it is added to the running sites. Individual projects can be started/stopped the same way (right-click the project or use the button in the detail view). When the last running site is stopped, all servers stop. "Start" in the toolbar starts all intended sites again; the project's "Active" setting is left unchanged.

### Limiting "start all"

Setup -> General defines what "Start All Servers" (toolbar, menu bar) and the automatic start on launch include: "All projects – except excluded ones" (default) or "Only selected projects and folders". Exceptions are set by right-clicking a folder or project -> "On Start All" (or in the project detail view): "Start with all", "Don't start with all", or "Same as …" (enclosing folder or default). The setting is inherited: a project overrides its innermost folder, which overrides parent folders, which override the default. Deviations are marked with a lightning icon in the sidebar. Sites that are not started with "start all" can still be added individually or by folder.

### PHP settings per project

In the project editor: memory limit, upload size (also sets `post_max_size`), max execution time, `max_input_vars` (default 5000) and `display_errors`. Caddy passes them on every request as the FastCGI parameter `PHP_VALUE`, always in full, so projects sharing the same PHP version do not influence each other.

### Database export/import

Project -> Database. Export as `.sql.gz` or `.sql` (`mysqldump` or `mariadb-dump`, without `CREATE DATABASE`). Import of `.sql`/`.sql.gz` either into the emptied database or additively.

### Apache

Caddy does not read `.htaccess` files. For projects that rely on their own rules (redirects, password protection, custom rewrites), install **Apache** in Setup (Homebrew formula `httpd`) and select "Apache" in the project editor under "Web server" (default: "Caddy"). If Apache is not installed, the editor says so and the browser shows an error page until it is.

- Caddy stays in front (domains, HTTPS) and forwards everything with `reverse_proxy` to Apache on `127.0.0.1:8480`, adding `X-Forwarded-For`, `X-Forwarded-Proto` and `X-Forwarded-Host`. Apache reads `.htaccess` itself and passes PHP to the same PHP-FPM process as Caddy would.
- Hafen generates Apache's configuration itself (`apache/httpd.conf` in the data folder). Apache only listens on `127.0.0.1` and only runs while at least one running project uses it. Errors are in the log "apache-error".
- Apache can only be uninstalled (Setup) when no project uses it. Switch those projects to Caddy first.
- Projects on Caddy do not need Apache: for WordPress, Hafen recreates the necessary rewrite rules in the Caddyfile (see the ".htaccess Rules" setting in the project editor). Other `.htaccess` rules are not applied there.

### WordPress import

Use **"Import WordPress"** (the "+" menu next to the search field, the toolbar, or the "Overview" start page) to turn a backup of the [All-in-One WP Migration](https://wordpress.org/plugins/all-in-one-wp-migration/) plugin (`.wpress` file) into a local project. Choose the backup with "Choose Backup…"; Hafen reads it right away and suggests a name, a `.test` domain and a matching PHP version. Set the name, "List folder", "Domain", "Target folder" (must be new or empty; it becomes the document root), PHP version and "HTTPS (local certificate)", then click "Import".

What happens:

- WordPress is downloaded from wordpress.org in the backup's version (checksum verified; the current version if that one is unavailable).
- Plugins, themes and uploads are extracted into the target folder; a fresh `wp-config.php` is written.
- A new database with its own user is created. The dump is rewritten before import: old addresses and paths become the new domain and folder (also inside serialized data), and character sets the server does not know are adjusted.
- Plugins and the theme are re-activated, except ones that get in the way locally (login hiding, security firewalls and, without HTTPS, SSL-forcing plugins). Page builder caches (such as Elementor's) are cleared.
- If something fails, Hafen removes everything it created. If only individual SQL statements fail, the import completes and reports the number of errors. Log: `wpress-import`.

Requirements: not encrypted (export without a password), uncompressed or gzip compression, a single site (no multisite), and a database included. Log in afterwards with the original site's user and password.

### Xdebug

Setup -> PHP Versions. Installed via the `shivammathur/extensions` tap (`xdebug@X.Y`), then switchable per PHP version. When on: `xdebug.mode=debug`, started via trigger (browser extension or `?XDEBUG_TRIGGER=1`), IDE on port 9003. When off, Hafen sets `xdebug.mode=off`.

### Mailpit

Setup -> Components. Catches all mail: PHP `mail()` is redirected via `sendmail_path`, and SMTP is available at `127.0.0.1:1025`. Mailbox: toolbar button "Mails" or `http://127.0.0.1:8025`. Mails are discarded when the servers stop.

### Menu bar and autostart

Setup -> General: a menu bar icon (start/stop servers, open projects), "Open Hafen at login" (login item, only from `Hafen.app`) and "Start servers automatically".

### Updates

In Setup, **"Check for Updates"** looks online for new versions. Hafen also checks automatically at most once per day on launch. Updates found appear in orange in Setup (and on the gear icon) and can be installed individually or all at once. Running services are restarted afterwards.

- **Caddy, PHP, MariaDB**: `brew update` + `brew outdated`. New PHP versions are read from the formulas of the `shivammathur/php` tap (development snapshots excluded). If the `php` formula would jump to a new minor version (e.g. 8.5 -> 8.6), Hafen installs `php@8.5` instead so projects keep their version. After a MariaDB update, `mariadb-upgrade` runs.
  **Intel Macs:** the tap only ships bottles for Apple Silicon, so PHP is compiled from source on install and update (about 20-40 min, high CPU load). Hafen points this out in Setup.
- **MySQL**: only within 8.4 (LTS). The version comes from the Homebrew API (`mysql@8.4`), the MD5 from the official `.md5` file on the Oracle CDN. The old version is removed after a successful start; data is kept.
- **Adminer**: GitHub Releases API, verified via the SHA-256 sum of the release asset.

**Uninstalling PHP:** trash icon in the PHP row (`brew uninstall`). Only possible if no project uses that version; Homebrew also refuses if other packages (e.g. `composer` -> `php`) depend on it.

Updates found are cached in `~/Library/Application Support/Hafen/updates.json`.

## Architecture

| Component | Details |
|---|---|
| Web server | Caddy on ports 80/443, one site block per project, `php_fastcgi` -> PHP-FPM, local CA for HTTPS |
| Apache | optional (Homebrew `httpd`), per project; `127.0.0.1:8480`, reached via Caddy's `reverse_proxy`, uses the same PHP-FPM pools; config generated by Hafen |
| PHP | one `php-fpm` per version in use, port `90XY` (8.3 -> 9083) |
| Database | MySQL 8.4 (official build) or MariaDB on `127.0.0.1:3306` (configurable), `root` without a password; separate database + user per project |
| Database admin | [Adminer](https://www.adminer.org) (a single PHP file, SHA-256 verified) at `http://127.0.0.1:8090` (local only, port configurable), runs with the newest PHP version >= 7.4 |
| Mail | [Mailpit](https://mailpit.axllent.org) (optional) on `127.0.0.1:8025` (web) and `:1025` (SMTP) |
| Domains | managed block `# BEGIN Hafen ... # END Hafen` in `/etc/hosts` |

Runtime data (configuration, database files, logs) lives in `~/Library/Application Support/Hafen/`.
In PHP, both `127.0.0.1` and `localhost` work (the socket is preconfigured).

## Development

Project layout:

| Path | Contents |
|---|---|
| `Sources/Hafen/` | App source code (Swift package, executable target `Hafen`) |
| `Tests/HafenTests/` | Unit tests |
| `Resources/` | App icon and localization (`Localization/*.lproj`) |
| `scripts/` | `build-app.sh`, `check-localization.sh`, `make-icon.sh` |
| `docs/` | Project website (GitHub Pages, branch `main`, folder `/docs`) |

```bash
swift test                          # run the tests
./scripts/check-localization.sh     # verify the German translation against the code
./scripts/make-icon.sh              # regenerate Resources/AppIcon.icns
```

### Localization

Hafen is available in English and German and follows the system language (or the language chosen for Hafen under System Settings -> General -> Language & Region -> Apps). All other languages fall back to English.

- English is the source language: the strings in code (`Text("...")`, `String(localized: "...")`) are the English texts.
- The German translation is in `Resources/Localization/de.lproj/Localizable.strings`; `build-app.sh` copies the `.lproj` folders into the app bundle. If a translation is missing, the English text is shown.
- `./scripts/check-localization.sh` reports missing and surplus translations and translations with wrong placeholders.
- Started directly from Xcode/VS Code (`swift run`, without an app bundle), the app appears in English.

### App icon

`Resources/AppIcon.icns` is generated by `./scripts/make-icon.sh` from `scripts/make-icon.swift` (using only built-in macOS tools: CoreGraphics, `sips`, `iconutil`) and is picked up automatically by `build-app.sh`.

## Contributing

Contributions are welcome. Please open an issue to discuss larger changes first. Before submitting a pull request, make sure `swift test` and `./scripts/check-localization.sh` both pass. User-facing strings are written in English in code, with the German translation added to `Localizable.strings`.

## License

Hafen is released under the [MIT License](LICENSE).
