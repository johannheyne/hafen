# Hafen

macOS-App, mit der mehrere PHP/MySQL-Projekte gleichzeitig lokal unter frei wählbaren Domains laufen
(z. B. `https://kunde.test`), jedes Projekt mit eigener PHP-Version und eigener Datenbank.

## Bauen

```bash
./scripts/build-app.sh        # erzeugt build/Hafen.app (Universal Binary: arm64 + x86_64)
open build/Hafen.app
```

Das App-Icon (`Resources/AppIcon.icns`) wird mit `./scripts/make-icon.sh` aus `scripts/make-icon.swift` erzeugt
(nur macOS-Bordmittel: CoreGraphics, `sips`, `iconutil`) und von `build-app.sh` automatisch eingebunden.

Voraussetzungen: macOS 14+, Xcode/Swift 5.10+, [Homebrew](https://brew.sh).

**Signieren und Notarisieren** (für die Weitergabe an andere Macs; erfordert einen kostenpflichtigen
Apple-Developer-Account mit „Developer ID Application“-Zertifikat im Schlüsselbund):

```bash
# einmalig: Zugangsdaten für den Notarisierungsdienst im Schlüsselbund ablegen
xcrun notarytool store-credentials hafen-notary --apple-id <apple-id> --team-id <TEAMID> --password <app-spezifisches Passwort>

SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=hafen-notary \
VERSION=1.1 BUILD_NUMBER=2 ./scripts/build-app.sh   # → build/Hafen.app (gestapelt) + build/Hafen.zip
```

`SIGN_IDENTITY` allein signiert mit Hardened Runtime ohne Notarisierung; `NOTARY_PROFILE` geht nur zusammen damit.
`VERSION`/`BUILD_NUMBER` sind optional (Standard 1.0 / 1). Ohne diese Variablen wird ad-hoc signiert – die App startet
dann nur auf diesem Mac bzw. auf anderen Macs erst nach Rechtsklick → „Öffnen“.

## Sprachen

Hafen ist auf Deutsch und Englisch verfügbar und folgt der Systemsprache (bzw. der Sprache, die unter
Systemeinstellungen → Allgemein → Sprache & Region → Apps für Hafen gewählt ist). Für alle anderen Sprachen gilt Englisch.

- Englisch ist die Quellsprache: Die Texte im Code (`Text("…")`, `String(localized: "…")`) sind die englischen Texte.
- Die deutsche Übersetzung steht in `Resources/Localization/de.lproj/Localizable.strings`; `build-app.sh` kopiert die
  `.lproj`-Ordner ins App-Bundle. Fehlt eine Übersetzung, erscheint der englische Text.
- `./scripts/check-localization.sh` meldet fehlende, überzählige und Übersetzungen mit falschen Platzhaltern.
- Direkt aus Xcode/VS Code gestartet (`swift run`, ohne App-Bundle) erscheint die App englisch.

## Erste Schritte

1. **Einrichtung** (Zahnrad): Caddy, eine Datenbank und die gewünschten PHP-Versionen installieren.
   - Fehlt Homebrew, bietet Hafen beim ersten Öffnen der Einrichtung an, es zu installieren: Dazu gibst du das
     Administrator-Passwort ein, und Hafen führt das offizielle Skript von brew.sh aus (`NONINTERACTIVE=1`,
     sudo über einen temporären `SUDO_ASKPASS`-Helfer). Fehlende Xcode Command Line Tools werden mitinstalliert.
   - Caddy und PHP kommen aus Homebrew (PHP über den Tap `shivammathur/php`).
   - **MySQL 8.4** lädt Hafen als offiziellen Oracle-Build herunter (MD5-geprüft, keine Kompilierung) nach
     `~/Library/Application Support/Hafen/mysql-dist/`. Intel-Macs: 8.4.11 (letzter Intel-Build), Apple Silicon: 8.4.13.1.
   - Alternativ MariaDB über Homebrew – auf Intel-Macs nicht mehr baubar (openjdk verlangt arm64).
2. **„+“**: Projekt anlegen – Name, Domains, Ordner (Document Root), PHP-Version, HTTPS, optional Datenbank.
   Beim Speichern fragt macOS nach dem Administrator-Passwort, um `/etc/hosts` zu aktualisieren.
3. **Starten**: Caddy (Port 80/443), die Datenbank und die benötigten PHP-FPM-Instanzen laufen los.
   Die Projekte werden nur an diesen Mac ausgeliefert: Caddy muss als normaler Benutzer auf allen Interfaces lauschen
   (macOS erlaubt Ports unter 1024 sonst nur root), bricht Anfragen von anderen Rechnern aber ohne Antwort ab.
   Alle übrigen Dienste lauschen nur auf `127.0.0.1`. Wer Projekte von anderen Geräten (z. B. Smartphone) testen will,
   schaltet in der Einrichtung unter „Allgemein“ **„Zugriff aus dem lokalen Netzwerk erlauben“** ein.
   Ist die macOS-Firewall aktiv, gibt Hafen Caddy dabei (und nach Caddy-Updates beim Serverstart) selbst frei –
   nach Bestätigung per Administrator-Passwort, ohne Terminal; bei Abbruch startet der Server trotzdem.
   Aus Sicherheitsgründen schaltet Hafen den Zugriff automatisch wieder aus, sobald der Mac in ein anderes Netzwerk
   wechselt (Erkennung über die MAC-Adresse des Standard-Gateways, ohne Ortungsdienste); ein Hinweis erscheint in der Einrichtung.
   Domains auf `.local` kündigt Hafen dann zusätzlich per Bonjour (mDNS) mit den LAN-Adressen des Macs an –
   andere Geräte (z. B. ein iPad) rufen `https://projekt.local` direkt auf, ohne Terminal oder Installation
   (bei HTTPS einmal die Zertifikatswarnung bestätigen). `.test`-Domains bleiben lokal; Log: `logs/bonjour.log`.
4. Einmalig in der Einrichtung **„Vertrauen …“** klicken, damit Browser das lokale HTTPS-Zertifikat akzeptieren.
5. **Datenbanken bearbeiten**: In der Einrichtung **Adminer** installieren. Danach öffnet
   „In Adminer öffnen“ (Projekt → Datenbank) die Projekt-DB mit automatischem Login,
   der Toolbar-Button **„Datenbanken“** alle Datenbanken als `root`.
6. **Nicht zugeordnete Datenbanken** (Einrichtung → Datenbank → „Anzeigen …“): Datenbanken ohne Projekt, z. B. nach
   „Nur Projekt entfernen (Datenbank erhalten)“, lassen sich dort löschen. Beim Anlegen/Bearbeiten eines Projekts sind sie
   unter „Datenbank“ als „Bestehende“ auswählbar. Zugangsdaten entfernter Projekte merkt sich Hafen
   (`detached-databases.json`) und übernimmt sie; bei fremden Datenbanken wird ein neues Passwort gesetzt.

**Ordner:** Projekte lassen sich in der Seitenleiste in Ordnern gruppieren – per Rechtsklick
(„In Ordner verschieben“ → vorhandener oder „Neuer Ordner …“), per Drag & Drop auf eine Ordnerüberschrift bzw. ein Projekt
im Zielordner oder im Projekt-Editor über das Feld „Listen-Ordner“. Rechtsklick auf einen Ordner: umbenennen, auflösen
oder ein neues Projekt darin anlegen. Ein Ordner existiert, solange er Projekte enthält; der Auf-/Zuklapp-Zustand wird gemerkt.
Ordner lassen sich verschachteln: Unterordner entstehen über ein „/“ im Namen (z. B. „Kunden/Agentur“) im Feld „Listen-Ordner“
bzw. bei „Neuer Ordner …“ oder per Rechtsklick auf ein Projekt im Ordner → „In Ordner verschieben“ → „Neuer Unterordner in „X“ …“. Ein Ordner lässt sich per Drag & Drop
auf einen anderen Ordner (bzw. auf „Ohne Ordner“ für die oberste Ebene) oder per Rechtsklick → „Verschieben nach“ verschieben.
Umbenennen ändert nur den letzten Teil des Namens, Unterordner wandern mit; Auflösen lässt Projekte und Unterordner eine
Ebene nach oben rücken. Starten/Beenden eines Ordners umfasst seine Unterordner.
Über das ▶/■-Symbol an der Ordnerüberschrift (oder Rechtsklick → „Ordner starten/beenden“) lassen sich nur die Seiten
eines Ordners starten bzw. beenden: Laufen die Server noch nicht, startet nur dieser Ordner; sonst kommt er zu den
laufenden Seiten hinzu. Genauso lassen sich einzelne Projekte starten/beenden (Rechtsklick auf das Projekt oder Button in der
Detailansicht). Wird die letzte laufende Seite beendet, stoppen alle Server. „Starten“ in der Toolbar startet
wieder alle dafür vorgesehenen Seiten; die Einstellung „Aktiv“ des Projekts bleibt dabei unverändert.

**Gesamtstart eingrenzen:** Was „Alle Server starten“ (Toolbar, Menüleiste) und der automatische Start beim Öffnen
mitnehmen, legt Einrichtung → Allgemein fest: „Alle Projekte – außer ausgeschlossenen“ (Standard) oder „Nur ausgewählte
Projekte und Ordner“. Ausnahmen per Rechtsklick auf Ordner oder Projekt → „Beim Gesamtstart“ (bzw. in der Projekt-Detailansicht):
„Mitstarten“, „Nicht mitstarten“ oder wie Ordner/Grundeinstellung. Die Festlegung vererbt sich: Das Projekt schlägt den innersten Ordner, dieser die
übergeordneten Ordner, diese die Grundeinstellung. Abweichungen zeigt ein Blitz-Symbol in der Seitenleiste; nicht mitgestartete Seiten lassen sich
weiterhin einzeln oder per Ordner dazuschalten.

**PHP-Einstellungen pro Projekt** (Projekt bearbeiten): Speicherlimit, Upload-Größe (setzt auch `post_max_size`),
maximale Laufzeit, `max_input_vars` (Standard 5000) und `display_errors`. Caddy übergibt sie bei jeder Anfrage als FastCGI-Parameter `PHP_VALUE` – immer
vollständig, damit sich Projekte mit derselben PHP-Version nicht gegenseitig beeinflussen.

**Datenbank exportieren/importieren** (Projekt → Datenbank): Export als `.sql.gz` oder `.sql` (`mysqldump` bzw.
`mariadb-dump`, ohne `CREATE DATABASE`). Import von `.sql`/`.sql.gz` wahlweise in die geleerte Datenbank oder ergänzend.

**Xdebug** (Einrichtung → PHP-Versionen): Installation über den Tap `shivammathur/extensions` (`xdebug@X.Y`), danach pro
PHP-Version ein-/ausschaltbar. Eingeschaltet: `xdebug.mode=debug`, Start per Trigger (Browser-Erweiterung oder
`?XDEBUG_TRIGGER=1`), IDE auf Port 9003. Ausgeschaltet setzt Hafen `xdebug.mode=off`.

**Mailpit** (Einrichtung → Komponenten): fängt alle Mails ab – PHP `mail()` wird per `sendmail_path` umgeleitet,
SMTP ist unter `127.0.0.1:1025` erreichbar. Postfach: Toolbar-Button „Mails“ bzw. `http://127.0.0.1:8025`.
Mails werden beim Stoppen der Server verworfen.

**Menüleiste & Autostart** (Einrichtung → Allgemein): Symbol in der Menüleiste (Server starten/stoppen, Projekte öffnen),
„Hafen beim Anmelden öffnen“ (Anmeldeobjekt, nur aus `Hafen.app`) und „Server automatisch starten“.

Beenden der App stoppt alle Server. Ports 80/443 dürfen nicht von anderen Tools (MAMP, Local, Valet …) belegt sein.

## Updates

In der Einrichtung sucht **„Nach Updates suchen“** online nach neuen Versionen; zusätzlich prüft Hafen
automatisch höchstens einmal pro Tag beim Start. Gefundene Updates erscheinen orange in der Einrichtung
(und am Zahnrad-Symbol) und lassen sich einzeln oder gesammelt installieren. Laufende Dienste werden danach neu gestartet.

- **Caddy, PHP, MariaDB**: `brew update` + `brew outdated`. Neue PHP-Versionen werden aus den Formeln des Taps
  `shivammathur/php` gelesen (Entwicklungs-Snapshots ausgenommen). Würde die Formel `php` auf eine neue Minor-Version
  springen (z. B. 8.5 → 8.6), installiert Hafen stattdessen `php@8.5`, damit Projekte ihre Version behalten.
  Nach einem MariaDB-Update läuft `mariadb-upgrade`.
  **Intel-Macs:** Der Tap liefert nur Bottles für Apple Silicon – PHP wird bei Installation und Update aus dem
  Quellcode kompiliert (ca. 20–40 Min., hohe CPU-Last). Hafen weist in der Einrichtung darauf hin.
- **MySQL**: nur innerhalb von 8.4 (LTS). Version aus der Homebrew-API (`mysql@8.4`), MD5 aus der offiziellen
  `.md5`-Datei im Oracle-CDN. Die alte Version wird nach erfolgreichem Start entfernt; die Daten bleiben erhalten.
- **Adminer**: GitHub-Releases-API, geprüft über die SHA-256-Summe des Release-Assets.

**PHP deinstallieren:** Papierkorb-Symbol in der PHP-Zeile (`brew uninstall`). Nur möglich, wenn kein Projekt die
Version verwendet; Homebrew verweigert es außerdem, wenn andere Pakete (z. B. `composer` → `php`) davon abhängen.

Gefundene Updates werden in `~/Library/Application Support/Hafen/updates.json` zwischengespeichert.

## Aufbau

| Komponente | Details |
|---|---|
| Webserver | Caddy, ein Site-Block pro Projekt, `php_fastcgi` → PHP-FPM, lokale CA für HTTPS |
| PHP | ein `php-fpm` pro genutzter Version, Port `90XY` (8.3 → 9083) |
| Datenbank | MySQL 8.4 (offizieller Build) oder MariaDB auf `127.0.0.1:3306` (einstellbar), `root` ohne Passwort; pro Projekt eigene DB + User |
| Datenbank-Verwaltung | [Adminer](https://www.adminer.org) (eine PHP-Datei, SHA-256-geprüft) unter `http://127.0.0.1:8090` (nur lokal, Port einstellbar), läuft mit der neuesten PHP-Version ≥ 7.4 |
| Mails | [Mailpit](https://mailpit.axllent.org) (optional) auf `127.0.0.1:8025` (Web) und `:1025` (SMTP) |
| Domains | verwalteter Block `# BEGIN Hafen … # END Hafen` in `/etc/hosts` |

Laufzeitdaten (Konfiguration, Datenbankdateien, Logs): `~/Library/Application Support/Hafen/`.
In PHP funktioniert sowohl `127.0.0.1` als auch `localhost` (Socket ist vorkonfiguriert).
