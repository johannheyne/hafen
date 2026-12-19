import SwiftUI
import AppKit

struct ProjectEditorSheet: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss

    let mode: EditorMode
    let onSaved: (Project) -> Void

    @State private var name = ""
    @State private var group = ""
    @State private var domainsText = ""
    @State private var documentRoot = ""
    @State private var phpVersion = ""
    @State private var https = true
    @State private var rewriteMode: RewriteMode = .automatic
    @State private var backend: ServerBackend = .caddy
    /// Erkennung aus .htaccess/wp-config.php im gewählten Ordner.
    @State private var detected: WordPressInfo?
    @State private var php = PHPSettings()
    @State private var maxExecutionText = ""
    @State private var maxInputVarsText = ""
    /// Datenbank-Auswahl für Projekte ohne Datenbank.
    enum DatabaseChoice: Hashable { case none, new, existing(String) }
    @State private var dbChoice: DatabaseChoice = .new
    @State private var dbName = ""
    @State private var validationError: String?
    @State private var saving = false
    @State private var dumpCandidates: [URL] = []
    @State private var selectedDump: URL?
    /// Nur beim Anlegen: leerer/bestehender Ordner, WordPress-Backup oder neue WordPress-Installation.
    enum StartMode: Hashable { case folder, backup, wordpress }
    @State private var startMode: StartMode = .folder
    @State private var backup = WPressSelection()
    @State private var wordPress = WordPressSetup()
    /// Nur beim Anlegen: Ordner, aus dessen `.hafen/project.json` das Formular zuletzt gefüllt wurde
    /// (jeder Ordner nur einmal, damit spätere Änderungen nicht überschrieben werden).
    @State private var configFolder: String?
    /// Gespeicherte Datenbank aus `.hafen/project.json`: Name samt Benutzer und Passwort werden übernommen,
    /// solange die Auswahl auf diese Datenbank zeigt.
    @State private var configDatabase: DatabaseInfo?
    /// „Beim Gesamtstart“ aus `.hafen/project.json` (im Editor sonst nicht einstellbar).
    @State private var configStartWithAll: Bool?

    private var existing: Project? {
        if case .edit(let p) = mode { return p } else { return nil }
    }
    private var hasDatabase: Bool { existing?.database != nil }
    /// WordPress wird in einen neuen bzw. leeren Ordner installiert (Backup oder Neuinstallation).
    private var installsWordPress: Bool { existing == nil && startMode != .folder }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                if existing == nil {
                    Section("Start with") {
                        Picker("Start with", selection: $startMode) {
                            Text("Existing folder").tag(StartMode.folder)
                            Text("WordPress backup (.wpress)").tag(StartMode.backup)
                            Text("New WordPress installation").tag(StartMode.wordpress)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                        if startMode == .backup {
                            WPressBackupPicker(selection: $backup, onLoaded: applySuggestions)
                        }
                        // Ordner vor Name/Domains wählen: daraus werden Name und Domain vorgeschlagen.
                        documentRootFields
                    }
                }
                Section {
                    TextField("Name", text: $name, prompt: Text("Client project"))
                        .infoButton(.projectName)
                    HStack {
                        TextField("List folder", text: $group, prompt: Text("No folder"))
                            .help("Separate subfolders with “/”, e.g. Clients/Agency")
                        if !engine.groups.isEmpty {
                            Menu {
                                ForEach(engine.groups, id: \.self) { g in
                                    Button(ProjectRules.groupDisplayName(g)) { group = g }
                                }
                                Divider()
                                Button("No folder") { group = "" }
                            } label: { Image(systemName: "folder") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("Choose existing folder")
                        }
                        HelpButton(.listFolder)
                    }
                    TextField("Domains", text: $domainsText, prompt: Text("client.test, www.client.test"))
                        .infoButton(.domains)
                    Text("Freely selectable, separate multiple domains with commas. Recommended: .test extension")
                        .font(.appCaption).foregroundStyle(.secondary)
                    // Beim Bearbeiten bleibt der Ordner hier; beim Anlegen steht er oben unter „Start with“.
                    if existing != nil { documentRootFields }
                }
                if installsWordPress && startMode == .wordpress { wordPressSection }
                Section {
                    Picker("PHP version", selection: $phpVersion) {
                        ForEach(engine.sortedPHPVersions, id: \.self) { Text("PHP \(engine.phpDisplayVersion($0))").tag($0) }
                        if !phpVersion.isEmpty && engine.phpInstalled[phpVersion] == nil {
                            Text("PHP \(phpVersion) (not installed)").tag(phpVersion)
                        }
                    }
                    .infoButton(.phpVersion)
                    if engine.phpInstalled.isEmpty {
                        Text("No PHP version installed – see Setup.").font(.appCaption).foregroundStyle(.orange)
                    }
                    Toggle("HTTPS (local certificate)", isOn: $https)
                        .infoButton(.https)
                    Picker("Web server", selection: $backend) {
                        ForEach(ServerBackend.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .infoButton(.webServer)
                    if backend == .apache && !engine.apacheInstalled {
                        Text("Apache is not installed. Install it under Setup.").font(.appCaption).foregroundStyle(.orange)
                    }
                }
                rewriteSection
                Section {
                    TextField("Memory limit (memory_limit)", text: $php.memoryLimit, prompt: Text("512M"))
                        .infoButton(.memoryLimit)
                    TextField("Max. upload size", text: $php.uploadMaxSize, prompt: Text("256M"))
                        .infoButton(.uploadSize)
                    TextField("Max. runtime (seconds)", text: $maxExecutionText, prompt: Text("300"))
                        .infoButton(.maxRuntime)
                    TextField("Max. input variables (max_input_vars)", text: $maxInputVarsText, prompt: Text("5000"))
                        .infoButton(.maxInputVars)
                    Toggle("Show errors in browser (display_errors)", isOn: $php.displayErrors)
                        .infoButton(.displayErrors)
                } header: {
                    HStack {
                        Text("PHP Settings")
                        HelpButton(.phpSettings)
                        Spacer()
                        if php != PHPSettings() || maxExecutionText != "\(PHPSettings().maxExecutionTime)"
                            || maxInputVarsText != "\(PHPSettings().maxInputVars)" {
                            Button("Default") {
                                php = PHPSettings()
                                maxExecutionText = "\(php.maxExecutionTime)"
                                maxInputVarsText = "\(php.maxInputVars)"
                            }
                            .buttonStyle(.borderless).font(.appCaption)
                        }
                    }
                } footer: {
                    Text("Applies to this project only. The upload size also sets post_max_size.")
                        .font(.appCaption).foregroundStyle(.secondary)
                }
                Section("Database") {
                    if let db = existing?.database {
                        LabeledContent("Database", value: db.name)
                            .infoButton(.projectDatabase)
                    } else if installsWordPress {
                        LabeledContent("Database", value: String(localized: "Create new database + user"))
                            .infoButton(.projectDatabase)
                        newDatabaseFields
                    } else {
                        Picker("Database", selection: $dbChoice) {
                            Text("None").tag(DatabaseChoice.none)
                            Text("Create new database + user").tag(DatabaseChoice.new)
                            if !engine.orphanDatabases.isEmpty {
                                Divider()
                                ForEach(engine.orphanDatabases) { db in
                                    Text("Existing: \(db.name)").tag(DatabaseChoice.existing(db.name))
                                }
                            }
                        }
                        .infoButton(.projectDatabase)
                        switch dbChoice {
                        case .new:
                            newDatabaseFields
                            dumpImportFields
                        case .existing(let name):
                            if let stored = configDatabase, stored.name == name {
                                Text("The credentials from .hafen/project.json (user \(stored.user)) will be used.")
                                    .font(.appCaption).foregroundStyle(.secondary)
                            } else if let orphan = engine.orphanDatabases.first(where: { $0.name == name }) {
                                Text(orphan.knownCredentials != nil
                                     ? String(localized: "The saved credentials (user \(orphan.knownCredentials!.user)) will be reused.")
                                     : String(localized: "A new password will be set for user \(orphan.users.first ?? String(localized: "(new)")). Please adjust existing configurations (e.g. wp-config.php)."))
                                    .font(.appCaption).foregroundStyle(orphan.knownCredentials != nil ? Color.secondary : Color.orange)
                            }
                        case .none:
                            EmptyView()
                        }
                        if engine.loadingOrphans {
                            HStack { ProgressView().controlSize(.small); Text("Searching for existing databases…").font(.appCaption) }
                        } else if let error = engine.orphanError, engine.database != nil {
                            Text("Existing databases could not be loaded: \(error)")
                                .font(.appCaption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .themedContentBackground()
            .disabled(saving)

            if let validationError {
                Text(validationError).foregroundStyle(.red).font(.appCallout).padding(.horizontal, 20)
            }

            HStack {
                if saving {
                    ProgressView().controlSize(.small)
                    Text(engine.busy ?? "").font(.appCallout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(saving)
                Button(existing == nil ? String(localized: "Create") : String(localized: "Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || (installsWordPress && startMode == .backup && backup.package == nil))
            }
            .padding(20)
        }
        .frame(width: 540)
        // Hintergrund auch hinter dem Footer setzen (das Form deckt nur seinen eigenen Bereich ab).
        .themedContentBackground()
        .onAppear(perform: load)
        .onChange(of: documentRoot) { detectWordPress(); updateDumpCandidates(); loadProjectConfig() }
        .onChange(of: engine.orphanDatabases) { preferExistingConfigDatabase() }
        .task { if !hasDatabase && engine.database != nil { await engine.loadOrphanDatabases() } }
    }

    private func load() {
        defer {
            maxExecutionText = "\(php.maxExecutionTime)"
            maxInputVarsText = "\(php.maxInputVars)"
            detectWordPress()
            updateDumpCandidates()
        }
        if let p = existing {
            name = p.name
            group = p.group ?? ""
            domainsText = p.domains.joined(separator: ", ")
            documentRoot = p.documentRoot
            phpVersion = p.phpVersion
            https = p.https
            rewriteMode = p.rewriteMode
            backend = p.backend
            php = p.php
            dbChoice = .none
        } else {
            phpVersion = engine.sortedPHPVersions.first ?? ""
            if case .new(let preset) = mode { group = preset ?? "" }
        }
    }

    /// Neue Datenbank: optionaler Name (sonst aus dem Projektnamen).
    @ViewBuilder private var newDatabaseFields: some View {
        TextField("Database name", text: $dbName, prompt: Text("automatic"))
        if engine.orphanDatabases.contains(where: { $0.name == ProjectRules.identifier(from: dbName, maxLength: 64) }) {
            Text(installsWordPress
                 ? String(localized: "An unassigned database with this name already exists – please choose a different name.")
                 : String(localized: "An unassigned database with this name already exists – please select it above as “Existing”."))
                .font(.appCaption).foregroundStyle(.orange)
        }
    }

    /// Dump-Import: nur beim Anlegen mit vorhandenem Ordner und neuer Datenbank.
    private var offersDumpImport: Bool { existing == nil && startMode == .folder && dbChoice == .new }

    /// Auswahl eines gefundenen SQL-Dumps, der nach dem Anlegen in die neue Datenbank importiert wird.
    @ViewBuilder private var dumpImportFields: some View {
        if offersDumpImport && !dumpCandidates.isEmpty {
            Picker("Import dump", selection: $selectedDump) {
                Text("Don’t import").tag(URL?.none)
                Divider()
                ForEach(dumpCandidates, id: \.self) { url in
                    Text(verbatim: dumpLabel(url)).tag(URL?.some(url))
                }
            }
            Text("The dump is imported into the new database after the project is created. For WordPress folders, the table prefix and URLs are adapted to the project.")
                .font(.appCaption).foregroundStyle(.secondary)
        }
    }

    private func dumpLabel(_ url: URL) -> String {
        let root = URL(fileURLWithPath: (documentRoot as NSString).expandingTildeInPath).standardizedFileURL
        let folder = url.deletingLastPathComponent().standardizedFileURL
        if folder == root { return url.lastPathComponent }
        if folder == root.appendingPathComponent(ProjectConfigFile.folderName).standardizedFileURL {
            return ProjectConfigFile.folderName + "/" + url.lastPathComponent
        }
        return "../" + url.lastPathComponent
    }

    /// Kandidatenliste neu bestimmen; bei Änderung wird der neueste Dump vorausgewählt.
    private func updateDumpCandidates() {
        let found = existing == nil ? DumpDiscovery.candidates(documentRoot: documentRoot) : []
        if found != dumpCandidates {
            dumpCandidates = found
            selectedDump = found.first
        }
    }

    /// Angaben für eine neue WordPress-Installation. Leere Felder: Vorschläge (grau) werden übernommen.
    private var wordPressSection: some View {
        Section {
            TextField("Site title", text: $wordPress.title,
                      prompt: Text(name.isEmpty ? String(localized: "Project name") : name))
            TextField("Admin username", text: $wordPress.adminUser, prompt: Text(verbatim: "admin"))
            HStack {
                TextField("Admin password", text: $wordPress.adminPassword)
                    .font(.system(.body, design: .monospaced))
                Button("Generate") { wordPress.adminPassword = WordPressInstall.generatePassword() }
                    .help("Generate a new strong password")
            }
            TextField("Admin email", text: $wordPress.adminEmail,
                      prompt: Text(verbatim: WordPressInstall.defaultEmail(domains: ProjectRules.parseDomains(domainsText))))
            TextField("Table prefix", text: $wordPress.tablePrefix, prompt: Text(verbatim: "wp_"))
            Picker("Language", selection: $wordPress.locale) {
                ForEach(WordPressInstall.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
            }
        } header: {
            HStack {
                Text("WordPress")
                HelpButton(.wordpressInstall)
            }
        } footer: {
            Text("Hafen installs the current WordPress version. Note the password – you need it to log in.")
                .font(.appCaption).foregroundStyle(.secondary)
        }
    }

    /// Ordnerauswahl (Document Root) samt Hinweis bei WordPress-Installation.
    @ViewBuilder private var documentRootFields: some View {
        HStack {
            TextField("Folder (Document Root)", text: $documentRoot,
                      prompt: installsWordPress ? Text("/path/to/new/project") : Text("/path/to/project/public"))
            Button("Choose…", action: chooseFolder)
            HelpButton(installsWordPress ? (startMode == .backup ? .wpressTarget : .wordpressInstall) : .documentRoot)
        }
        if installsWordPress {
            Text("The folder must be new or empty. WordPress will be installed there.")
                .font(.appCaption).foregroundStyle(.secondary)
        }
        if existing == nil, let configFolder, configFolder == normalizedFolder(documentRoot) {
            Text("Settings loaded from .hafen/project.json.")
                .font(.appCaption).foregroundStyle(.secondary)
        }
    }

    private func normalizedFolder(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    /// Beim Anlegen: Enthält der gewählte Ordner `.hafen/project.json` (Einstellungen eines früheren Projekts),
    /// wird das Formular daraus gefüllt – einmal je Ordner. Anders als bei den Vorschlägen aus einem Backup
    /// werden dabei alle Felder gesetzt: Die Datei beschreibt genau dieses Projekt und wurde mit dem Ordner
    /// bewusst gewählt. Nur ein vorgegebener Listenordner bleibt, und nicht installierte PHP-Versionen werden
    /// nicht übernommen.
    private func loadProjectConfig() {
        guard existing == nil, !documentRoot.isEmpty else { return }
        let folder = normalizedFolder(documentRoot)
        guard folder != configFolder, let config = ProjectConfigFile.load(documentRoot: folder) else { return }
        configFolder = folder
        if !config.name.isEmpty { name = config.name }
        if !config.domains.isEmpty { domainsText = config.domains.joined(separator: ", ") }
        if group.isEmpty, let g = config.group { group = g }
        if engine.phpInstalled[config.phpVersion] != nil { phpVersion = config.phpVersion }
        https = config.https
        rewriteMode = config.rewriteMode
        backend = config.backend
        php = config.php
        maxExecutionText = "\(php.maxExecutionTime)"
        maxInputVarsText = "\(php.maxInputVars)"
        configStartWithAll = config.startWithAll
        configDatabase = config.database
        if let db = config.database {
            dbChoice = .new
            dbName = db.name
            preferExistingConfigDatabase()
        } else {
            dbChoice = .none
            dbName = ""
        }
    }

    /// Gibt es die Datenbank aus `.hafen/project.json` noch (nicht zugeordnet) auf dem Server, wird sie mit den
    /// gespeicherten Zugangsdaten zugeordnet statt neu angelegt. Wird auch aufgerufen, wenn die Liste der nicht
    /// zugeordneten Datenbanken erst nach dem Laden der Datei eintrifft – aber nur, solange die Auswahl noch
    /// unverändert auf „neu“ mit diesem Namen steht.
    private func preferExistingConfigDatabase() {
        guard existing == nil, !installsWordPress, let db = configDatabase,
              dbChoice == .new, dbName == db.name,
              engine.orphanDatabases.contains(where: { $0.name == db.name }) else { return }
        dbChoice = .existing(db.name)
        dbName = ""
    }

    /// Vorschläge aus dem Backup – nur für leere Felder.
    private func applySuggestions(_ p: WPressPackage, file: URL) {
        if name.isEmpty {
            var base = file.deletingPathExtension().lastPathComponent
            if let host = p.siteURL.flatMap({ URL(string: $0)?.host }), !host.isEmpty { base = host.replacingOccurrences(of: "www.", with: "") }
            name = base
        }
        if domainsText.isEmpty {
            domainsText = ProjectRules.identifier(from: name, maxLength: 40).replacingOccurrences(of: "_", with: "-") + ".test"
        }
        if let mm = WPressImport.majorMinor(p.phpVersion), engine.phpInstalled[mm] != nil { phpVersion = mm }
    }

    private func detectWordPress() {
        let path = (documentRoot as NSString).expandingTildeInPath
        detected = path.isEmpty ? nil : WordPressSite.load(documentRoot: path)
    }

    private static func label(_ mode: RewriteMode) -> String {
        switch mode {
        case .automatic: return String(localized: "Automatic")
        case .none: return String(localized: "None")
        case .wordpress: return String(localized: "WordPress")
        case .multisiteSubdirectory: return String(localized: "WordPress Multisite (subdirectories)")
        case .multisiteSubdomain: return String(localized: "WordPress Multisite (subdomains)")
        }
    }

    /// Effektiver Modus (Automatik aufgelöst).
    private var effectiveRules: RewriteRules? { WordPressSite.resolve(mode: rewriteMode, info: detected) }

    @ViewBuilder private var rewriteSection: some View {
        if backend == .apache {
            Section {
                Text("Apache reads the project’s .htaccess files itself.").font(.appCaption).foregroundStyle(.secondary)
                    .infoButton(.webServer)
            } header: {
                Text("Rewrite Rules")
            }
        } else {
            caddyRewriteSection
        }
    }

    @ViewBuilder private var caddyRewriteSection: some View {
        Section {
            Picker(".htaccess rules", selection: $rewriteMode) {
                ForEach(RewriteMode.allCases, id: \.self) { mode in
                    if mode == .automatic {
                        Text(detected.map { String(localized: "Automatic (detected: \(Self.label($0.mode)))") }
                             ?? String(localized: "Automatic (nothing detected)")).tag(mode)
                    } else {
                        Text(Self.label(mode)).tag(mode)
                    }
                }
            }
            .infoButton(.rewriteRules)
            if let rules = effectiveRules, rules.base != "/" {
                LabeledContent("RewriteBase", value: rules.base)
            }
            if let rules = effectiveRules, rules.mode.isMultisite {
                if let p = existing {
                    let current = engine.projects.first(where: { $0.id == p.id }) ?? p
                    if current.multisiteDomains.isEmpty {
                        Text("No additional domains from the database yet.").font(.appCaption).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Multisite domains") {
                            Text(current.multisiteDomains.joined(separator: "\n")).textSelection(.enabled)
                        }
                        .infoButton(.multisiteDomains)
                    }
                    if let status = engine.multisiteStatus[p.id] {
                        if let error = status.error {
                            Text("Couldn’t read domains: \(error)").font(.appCaption).foregroundStyle(.orange)
                        }
                        if !status.ignored.isEmpty {
                            Text("Ignored (not a subdomain of this project’s domains or already used): \(status.ignored.joined(separator: ", "))")
                                .font(.appCaption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Read Domains from Database Again") { Task { await engine.rereadMultisiteDomains() } }
                        .disabled(engine.busy != nil || engine.database == nil)
                        .infoButton(.multisiteDomains)
                }
            }
        } header: {
            Text("Rewrite Rules")
        } footer: {
            Text("Caddy doesn’t read .htaccess files. Hafen recreates the WordPress rules. For multisite networks, subdomains of the project’s domains are read from the database (wp_blogs) and added to Caddy and /etc/hosts.")
                .font(.appCaption).foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Select")
        if !documentRoot.isEmpty { panel.directoryURL = URL(fileURLWithPath: documentRoot) }
        if panel.runModal() == .OK, let url = panel.url {
            documentRoot = url.path
            if name.isEmpty {
                let folder = url.lastPathComponent == "public" ? url.deletingLastPathComponent().lastPathComponent : url.lastPathComponent
                name = folder
                if domainsText.isEmpty {
                    domainsText = ProjectRules.identifier(from: folder, maxLength: 40).replacingOccurrences(of: "_", with: "-") + ".test"
                }
            }
        }
    }

    private func save() {
        var project = existing ?? Project(name: "", domains: [], documentRoot: "", phpVersion: "")
        project.name = name.trimmingCharacters(in: .whitespaces)
        project.group = ProjectRules.normalizedGroup(group, existing: engine.groups)
        project.domains = ProjectRules.parseDomains(domainsText)
        project.documentRoot = (documentRoot as NSString).expandingTildeInPath
        project.phpVersion = phpVersion
        project.https = https
        project.rewriteMode = rewriteMode
        project.backend = backend
        if existing == nil { project.startWithAll = configStartWithAll }
        guard let maxExecution = Int(maxExecutionText.trimmingCharacters(in: .whitespaces)) else {
            validationError = String(localized: "The maximum runtime must be a number (seconds, 0 = unlimited).")
            return
        }
        guard let maxInputVars = Int(maxInputVarsText.trimmingCharacters(in: .whitespaces)) else {
            validationError = String(localized: "max_input_vars must be a number.")
            return
        }
        var php = php
        php.memoryLimit = php.memoryLimit.trimmingCharacters(in: .whitespaces).uppercased()
        php.uploadMaxSize = php.uploadMaxSize.trimmingCharacters(in: .whitespaces).uppercased()
        php.maxExecutionTime = maxExecution
        php.maxInputVars = maxInputVars
        project.php = php

        if !hasDatabase {
            switch installsWordPress ? .new : dbChoice {
            case .none:
                project.database = nil
            case .new:
                var db = engine.suggestedDatabase(for: dbName.isEmpty ? project.name : dbName)
                if !dbName.isEmpty {
                    db.name = ProjectRules.identifier(from: dbName, maxLength: 64)
                    db.user = String(db.name.prefix(32))
                    // Datenbank aus .hafen/project.json: gespeicherten Benutzer und Passwort verwenden
                    // (passt dann zu einer vorhandenen wp-config.php).
                    if let stored = configDatabase, stored.name == db.name { db = stored }
                    if engine.orphanDatabases.contains(where: { $0.name == db.name }) {
                        validationError = installsWordPress
                            ? String(localized: "The database \(db.name) already exists – please choose a different name.")
                            : String(localized: "The database \(db.name) already exists – please select it as “Existing”.")
                        return
                    }
                }
                project.database = db
            case .existing(let name):
                guard let orphan = engine.orphanDatabases.first(where: { $0.name == name }) else {
                    validationError = String(localized: "The database \(name) is no longer available.")
                    return
                }
                let suggested = String(ProjectRules.identifier(from: name, maxLength: 32))
                // Datenbank aus .hafen/project.json: mit den dort gespeicherten Zugangsdaten zuordnen
                // (Benutzer und Passwort werden beim Anlegen auf diese Werte gesetzt).
                if let stored = configDatabase, stored.name == name {
                    project.database = stored
                } else {
                    project.database = orphan.credentials(suggestedUser: suggested)
                }
            }
        }

        if installsWordPress {
            if documentRoot.trimmingCharacters(in: .whitespaces).isEmpty {
                validationError = String(localized: "Please choose a target folder.")
                return
            }
            if !WPressImport.isFolderEmpty(URL(fileURLWithPath: project.documentRoot)) {
                validationError = String(localized: "The target folder is not empty.")
                return
            }
        }
        if let error = engine.validate(project, requireFolder: !installsWordPress) {
            validationError = error
            return
        }
        if installsWordPress && startMode == .wordpress,
           let error = WordPressInstall.validationError(
               WordPressInstall.resolved(wordPress, projectName: project.name, domains: project.domains)) {
            validationError = error
            return
        }
        let archive = backup.archive
        let dumpToImport = offersDumpImport && project.database != nil ? selectedDump : nil
        if installsWordPress && startMode == .backup && (archive == nil || backup.package == nil) { return }
        validationError = nil
        saving = true
        Task {
            let result: Project?
            switch (existing == nil ? startMode : .folder, archive) {
            case (.backup, let archive?):
                result = await engine.importWPress(archive: archive, project: project)
            case (.wordpress, _):
                result = await engine.installWordPress(project: project, setup: wordPress)
            default:
                let ok = existing == nil ? await engine.add(project) : await engine.update(project)
                result = ok ? project : nil
                // Neue, leere Datenbank: Dump direkt importieren (Fehler zeigt die Engine; das Projekt bleibt bestehen)
                if ok, let dumpToImport {
                    await engine.importDatabase(into: project, from: dumpToImport, replace: false)
                }
            }
            saving = false
            if let result {
                onSaved(result)
                dismiss()
            }
        }
    }
}
