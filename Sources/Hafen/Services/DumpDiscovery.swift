import Foundation

/// Findet SQL-Dumps (.sql, .sql.gz) in einem Projektordner, die beim Anlegen importiert werden können.
enum DumpDiscovery {
    /// Typische Unterordner, in denen der Document Root unterhalb des eigentlichen Projektordners liegt.
    static let webFolderNames: Set<String> = ["public", "public_html", "htdocs", "web", "www"]

    /// Kandidaten im Document Root (nicht rekursiv), in dessen `.hafen`-Ordner (Sicherungen beim Entfernen eines
    /// Projekts) und – bei einem der Web-Ordnernamen – im übergeordneten Ordner.
    /// Neueste Änderung zuerst. Fehlende Ordner ergeben eine leere Liste.
    static func candidates(documentRoot: String) -> [URL] {
        guard !documentRoot.isEmpty else { return [] }
        let root = URL(fileURLWithPath: (documentRoot as NSString).expandingTildeInPath).standardizedFileURL
        var folders = [root, root.appendingPathComponent(ProjectConfigFile.folderName, isDirectory: true)]
        if webFolderNames.contains(root.lastPathComponent.lowercased()) {
            folders.append(root.deletingLastPathComponent())
        }
        var found: [(url: URL, date: Date)] = []
        for folder in folders {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in entries {
                let name = url.lastPathComponent.lowercased()
                guard name.hasSuffix(".sql") || name.hasSuffix(".sql.gz") else { continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                if values?.isDirectory == true { continue }
                found.append((url, values?.contentModificationDate ?? .distantPast))
            }
        }
        return found.sorted { $0.date > $1.date }.map(\.url)
    }
}
