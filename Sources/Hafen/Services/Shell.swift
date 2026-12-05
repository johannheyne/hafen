import Foundation
import Darwin

struct ShellResult {
    let status: Int32
    let output: String
    var ok: Bool { status == 0 }
}

struct HafenError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

enum Shell {
    /// Umgebung mit Homebrew im PATH (Apps aus dem Finder bekommen nur einen minimalen PATH).
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let p = Brew.prefix
        env["PATH"] = "\(p)/bin:\(p)/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        return env
    }

    /// Führt ein Programm aus und liefert Exit-Code + kombinierte Ausgabe.
    /// `onOutput` erhält Ausgabe-Stücke live (auf dem Main Thread).
    /// `extraEnvironment` ergänzt bzw. überschreibt einzelne Umgebungsvariablen.
    static func run(_ executable: String, _ arguments: [String],
                    extraEnvironment: [String: String] = [:],
                    onOutput: (@MainActor (String) -> Void)? = nil) async -> ShellResult {
        if ProcessRegistry.shared.isRefusing { return quittingResult }
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return ShellResult(status: -1, output: String(localized: "Program not found: \(executable)"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment.merging(extraEnvironment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let buffer = OutputBuffer()

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            buffer.append(chunk)
            if let onOutput {
                let text = String(decoding: chunk, as: UTF8.self)
                Task { @MainActor in onOutput(text) }
            }
        }

        return await withCheckedContinuation { continuation in
            process.terminationHandler = { p in
                ProcessRegistry.shared.unregister(p)
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                if !rest.isEmpty {
                    buffer.append(rest)
                    if let onOutput {
                        let text = String(decoding: rest, as: UTF8.self)
                        Task { @MainActor in onOutput(text) }
                    }
                }
                continuation.resume(returning: ShellResult(status: p.terminationStatus, output: buffer.string))
            }
            do {
                guard try ProcessRegistry.shared.start(process) else {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    process.terminationHandler = nil
                    continuation.resume(returning: quittingResult)
                    return
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                process.terminationHandler = nil
                continuation.resume(returning: ShellResult(status: -1, output: error.localizedDescription))
            }
        }
    }

    /// Synchrone Kurzvariante für schnelle Abfragen (z. B. `php -r`).
    static func runSync(_ executable: String, _ arguments: [String]) -> ShellResult {
        if ProcessRegistry.shared.isRefusing { return quittingResult }
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return ShellResult(status: -1, output: "")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            guard try ProcessRegistry.shared.start(process) else { return quittingResult }
        } catch { return ShellResult(status: -1, output: error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        ProcessRegistry.shared.unregister(process)
        return ShellResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Ergebnis für Aufrufe, nachdem `interruptAll` das Starten neuer Prozesse gesperrt hat.
    private static let quittingResult = ShellResult(status: -1, output: "Hafen is quitting")

    /// Bricht alle laufenden `run`/`runSync`-Prozesse samt ihrer Nachfahren ab (beim Beenden der App).
    /// Danach startet `run` keine neuen Prozesse mehr. Zuerst SIGINT an den ganzen Prozessbaum (wie Ctrl-C
    /// im Terminal – Homebrew räumt dann selbst auf und gibt Locks frei); wer nach `timeout` Sekunden noch läuft,
    /// bekommt SIGTERM und 2 s später SIGKILL.
    /// Blockiert bis zum Ende – nicht auf dem Main Thread aufrufen.
    static func interruptAll(timeout: TimeInterval = 10) {
        let registry = ProcessRegistry.shared
        let roots = registry.refuseAndSnapshot()
        guard !roots.isEmpty else { return }

        // Baum vor dem ersten Signal erfassen: Kinder beendeter Eltern hängen danach an launchd und wären nicht mehr auffindbar.
        // Kein killpg: die Kinder teilen Hafens Prozessgruppe.
        var known = ProcessTree.descendants(of: roots, including: true)
        ProcessTree.signal(known, SIGINT)

        let deadline = Date().addingTimeInterval(timeout)
        while registry.hasRunning, Date() < deadline {
            // Neu entstandene Nachfahren (z. B. Aufräum-Kinder) ebenfalls merken.
            known.formUnion(ProcessTree.descendants(of: registry.runningPIDs, including: true))
            usleep(100_000)
        }

        // Restbaum: noch laufende registrierte Prozesse, deren Nachfahren und überlebende bekannte Prozesse.
        known.formUnion(ProcessTree.descendants(of: registry.runningPIDs, including: true))
        known.formUnion(ProcessTree.descendants(of: Set(known.filter(\.isAlive).map(\.pid)), including: false))
        var survivors = known.filter(\.isAlive)
        guard !survivors.isEmpty else { return }
        ProcessTree.signal(survivors, SIGTERM)

        let killDeadline = Date().addingTimeInterval(2)
        while Date() < killDeadline {
            survivors = survivors.filter(\.isAlive)
            if survivors.isEmpty { return }
            usleep(100_000)
        }
        // Nach SIGTERM evtl. neu gestartete Kinder (Aufräum-Befehle in Traps) mit erfassen.
        survivors = survivors.filter(\.isAlive)
        survivors.formUnion(ProcessTree.descendants(of: Set(survivors.map(\.pid)).union(registry.runningPIDs), including: true))
        ProcessTree.signal(survivors, SIGKILL)
        // Kurz warten, damit die terminationHandler noch durchlaufen können.
        let finalDeadline = Date().addingTimeInterval(1)
        while registry.hasRunning, Date() < finalDeadline { usleep(50_000) }
    }

    /// Führt einen Shell-Befehl mit Administratorrechten aus (macOS-Passwortdialog).
    /// `prompt` erscheint im Dialog und erklärt, wofür das Passwort gebraucht wird.
    static func runAsAdmin(_ command: String, prompt: String? = nil) async throws {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: "\"", with: "\\\"")
        }
        var script = "do shell script \"\(escape(command))\""
        if let prompt { script += " with prompt \"\(escape(prompt))\"" }
        script += " with administrator privileges"
        let result = await run("/usr/bin/osascript", ["-e", script])
        guard result.ok else {
            if result.output.contains("-128") { throw HafenError(String(localized: "Operation cancelled (no administrator password).")) }
            throw HafenError(String(localized: "Administrator command failed: \(result.output)"))
        }
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Ports

    enum PortState { case free, inUse, denied }

    /// Prüft, ob ein TCP-Port auf allen Interfaces gebunden werden kann.
    static func portState(_ port: Int) -> PortState {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .free }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = INADDR_ANY
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r == 0 { return .free }
        return errno == EACCES ? .denied : .inUse
    }

    /// Prüft per TCP-connect auf 127.0.0.1, ob tatsächlich jemand auf dem Port lauscht (Timeout ca. 300 ms).
    /// Reste in TIME_WAIT zählen nicht als lauschend.
    static func isListening(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = UInt32(0x7F000001).bigEndian
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, 300) > 0 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0 else { return false }
        return err == 0
    }

    /// Versucht herauszufinden, welches Programm einen Port belegt (nur eigene Prozesse sichtbar).
    static func portOwner(_ port: Int) async -> String? {
        let r = await run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fc"])
        return r.output.split(separator: "\n").first(where: { $0.hasPrefix("c") }).map { String($0.dropFirst()) }
    }
}

/// Merkt sich alle über `Shell` gestarteten, noch laufenden Prozesse (thread-sicher).
private final class ProcessRegistry: @unchecked Sendable {
    static let shared = ProcessRegistry()
    private let lock = NSLock()
    private var running: [ObjectIdentifier: Process] = [:]
    private var refusing = false

    var isRefusing: Bool { lock.lock(); defer { lock.unlock() }; return refusing }

    /// Startet den Prozess und trägt ihn ein. `false`, wenn keine neuen Prozesse mehr gestartet werden dürfen.
    /// Prüfen, Starten und Eintragen geschehen unter einem Lock, damit `interruptAll` keinen Prozess verpasst.
    /// Ein schnell endender Prozess wartet in seinem terminationHandler auf das Lock und wird erst danach ausgetragen.
    func start(_ process: Process) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        if refusing { return false }
        try process.run()
        running[ObjectIdentifier(process)] = process
        return true
    }

    func unregister(_ process: Process) {
        lock.lock(); running[ObjectIdentifier(process)] = nil; lock.unlock()
    }

    /// Sperrt neue Prozesse und liefert die PIDs der laufenden.
    func refuseAndSnapshot() -> Set<pid_t> {
        lock.lock(); defer { lock.unlock() }
        refusing = true
        return Set(running.values.map(\.processIdentifier))
    }

    var runningPIDs: Set<pid_t> {
        lock.lock(); defer { lock.unlock() }
        return Set(running.values.filter(\.isRunning).map(\.processIdentifier))
    }

    var hasRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running.values.contains(where: \.isRunning)
    }
}

