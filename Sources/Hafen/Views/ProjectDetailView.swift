import SwiftUI
import AppKit

struct ProjectDetailView: View {
    @EnvironmentObject var engine: Engine
    let project: Project
    let onEdit: () -> Void
    @State private var confirmDelete = false
    /// Gewählte Datei für den Import (löst die Rückfrage aus).
    @State private var importFile: URL?

    var body: some View {
        Form {
            Section {
                ForEach(project.domains, id: \.self) { domain in
                    let url = "\(project.https ? "https" : "http")://\(domain)/"
                    HStack {
                        Link(url, destination: URL(string: url)!)
                        Spacer()
                        CopyButton(text: url)
                    }
                }
                if !engine.isRunning {
                    Label("Servers are stopped – click “Start” above.", systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                } else if project.enabled && !engine.isServed(project) {
                    Label("Project is stopped – the other sites are running.", systemImage: "pause.circle")
                        .foregroundStyle(.secondary)
                }
                if project.domains.contains(where: { $0.hasSuffix(".local") }) {
                    Label("Note: .local domains can be slow to resolve because of Bonjour. Recommended: .test",
                          systemImage: "exclamationmark.triangle")
                        .font(.appCaption).foregroundStyle(.orange)
                        .infoButton(.bonjour)
                }
            } header: { HStack { Text("URLs"); HelpButton(.projectURLs) } }

            Section("Configuration") {
                LabeledContent("Folder") {
                    HStack {
                        Text(project.documentRoot).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button { engine.revealInFinder(project.documentRoot) } label: { Image(systemName: "folder") }
                            .buttonStyle(.borderless).help("Show in Finder")
                    }
                }
                .infoButton(.documentRoot)
                LabeledContent("Web server") {
                    if project.backend == .apache && !engine.apacheInstalled {
                        Text("\(project.backend.displayName) – not installed").foregroundStyle(.orange)
                    } else {
                        Text(verbatim: project.backend.displayName)
                    }
                }
                .infoButton(.webServer)
                LabeledContent("PHP version") {
                    if engine.phpInstalled[project.phpVersion] == nil {
                        Text("\(project.phpVersion) – not installed").foregroundStyle(.orange)
                    } else {
                        Text(engine.phpDisplayVersion(project.phpVersion))
                    }
                }
                .infoButton(.phpVersion)
                LabeledContent("PHP settings") {
                    Text(String(localized: "Memory \(project.php.memoryLimit) · Upload \(project.php.uploadMaxSize) · Runtime \(project.php.maxExecutionTime) s · Input vars \(project.php.maxInputVars) · Errors \(project.php.displayErrors ? String(localized: "on") : String(localized: "off"))"))
                        .foregroundStyle(project.php == PHPSettings() ? .secondary : .primary)
                }
                .infoButton(.phpSettings)
                if engine.xdebugInstalled.contains(project.phpVersion) {
                    LabeledContent("Xdebug") {
                        Text(engine.isXdebugEnabled(project.phpVersion)
                             ? String(localized: "On (port \(String(PHPService.xdebugClientPort)), start via trigger)")
                             : String(localized: "Off – can be enabled in Setup"))
                            .foregroundStyle(.secondary)
                    }
                    .infoButton(.xdebug)
                }
                LabeledContent("HTTPS", value: project.https ? String(localized: "Yes (local certificate)") : String(localized: "No"))
                    .infoButton(.https)
                Toggle("Active", isOn: Binding(get: { project.enabled },
                                              set: { v in Task { await engine.setEnabled(project, v) } }))
                    .infoButton(.projectActive)
                if project.enabled {
                    StartWithAllPicker(selection: Binding(get: { project.startWithAll },
                                                          set: { engine.setStartWithAll(project, $0) }),
                                       inherited: engine.settings.groupStartsWithAll(project.group),
                                       inheritedFrom: engine.settings.groupStartSourceLabel(project.group))
                    .infoButton(.startWithAll)
                }
            }

            Section {
                if let db = project.database {
                    CredentialRow(label: "Host", value: "127.0.0.1")
                    CredentialRow(label: "Port", value: "\(engine.settings.mysqlPort)")
                    CredentialRow(label: "Database", value: db.name)
                    CredentialRow(label: "User", value: db.user)
                    CredentialRow(label: "Password", value: db.password)
                    CredentialRow(label: "Socket", value: Paths.mysqlSocket.path)
                    HStack {
                        Button { exportDatabase(db) } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                            .help("Save database as .sql.gz")
                        HelpButton(.databaseExport)
                        Button { chooseImportFile() } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                            .help("Import an SQL file (.sql or .sql.gz) into this database")
                        HelpButton(.databaseImport)
                        Spacer()
                    }
                    .disabled(engine.busy != nil || engine.database == nil)
                    HStack {
                        Button {
                            engine.openDatabase(project)
                        } label: {
                            Label("Open in Adminer", systemImage: "tablecells")
                        }
                        .disabled(!engine.isRunning || engine.adminerSite == nil)
                        HelpButton(.adminer)
                        Spacer()
                        if !engine.adminerInstalled {
                            Text("Install Adminer in Setup.")
                                .font(.appCaption).foregroundStyle(.secondary)
                        } else if !engine.isRunning {
                            Text("Start the servers to edit the database.")
                                .font(.appCaption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No database created.").foregroundStyle(.secondary)
                        .infoButton(.projectDatabase)
                }
            } header: {
                HStack { Text("Database"); HelpButton(.databaseCredentials) }
            }

            Section {
                HStack {
                    Button("Open in Browser") { engine.open(project) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!engine.isServed(project))
                    if engine.isServed(project) {
                        Button { Task { await engine.stop(project) } } label: { Label("Stop", systemImage: "stop.fill") }
                            .disabled(engine.busy != nil)
                            .help("Stop only this project")
                    } else {
                        Button { Task { await engine.start(project) } } label: { Label("Start", systemImage: "play.fill") }
                            .disabled(engine.busy != nil || !project.enabled)
                            .help(project.enabled ? "Start only this project (running sites stay on)"
                                                  : "Project is not active")
                    }
                    HelpButton(.startStopProject)
                    Button("Edit…", action: onEdit)
                    Spacer()
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                    HelpButton(.deleteProject)
                }
            }
        }
        .formStyle(.grouped)
        .themedContentBackground()
        .navigationTitle(project.name)
        .sheet(isPresented: $confirmDelete) {
            DeleteProjectSheet(project: project, useHafenFolder: engine.settings.useHafenFolder) { dropDatabase in
                Task { await engine.delete(project, dropDatabase: dropDatabase) }
            }
            .appStyle()
        }
        .sheet(isPresented: Binding(get: { importFile != nil }, set: { if !$0 { importFile = nil } })) {
            ConfirmSheet(
                title: String(localized: "Import “\(importFile?.lastPathComponent ?? "")” into \(project.database?.name ?? "")?"),
                message: String(localized: "Emptying deletes all tables in the database. Without emptying, only tables contained in the dump are replaced. For WordPress projects, URLs and the table prefix in the dump are adapted to the project. Tip: export first."),
                actions: [
                    ConfirmAction(title: String(localized: "Empty Database and Import")) {
                        if let file = importFile { Task { await engine.importDatabase(into: project, from: file, replace: true) } }
                    },
                    ConfirmAction(title: String(localized: "Import Without Emptying"), destructive: false) {
                        if let file = importFile { Task { await engine.importDatabase(into: project, from: file, replace: false) } }
                    },
                ])
            .appStyle()
        }
    }

    private func exportDatabase(_ db: DatabaseInfo) {
        let panel = NSSavePanel()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let stamp = formatter.string(from: Date())
        panel.nameFieldStringValue = "\(db.name)-\(stamp).sql.gz"
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export")
        panel.message = String(localized: "Extension .sql.gz = compressed, .sql = uncompressed")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await engine.exportDatabase(of: project, to: url) }
    }

    private func chooseImportFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Choose an SQL file (.sql or .sql.gz)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.lastPathComponent.lowercased().hasSuffix(".sql") || url.lastPathComponent.lowercased().hasSuffix(".sql.gz") else {
            engine.errorMessage = String(localized: "Please choose a .sql or .sql.gz file.")
            return
        }
        importFile = url
    }
}

struct CredentialRow: View {
    let label: LocalizedStringKey
    let value: String
    var body: some View {
        LabeledContent(label) {
            HStack {
                Text(value).font(.appBody.monospaced()).textSelection(.enabled)
                CopyButton(text: value)
            }
        }
    }
}

struct CopyButton: View {
    let text: String
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } label: { Image(systemName: "doc.on.doc") }
        .buttonStyle(.borderless)
        .help("Copy")
    }
}

