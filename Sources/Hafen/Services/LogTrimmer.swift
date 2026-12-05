import Foundation

/// Begrenzt die Größe der Log-Dateien: Ist ein Log größer als das Limit, bleibt nur die jüngere Hälfte erhalten.
enum LogTrimmer {
    /// Kürzt alle Logs über `limitMB` Megabyte (0 = unbegrenzt). Gibt die Zahl der gekürzten Dateien zurück.
    @discardableResult
    static func trimAll(limitMB: Int) -> Int {
        guard limitMB > 0 else { return 0 }
        let limit = UInt64(limitMB) * 1_048_576
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.logs, includingPropertiesForKeys: nil)) ?? []
        var trimmed = 0
        for url in files where url.pathExtension == "log" {
            if trim(url, limit: limit) { trimmed += 1 }
        }
        return trimmed
    }

    /// Die Datei bleibt dieselbe (truncate statt ersetzen), damit laufende Dienste mit O_APPEND weiterschreiben.
    private static func trim(_ url: URL, limit: UInt64) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value, size > limit,
              let handle = try? FileHandle(forUpdating: url) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: size - limit / 2)
            var tail = try handle.readToEnd() ?? Data()
            // Am Zeilenanfang beginnen, nicht mitten in einer Zeile.
            if let newline = tail.firstIndex(of: 0x0A) { tail = tail.suffix(from: newline + 1) }
            let note = Data(String(localized: "===== \(String(describing: Date())) – older log text trimmed (limit \(limit / 1_048_576) MB) =====\n").utf8)
            try handle.truncate(atOffset: 0)
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: note + tail)
            return true
        } catch {
            return false
        }
    }
}
