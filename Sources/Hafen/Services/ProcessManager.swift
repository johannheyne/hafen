import Foundation
import Combine

/// Startet und überwacht die Server-Prozesse (caddy, php-fpm, mariadbd) als Kindprozesse.
@MainActor
final class ProcessManager: ObservableObject {
    @Published private(set) var running: Set<String> = []
    /// Letzte unerwartete Beendigung je Dienst (für Fehleranzeige).
    @Published private(set) var failures: [String: String] = [:]

    private var processes: [String: Process] = [:]
    private var stopping: Set<String> = []
    /// Startparameter und -zeitpunkt je Dienst – für den automatischen Neustart nach einem Absturz.
    private var launches: [String: (executable: String, arguments: [String], startedAt: Date)] = [:]
    /// Ein Dienst, der kürzer lief, wird nicht automatisch neu gestartet (vermeidet Absturzschleifen).
    private let minimumUptimeForRestart: TimeInterval = 30

    func isRunning(_ name: String) -> Bool { running.contains(name) }

    private func pidFile(_ name: String) -> URL { Paths.run.appendingPathComponent("\(name).pid") }

    /// Beendet Prozesse, die nach einem Absturz der App noch laufen könnten.
    func killStale() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.run, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "pid" && !file.lastPathComponent.hasPrefix("caddy-") {
            if let text = try? String(contentsOf: file, encoding: .utf8),
               let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 {
                if kill(pid, 0) == 0 {
                    kill(pid, SIGTERM)
                    for _ in 0..<50 where kill(pid, 0) == 0 { usleep(100_000) }
                    if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
                }
            }
            try? FileManager.default.removeItem(at: file)
        }
    }

    func start(_ name: String, executable: String, arguments: [String]) throws {
        if isRunning(name) { return }
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw HafenError(String(localized: "\(name): Program not found (\(executable))."))
        }
        let logURL = Paths.log(name)
        // O_APPEND: Das Log lässt sich im laufenden Betrieb leeren, ohne dass der Dienst Lücken schreibt.
        let fd = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { throw HafenError(String(localized: "\(name): Log isn’t writable.")) }
        let log = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        log.write("\n===== \(Date()) – Start \(name) =====\n".data(using: .utf8)!)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = Shell.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        process.terminationHandler = { [weak self] p in
            let status = p.terminationStatus
            Task { @MainActor in
                guard let self, self.processes[name] === p else { return }
                self.processes[name] = nil
                self.running.remove(name)
                try? FileManager.default.removeItem(at: self.pidFile(name))
                let unexpected = !self.stopping.contains(name)
                self.stopping.remove(name)
                try? log.close()
                if unexpected { self.handleCrash(name, status: status) }
            }
        }
        try process.run()
        launches[name] = (executable, arguments, Date())
        processes[name] = process
        running.insert(name)
        failures[name] = nil
        try? "\(process.processIdentifier)".write(to: pidFile(name), atomically: true, encoding: .utf8)
    }

    /// Unerwartet beendeter Dienst: einmal automatisch neu starten, wenn er vorher stabil lief.
    private func handleCrash(_ name: String, status: Int32) {
        guard let launch = launches[name],
              Date().timeIntervalSince(launch.startedAt) >= minimumUptimeForRestart else {
            failures[name] = String(localized: "\(name) quit unexpectedly (code \(status)). See the log for details.")
            return
        }
        do {
            try start(name, executable: launch.executable, arguments: launch.arguments)
            appendToLog(name, String(localized: "===== \(String(describing: Date())) – \(name) crashed (code \(status)), restarted automatically =====\n"))
        } catch {
            failures[name] = String(localized: "\(name) quit unexpectedly (code \(status)); restart failed: \(error.localizedDescription)")
        }
    }

    private func appendToLog(_ name: String, _ text: String) {
        guard let handle = try? FileHandle(forWritingTo: Paths.log(name)) else { return }
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try? handle.close()
    }

    func stop(_ name: String) async {
        guard let process = processes[name] else { return }
        stopping.insert(name)
        let pid = process.processIdentifier
        process.terminate()
        for _ in 0..<100 where process.isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if process.isRunning { kill(pid, SIGKILL) }
    }

    func stopAll() async {
        for name in processes.keys { await stop(name) }
    }

    /// Blockierende Variante für das Beenden der App.
    func stopAllSync() {
        for (name, process) in processes {
            stopping.insert(name)
            process.terminate()
        }
        let deadline = Date().addingTimeInterval(10)
        for process in processes.values {
            while process.isRunning && Date() < deadline { usleep(100_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        for name in processes.keys { try? FileManager.default.removeItem(at: pidFile(name)) }
    }

    func clearFailure(_ name: String) { failures[name] = nil }
}
