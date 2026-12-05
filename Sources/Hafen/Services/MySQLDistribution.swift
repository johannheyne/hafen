import Foundation
import CryptoKit

/// Offizielle MySQL-Community-Server-Builds von Oracle (Compressed TAR Archive).
/// Oracle baut für Intel-Macs nur bis 8.4.11; für Apple Silicon gibt es neuere Versionen.
/// Die MD5-Summen stammen von https://dev.mysql.com/downloads/mysql/8.4.html bzw. den `.md5`-Dateien im CDN.
struct MySQLDistribution: Codable, Hashable {
    let version: String
    let fileName: String
    let md5: String
    let approxSizeMB: Int

    var url: URL { URL(string: "https://cdn.mysql.com/Downloads/MySQL-8.4/\(fileName)")! }

    static let current: MySQLDistribution = {
        #if arch(arm64)
        return MySQLDistribution(version: "8.4.13.1", fileName: "mysql-8.4.13.1-macos15-arm64.tar.gz",
                                 md5: "caf8e9207d6a99585448690cd3802599", approxSizeMB: 158)
        #else
        return MySQLDistribution(version: "8.4.11", fileName: "mysql-8.4.11-macos15-x86_64.tar.gz",
                                 md5: "bda70876ad005a83f78328c1c6a397ee", approxSizeMB: 165)
        #endif
    }()

    static var root: URL { Paths.base.appendingPathComponent("mysql-dist", isDirectory: true) }
    var installDir: URL { Self.installDir(for: version) }
    static func installDir(for version: String) -> URL { root.appendingPathComponent(version, isDirectory: true) }

    #if arch(arm64)
    static let arch = "arm64"
    #else
    static let arch = "x86_64"
    #endif

    /// Alle installierten Versionen (Ordner in `mysql-dist` mit `bin/mysqld`), neueste zuerst.
    static func installedVersions() -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        return PHPService.sortVersions(names.filter {
            $0.first?.isNumber == true && fm.isExecutableFile(atPath: installDir(for: $0).appendingPathComponent("bin/mysqld").path)
        })
    }

    /// Die verwendete (neueste installierte) Version.
    static var installedVersion: String? { installedVersions().first }

    /// Entfernt alle installierten Versionen (Datenverzeichnis `data-mysql` bleibt erhalten).
    static func removeAll() throws {
        for v in installedVersions() { try FileManager.default.removeItem(at: installDir(for: v)) }
    }

    /// Entfernt alle installierten Versionen außer `version`.
    static func removeVersions(except version: String) {
        for v in installedVersions() where v != version {
            try? FileManager.default.removeItem(at: installDir(for: v))
        }
    }

    /// Entfernt Reste abgebrochener Installationen: Entpack-Ordner (`staging-*`) und heruntergeladene Archive.
    static func cleanupLeftovers() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        where name.hasPrefix("staging-") || name.hasSuffix(".tar.gz") {
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Sucht die neueste MySQL-8.4-Version (LTS) für diese Architektur.
    /// dev.mysql.com blockt automatisierte Abrufe – daher: aktuelle Version aus der Homebrew-API
    /// (Formel `mysql@8.4`), dann die offizielle `.md5`-Datei im Oracle-CDN. Gibt es dort keinen Build
    /// (z. B. Intel-Macs ab 8.4.12), wird nil geliefert.
    static func latest() async throws -> MySQLDistribution? {
        struct Formula: Decodable { struct Versions: Decodable { let stable: String }; let versions: Versions }
        let api = URL(string: "https://formulae.brew.sh/api/formula/mysql@8.4.json")!
        let (data, _) = try await URLSession.shared.data(from: api)
        let stable = try JSONDecoder().decode(Formula.self, from: data).versions.stable
        guard stable.hasPrefix("8.4.") else { return nil }
        // Oracle hängt bei Nachbesserungen eine vierte Stelle an (8.4.13.1); beide Varianten probieren.
        var candidates = [stable]
        let parts = stable.split(separator: ".")
        if parts.count > 3 { candidates.append(parts.prefix(3).joined(separator: ".")) }
        for version in candidates {
            let fileName = "mysql-\(version)-macos15-\(arch).tar.gz"
            let dist = MySQLDistribution(version: version, fileName: fileName, md5: "", approxSizeMB: current.approxSizeMB)
            let md5URL = URL(string: dist.url.absoluteString + ".md5")!
            let (body, response) = try await URLSession.shared.data(from: md5URL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let text = String(decoding: body, as: UTF8.self)
            guard let range = text.range(of: #"^[0-9a-f]{32}\b"#, options: .regularExpression),
                  text.contains(fileName) else { continue }
            return MySQLDistribution(version: version, fileName: fileName, md5: String(text[range]),
                                     approxSizeMB: current.approxSizeMB)
        }
        return nil
    }

    /// Lädt herunter, prüft die MD5-Summe und entpackt nach `installDir`.
    func install(progress: @escaping @MainActor (String) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let archive = Self.root.appendingPathComponent(fileName)
        defer { try? fm.removeItem(at: archive) }

        await progress(String(localized: "Downloading MySQL \(version) …"))
        try await Downloader(destination: archive) { fraction in
            Task { @MainActor in progress(String(localized: "Downloading MySQL \(version) … \(Int(fraction * 100))%")) }
        }.download(url)

        await progress(String(localized: "Verifying checksum …"))
        let actual = try await Task.detached { try Self.md5(of: archive) }.value
        guard actual == md5 else {
            throw HafenError(String(localized: "Checksum mismatch (expected \(md5), got \(actual)). Download discarded."))
        }

        await progress(String(localized: "Extracting MySQL …"))
        let staging = Self.root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let r = await Shell.run("/usr/bin/tar", ["-xzf", archive.path, "-C", staging.path])
        guard r.ok else { throw HafenError(String(localized: "Extraction failed: \(r.output)")) }

        // Das Archiv enthält genau einen Ordner (mysql-<version>-macos15-<arch>).
        guard let top = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            .first(where: { $0.hasDirectoryPath }),
              fm.isExecutableFile(atPath: top.appendingPathComponent("bin/mysqld").path) else {
            throw HafenError(String(localized: "Unexpected contents in the MySQL archive."))
        }
        try? fm.removeItem(at: installDir)
        try fm.moveItem(at: top, to: installDir)
    }

    private static func md5(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Download mit Fortschrittsanzeige über URLSession.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var lastReported = -1
    private let lock = NSLock()

    init(destination: URL, onProgress: @escaping (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func download(_ url: URL) async throws {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            lock.lock(); continuation = c; lock.unlock()
            session.downloadTask(with: url).resume()
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let percent = Int(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 100)
        if percent != lastReported {
            lastReported = percent
            onProgress(Double(percent) / 100)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(HafenError(String(localized: "Download failed (HTTP \(http.statusCode))."))))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(HafenError(String(localized: "Download failed: \(error.localizedDescription)")))) }
    }
}
