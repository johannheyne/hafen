import SwiftUI
import AppKit

/// Dialog zum Importieren eines WordPress-Backups (.wpress, All-in-One WP Migration).
struct WPressImportSheet: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss

    let onImported: (Project) -> Void

    @State private var archive: URL?
    @State private var package: WPressPackage?
    @State private var packageError: String?
    @State private var archiveSize: Int64 = 0
    @State private var name = ""
    @State private var group = ""
    @State private var domain = ""
    @State private var folder = ""
    @State private var phpVersion = ""
    @State private var https = true
    @State private var validationError: String?
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    HStack {
                        Text(archive?.lastPathComponent ?? String(localized: "No backup chosen"))
                            .foregroundStyle(archive == nil ? .secondary : .primary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose Backup…", action: chooseArchive).disabled(importing)
                        HelpButton(.wpressBackup)
                    }
                    if let packageError {
                        Text(packageError).font(.appCallout).foregroundStyle(.red)
                    } else if let package {
                        LabeledContent("Old Address", value: package.siteURL ?? String(localized: "unknown"))
                        LabeledContent("WordPress", value: package.wordPressVersion ?? String(localized: "unknown"))
                        LabeledContent("PHP", value: package.phpVersion ?? String(localized: "unknown"))
                        LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: archiveSize, countStyle: .file))
                        LabeledContent("Compression", value: package.compression.map { $0.lowercased() } ?? String(localized: "none"))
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
                    TextField("Domain", text: $domain, prompt: Text("client.test"))
                        .infoButton(.domains)
                    HStack {
                        TextField("Target folder", text: $folder, prompt: Text("/path/to/new/project"))
                        Button("Choose…", action: chooseFolder).disabled(importing)
                        HelpButton(.wpressTarget)
                    }
                    Text("The folder must be new or empty. WordPress will be installed there.")
                        .font(.appCaption).foregroundStyle(.secondary)
                }
                Section {
                    Picker("PHP version", selection: $phpVersion) {
                        ForEach(engine.sortedPHPVersions, id: \.self) { Text("PHP \(engine.phpDisplayVersion($0))").tag($0) }
                    }
                    .infoButton(.phpVersion)
                    if engine.phpInstalled.isEmpty {
                        Text("No PHP version installed – see Setup.").font(.appCaption).foregroundStyle(.orange)
                    }
                    Toggle("HTTPS (local certificate)", isOn: $https)
                        .infoButton(.https)
                }
            }
            .formStyle(.grouped)
            .themedContentBackground()
            .disabled(importing)

            if let validationError {
                Text(validationError).foregroundStyle(.red).font(.appCallout).padding(.horizontal, 20)
            }

            HStack {
                if importing {
                    ProgressView().controlSize(.small)
                    Text(engine.busy ?? "").font(.appCallout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                HelpButton(.wpressImport)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(importing)
                Button("Import", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(importing || package == nil)
            }
            .padding(20)
        }
        .frame(width: 540)
        .onAppear { phpVersion = engine.sortedPHPVersions.first ?? "" }
    }

    private func chooseArchive() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.init(filenameExtension: "wpress") ?? .data]
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose WordPress backup (.wpress)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.pathExtension.lowercased() == "wpress" else {
            packageError = String(localized: "Please choose a .wpress file.")
            return
        }
        archive = url
        package = nil
        packageError = nil
        archiveSize = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        Task {
            do {
                let p = try await Task.detached { try Engine.inspectWPress(url) }.value
                package = p
                applySuggestions(p, file: url)
            } catch {
                packageError = error.localizedDescription
            }
        }
    }

    private func applySuggestions(_ p: WPressPackage, file: URL) {
        if name.isEmpty {
            var base = file.deletingPathExtension().lastPathComponent
            if let host = p.siteURL.flatMap({ URL(string: $0)?.host }), !host.isEmpty { base = host.replacingOccurrences(of: "www.", with: "") }
            name = base
        }
        if domain.isEmpty {
            domain = ProjectRules.identifier(from: name, maxLength: 40).replacingOccurrences(of: "_", with: "-") + ".test"
        }
        if let mm = WPressImport.majorMinor(p.phpVersion), engine.phpInstalled[mm] != nil { phpVersion = mm }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Select")
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }

    private func start() {
        guard let archive else { return }
        var project = Project(name: name.trimmingCharacters(in: .whitespaces),
                              domains: ProjectRules.parseDomains(domain),
                              documentRoot: (folder as NSString).expandingTildeInPath,
                              phpVersion: phpVersion)
        project.group = ProjectRules.normalizedGroup(group, existing: engine.groups)
        project.https = https
        if folder.trimmingCharacters(in: .whitespaces).isEmpty {
            validationError = String(localized: "Please choose a target folder.")
            return
        }
        if !WPressImport.isFolderEmpty(URL(fileURLWithPath: project.documentRoot)) {
            validationError = String(localized: "The target folder is not empty.")
            return
        }
        project.database = engine.suggestedDatabase(for: project.name)
        if let error = engine.validate(project, requireFolder: false) {
            validationError = error
            return
        }
        validationError = nil
        importing = true
        Task {
            let result = await engine.importWPress(archive: archive, project: project)
            importing = false
            if let result {
                onImported(result)
                dismiss()
            }
        }
    }
}