/// Rückfrage vor dem Entfernen eines Projekts. Eigenes Sheet statt `confirmationDialog`,
/// weil macOS die Buttons im System-Alert nicht einfärben lässt.
private struct DeleteProjectSheet: View {
    let project: Project
    /// Einstellung „.hafen-Ordner verwenden“: bestimmt, wo die Sicherung landet.
    let useHafenFolder: Bool
    let onDelete: (_ dropDatabase: Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
            Text("Remove “\(project.name)”?")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(project.database != nil
                 ? (useHafenFolder
                    ? String(localized: "The project files in the folder are always kept. A backup of the database is saved in the .hafen folder of the project folder.")
                    : String(localized: "The project files in the folder are always kept. A backup of the database is saved in Hafen’s data folder (Application Support/Hafen/backups)."))
                 : String(localized: "The project files in the folder are always kept."))
                .font(.appCallout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                // Die sichere Variante (Datenbank bleibt) steht oben und ist hell; das Löschen der DB ist rot.
                Button { run(dropDatabase: false) } label: {
                    Text(project.database != nil ? String(localized: "Remove Project Only (Keep Database)") : String(localized: "Remove Project"))
                }
                .buttonStyle(FilledButtonStyle(background: .white, foreground: .red))
                if project.database != nil {
                    Button { run(dropDatabase: true) } label: {
                        Text("Delete Project and Database")
                    }
                    .buttonStyle(FilledButtonStyle(background: .red, foreground: .white))
                }
                Button { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .keyboardShortcut(.cancelAction)
                .padding(.top, 16)
            }
            .controlSize(.large)
            .padding(.top, 14)
        }
        .padding(32)
        .frame(width: 400)
    }

    private func run(dropDatabase: Bool) {
        dismiss()
        onDelete(dropDatabase)
    }
}
