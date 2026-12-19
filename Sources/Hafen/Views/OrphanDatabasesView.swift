import SwiftUI

/// Übersicht der Datenbanken, die keinem Projekt zugeordnet sind.
struct OrphanDatabasesView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss
    @State private var toDelete: OrphanDatabase?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    if engine.loadingOrphans && engine.orphanDatabases.isEmpty {
                        HStack { ProgressView().controlSize(.small); Text("Loading databases…") }
                    } else if let error = engine.orphanError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if engine.orphanDatabases.isEmpty {
                        Text("All databases are assigned to a project.").foregroundStyle(.secondary)
                    } else {
                        ForEach(engine.orphanDatabases) { db in
                            HStack {
                                Image(systemName: "cylinder").foregroundStyle(.secondary)
                                VStack(alignment: .leading) {
                                    Text(db.name).font(.appBody.monospaced())
                                    Text(detail(for: db)).font(.appCaption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) { toDelete = db } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .disabled(engine.busy != nil)
                                    .help("Delete database and its users")
                            }
                        }
                    }
                } header: {
                    HStack { Text("Unassigned Databases"); HelpButton(.unassignedDatabases) }
                } footer: {
                    Text("""
                         Databases on the server that don’t belong to any Hafen project – e.g. from removed projects. \
                         When creating or editing a project, you can select them under “Database” as “Existing”.
                         """)
                        .font(.appCaption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .themedContentBackground()

            HStack {
                if let busy = engine.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.appCallout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("View in Adminer") { engine.openDatabase(nil) }
                    .disabled(!engine.isRunning || engine.adminerSite == nil)
                Button("Refresh") { Task { await engine.loadOrphanDatabases() } }
                    .disabled(engine.loadingOrphans || engine.busy != nil)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 560, height: 460)
        // Hintergrund auch hinter dem Footer setzen (das Form deckt nur seinen eigenen Bereich ab).
        .themedContentBackground()
        .task { await engine.loadOrphanDatabases() }
        .sheet(isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            ConfirmSheet(
                title: String(localized: "Delete database “\(toDelete?.name ?? "")”?"),
                message: String(localized: """
                    All tables and data will be deleted, as will users who only have access to this database. \
                    This cannot be undone.
                    """),
                actions: [ConfirmAction(title: String(localized: "Delete Permanently")) {
                    if let db = toDelete { Task { await engine.dropOrphanDatabase(db) } }
                }])
            .appStyle()
        }
    }

    private func detail(for db: OrphanDatabase) -> String {
        let users = db.users.isEmpty ? String(localized: "no dedicated user") : String(localized: "Users: \(db.users.joined(separator: ", "))")
        return users + (db.knownCredentials != nil ? String(localized: " · Credentials saved") : "")
    }
}
