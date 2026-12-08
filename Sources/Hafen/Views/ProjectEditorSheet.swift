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

    private var existing: Project? {
        if case .edit(let p) = mode { return p } else { return nil }
    }
    private var hasDatabase: Bool { existing?.database != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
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
                    HStack {
                        TextField("Folder (Document Root)", text: $documentRoot, prompt: Text("/path/to/project/public"))
                        Button("Choose…", action: chooseFolder)
                        HelpButton(.documentRoot)
                    }
                }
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
                            TextField("Database name", text: $dbName, prompt: Text("automatic"))
                            if engine.orphanDatabases.contains(where: { $0.name == ProjectRules.identifier(from: dbName, maxLength: 64) }) {
                                Text("An unassigned database with this name already exists – please select it above as “Existing”.")
                                    .font(.appCaption).foregroundStyle(.orange)
                            }
                        case .existing(let name):
                            if let orphan = engine.orphanDatabases.first(where: { $0.name == name }) {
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

            if let validationError {
                Text(validationError).foregroundStyle(.red).font(.appCallout).padding(.horizontal, 20)
            }

            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing == nil ? String(localized: "Create") : String(localized: "Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving)
            }
            .padding(20)
        }
        .frame(width: 520)
        .onAppear(perform: load)
        .onChange(of: documentRoot) { detectWordPress() }
        .task { if !hasDatabase && engine.database != nil { await engine.loadOrphanDatabases() } }
    }

    private func load() {
        defer {
            maxExecutionText = "\(php.maxExecutionTime)"
            maxInputVarsText = "\(php.maxInputVars)"
            detectWordPress()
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
            switch dbChoice {
            case .none:
                project.database = nil
            case .new:
                var db = engine.suggestedDatabase(for: dbName.isEmpty ? project.name : dbName)
                if !dbName.isEmpty {
                    db.name = ProjectRules.identifier(from: dbName, maxLength: 64)
                    db.user = String(db.name.prefix(32))
                    if engine.orphanDatabases.contains(where: { $0.name == db.name }) {
                        validationError = String(localized: "The database \(db.name) already exists – please select it as “Existing”.")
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
                project.database = orphan.credentials(suggestedUser: suggested)
            }
        }

        if let error = engine.validate(project) {
            validationError = error
            return
        }
        validationError = nil
        saving = true
        Task {
            let ok = existing == nil ? await engine.add(project) : await engine.update(project)
            saving = false
            if ok {
                onSaved(project)
                dismiss()
            }
        }
    }
}
