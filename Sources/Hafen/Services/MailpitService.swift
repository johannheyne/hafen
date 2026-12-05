import Foundation

/// Mailpit fängt alle Mails ab, die PHP verschickt (mail() über sendmail_path oder SMTP auf Port 1025),
/// und zeigt sie in einer Weboberfläche an. Installation über Homebrew (`mailpit`).
enum MailpitService {
    static let processName = "mailpit"
    static let formula = "mailpit"
    static let webPort = 8025
    static let smtpPort = 1025

    static var binary: String { Brew.prefix + "/bin/mailpit" }
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: binary) }

    /// Nur lokal erreichbar. Ohne Datenbankdatei: Mails werden beim Beenden verworfen.
    static var runArguments: [String] {
        ["--listen", "127.0.0.1:\(webPort)", "--smtp", "127.0.0.1:\(smtpPort)"]
    }

    /// Für php.ini: mail() leitet an Mailpit weiter.
    static var sendmailPath: String { "\(binary) sendmail -S 127.0.0.1:\(smtpPort)" }

    static var webURL: URL { URL(string: "http://127.0.0.1:\(webPort)/")! }
}
