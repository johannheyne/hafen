import SwiftUI
import AppKit

/// Gewähltes WordPress-Backup (.wpress) und das Ergebnis der Prüfung.
struct WPressSelection {
    var archive: URL?
    var package: WPressPackage?
    var error: String?
    var size: Int64 = 0
}

/// Auswahl eines WordPress-Backups (.wpress, All-in-One WP Migration) mit den Angaben aus dem Paket.
/// Zeilen für einen `Form`-Abschnitt; `onLoaded` erhält das geprüfte Paket (für Vorschläge).
struct WPressBackupPicker: View {
    @Binding var selection: WPressSelection
    let onLoaded: (WPressPackage, URL) -> Void

    var body: some View {
        HStack {
            Text(selection.archive?.lastPathComponent ?? String(localized: "No backup chosen"))
                .foregroundStyle(selection.archive == nil ? .secondary : .primary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Choose Backup…", action: chooseArchive)
            HelpButton(.wpressBackup)
        }
        if let error = selection.error {
            Text(error).font(.appCallout).foregroundStyle(.red)
        } else if let package = selection.package {
            LabeledContent("Old Address", value: package.siteURL ?? String(localized: "unknown"))
            LabeledContent("WordPress", value: package.wordPressVersion ?? String(localized: "unknown"))
            LabeledContent("PHP", value: package.phpVersion ?? String(localized: "unknown"))
            LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: selection.size, countStyle: .file))
            LabeledContent("Compression", value: package.compression.map { $0.lowercased() } ?? String(localized: "none"))
        } else if selection.archive != nil {
            HStack { ProgressView().controlSize(.small); Text("Reading backup …").font(.appCaption) }
        }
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
            selection = WPressSelection(error: String(localized: "Please choose a .wpress file."))
            return
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        selection = WPressSelection(archive: url, size: size)
        Task {
            let result = await Task.detached { Result { try Engine.inspectWPress(url) } }.value
            // Inzwischen ein anderes Backup gewählt: Ergebnis verwerfen.
            guard selection.archive == url else { return }
            switch result {
            case .success(let package):
                selection.package = package
                onLoaded(package, url)
            case .failure(let error):
                selection.error = error.localizedDescription
            }
        }
    }
}