/// Prozess, eindeutig über PID + Startzeit (schützt davor, eine inzwischen neu vergebene PID zu treffen).
private struct ProcessID: Hashable {
    let pid: pid_t
    let start: UInt64

    init?(_ pid: pid_t) {
        guard pid > 0, let start = ProcessTree.startTime(pid) else { return nil }
        self.pid = pid
        self.start = start
    }

    var isAlive: Bool { ProcessTree.startTime(pid) == start }
}

private enum ProcessTree {
    /// Startzeit (µs) eines Prozesses, nil wenn es ihn nicht (mehr) gibt.
    /// Funktioniert auch für root-Prozesse; Zombies liefern ebenfalls einen Wert, Signale an sie sind harmlos.
    static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    /// Direkte Kinder eines Prozesses.
    static func children(of pid: pid_t) -> [pid_t] {
        var capacity = 64
        while true {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let bytes = Int32(capacity * MemoryLayout<pid_t>.stride)
            // Rückgabe: Anzahl der Einträge (nicht Bytes); -1 bei Fehler.
            let count = Int(proc_listchildpids(pid, &buffer, bytes))
            guard count > 0 else { return [] }
            if count < capacity { return buffer.prefix(count).filter { $0 > 0 } }
            capacity *= 4   // Puffer war voll – evtl. abgeschnitten, größer versuchen.
            if capacity > 65_536 { return buffer.filter { $0 > 0 } }
        }
    }

    /// Alle Nachfahren der angegebenen Prozesse (rekursiv), wahlweise inklusive der Prozesse selbst.
    static func descendants(of roots: Set<pid_t>, including: Bool) -> Set<ProcessID> {
        var result = Set<ProcessID>()
        var seen = Set<pid_t>()
        var queue = Array(roots)
        if including { result.formUnion(roots.compactMap(ProcessID.init)) }
        while let pid = queue.popLast() {
            guard seen.insert(pid).inserted else { continue }
            for child in children(of: pid) where !seen.contains(child) {
                if let id = ProcessID(child) { result.insert(id) }
                queue.append(child)
            }
        }
        return result
    }

    /// Schickt das Signal; Fehler (z. B. EPERM bei root-Prozessen unter sudo, ESRCH) werden ignoriert.
    static func signal(_ processes: Set<ProcessID>, _ sig: Int32) {
        for p in processes where p.isAlive { _ = kill(p.pid, sig) }
    }
}
