import SwiftUI
import ServiceManagement

struct SetupView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss
    @State private var portText = ""
    @State private var adminerPortText = ""
    @State private var phpToRemove: String?
    @State private var componentToRemove: RemovableComponent?
    @State private var showOrphans = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showBrewInstall = false
    /// Fehlt Homebrew, wird der Installationsdialog nur beim ersten Öffnen der Einrichtung automatisch gezeigt.
    private static var offeredBrewInstall = false

    /// Uhrzeit (Minuten nach Mitternacht) als Datum von heute – für den DatePicker.
    static func date(forMinute minute: Int, calendar: Calendar = .current, now: Date = Date()) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now) ?? now
    }

    /// Minuten nach Mitternacht (Ortszeit) des gewählten Datums.
    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 12) * 60 + (c.minute ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                if let interrupted = engine.interruptedTask {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(interrupted.title) was interrupted (Hafen was quit during the process).")
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("The component may be incomplete.")
                                    .font(.appCaption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Repair") {
                                if interrupted == .installHomebrew {
                                    showBrewInstall = true
                                } else {
                                    Task { await engine.repairInterrupted() }
                                }
                            }
                            .disabled(engine.busy != nil)
                            Button("Dismiss") { engine.dismissInterrupted() }
                                .disabled(engine.busy != nil)
                            HelpButton(.interruptedTasks)
                        }
                    }
                }
                Section("Components (Homebrew)") {
                    ComponentRow(title: "Homebrew", detail: Brew.prefix, installed: Brew.isInstalled,
                                  action: { showBrewInstall = true },
                                  actionTitle: String(localized: "Install…"),
                                  helpTopic: .homebrew)
                    ComponentRow(title: String(localized: "Caddy (web server)"),
                                 detail: String(localized: "Required: receives all requests and takes care of the SSL certificates (HTTPS) for all projects"),
                                 installed: engine.caddyInstalled,
                                 update: engine.update(for: "caddy"),
                                 action: { Task { await engine.install(formula: "caddy") } },
                                 helpTopic: .caddy)
                    let apacheUsers = engine.projectsUsingApache
                    ComponentRow(title: "Apache",
                                 detail: String(localized: "Optional: serves projects that need .htaccess (behind Caddy)")
                                    + Self.usageSuffix(apacheUsers.count),
                                 installed: engine.apacheInstalled,
                                 update: engine.update(for: "httpd"),
                                 action: { Task { await engine.install(formula: "httpd") } },
                                 onRemove: { componentToRemove = .apache },
                                 removeDisabledReason: Self.inUseReason(apacheUsers),
                                 helpTopic: .apache)
                    ComponentRow(title: String(localized: "Mailpit (catches emails)"),
                                 detail: engine.mailpitInstalled
                                    ? String(localized: "PHP mail() and SMTP 127.0.0.1:\(String(MailpitService.smtpPort)) – Mailbox: http://127.0.0.1:\(String(MailpitService.webPort))")
                                    : String(localized: "Catches all project emails instead of sending them"),
                                 installed: engine.mailpitInstalled,
                                 update: engine.update(for: MailpitService.formula),
                                 action: { Task { await engine.installMailpit() } },
                                 onRemove: { componentToRemove = .mailpit },
                                 helpTopic: .mailpit)
                    if engine.mailpitInstalled {
                        Toggle("Use Mailpit", isOn: Binding(
                            get: { engine.settings.mailpitEnabled },
                            set: { enabled in Task { await engine.setMailpitEnabled(enabled) } }))
                            .infoButton(.mailpit)
                        if !engine.settings.mailpitEnabled {
                            Text("Turned off: PHP mail() uses the system sendmail – emails are no longer caught.")
                                .font(.appCaption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section("General") {
                    Toggle("Open Hafen at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                        .infoButton(.launchAtLogin)
                    Toggle("Start servers automatically when Hafen opens", isOn: Binding(
                        get: { engine.settings.autoStartServers },
                        set: { engine.settings.autoStartServers = $0; engine.saveSettings() }))
                        .infoButton(.autoStart)
                    DatePicker("Check for updates daily at", selection: Binding(
                        get: { Self.date(forMinute: engine.settings.updateCheckMinute) },
                        set: {
                            engine.settings.updateCheckMinute = Self.minute(of: $0)
                            engine.updateScheduleChangedAt = Date()
                            engine.saveSettings()
                        }), displayedComponents: .hourAndMinute)
                        .infoButton(.updates)
                    Text("If Hafen is closed or the Mac is asleep at that time, the check is made up for later.")
                        .font(.appCaption).foregroundStyle(.secondary)
                    Toggle("Install updates automatically after checking", isOn: Binding(
                        get: { engine.settings.autoInstallUpdates },
                        set: { engine.settings.autoInstallUpdates = $0; engine.saveSettings() }))
                        .infoButton(.updates)
                    Text("Available updates are installed one after another. Running services are restarted briefly.")
                        .font(.appCaption).foregroundStyle(.secondary)
                    if PHPService.compilesFromSource {
                        Text("On this Intel Mac, PHP updates are compiled – approx. 20–40 min at high CPU load.")
                            .font(.appCaption).foregroundStyle(.secondary)
                    }
                    Picker("“Start All Servers” starts", selection: Binding(
                        get: { engine.settings.startAllByDefault },
                        set: { engine.settings.startAllByDefault = $0; engine.saveSettings() })) {
                        Text("All projects – except excluded ones").tag(true)
                        Text("Only selected projects and folders").tag(false)
                    }
                    .infoButton(.startAllDefault)
                    Text("Also applies to automatic start. Set exceptions per project and folder via right-click in the sidebar or under “On Start All” in the project.")
                        .font(.appCaption).foregroundStyle(.secondary)
                    Toggle("Allow access from the local network", isOn: Binding(
                        get: { engine.settings.lanAccess },
                        set: { enabled in Task { await engine.setLANAccess(enabled) } }))
                        .disabled(engine.busy != nil)
                        .infoButton(.lanAccess)
                    Text(engine.settings.lanAccess
                         ? "On: other devices in the same network can reach your projects via this Mac’s IP address. Only use this in trusted networks."
                         : "Off: projects are only reachable on this Mac (127.0.0.1 and ::1).")
                        .font(.appCaption).foregroundStyle(.secondary)
                    Text("Turns off automatically when this Mac joins a different network.")
                        .font(.appCaption).foregroundStyle(.secondary)
                    if let notice = engine.lanAccessNotice, !engine.settings.lanAccess {
                        Text(notice).font(.appCaption).foregroundStyle(.orange)
                    }
                    if engine.settings.lanAccess {
                        Text("Domains ending in .local are announced in the network automatically, so other devices (e.g. an iPad) can open them directly – with HTTPS after confirming a one-time certificate warning.")
                            .font(.appCaption).foregroundStyle(.secondary)
                            .infoButton(.bonjour)
                    }
                    if engine.settings.lanAccess && engine.firewallBlocksCaddy {
                        Text("The macOS firewall is on and Caddy isn’t allowed yet – other devices can’t connect.")
                            .font(.appCaption).foregroundStyle(.orange)
                        Button("Allow in firewall …") {
                            Task { await engine.perform(String(localized: "Checking firewall …")) { await engine.ensureCaddyFirewallAllowed(userInitiated: true) } }
                        }
                        .disabled(engine.busy != nil)
                        .infoButton(.firewall)
                    }
                    Toggle("Show icon in menu bar", isOn: Binding(
                        get: { engine.settings.showMenuBarIcon },
                        set: { engine.settings.showMenuBarIcon = $0; engine.saveSettings() }))
                        .infoButton(.menuBar)
                    Picker("Appearance", selection: Binding(
                        get: { engine.settings.theme },
                        set: { engine.settings.theme = $0; engine.saveSettings() })) {
                        Text("Standard").tag(AppTheme.standard)
                        Text("Dark Slate").tag(AppTheme.darkSlate)
                    }
                    Picker("Maximum size per log file", selection: Binding(
                        get: { engine.settings.logLimitMB },
                        set: { engine.settings.logLimitMB = $0; engine.saveSettings(); LogTrimmer.trimAll(limitMB: $0) })) {
                        ForEach([1, 5, 10, 50, 100], id: \.self) { Text("\($0) MB").tag($0) }
                        Text("Unlimited").tag(0)
                    }
                    .infoButton(.logLimit)
                    Text("Larger logs are trimmed to the newer half (checked at launch and hourly).")
                        .font(.appCaption).foregroundStyle(.secondary)
                    Toggle("Keep project settings in a .hafen folder in the project", isOn: Binding(
                        get: { engine.settings.useHafenFolder },
                        set: { engine.settings.useHafenFolder = $0; engine.saveSettings(); engine.writeProjectConfigs() }))
                        .infoButton(.documentRoot)
                    Text("Settings including database credentials and backups made when removing a project are stored in the project folder. Turn off if Hafen shouldn’t write into project folders – backups then go to Hafen’s data folder. Existing .hafen folders are left untouched.")
                        .font(.appCaption).foregroundStyle(.secondary)
                    Toggle("Show info buttons next to settings", isOn: Binding(
                        get: { engine.settings.showHelpButtons },
                        set: { engine.setShowHelpButtons($0) }))
                        .infoButton(.usingHelp)
                }

                Section {
                    let mysql = DatabaseServer.mysql
                    let mysqlUsers = engine.projects(usingDatabase: mysql)
                    ComponentRow(title: mysql.displayName + (engine.database == mysql ? String(localized: " – in use") : ""),
                                 detail: String(localized: "Official build from Oracle, download approx. \(MySQLDistribution.current.approxSizeMB) MB")
                                    + Self.usageSuffix(mysqlUsers.count),
                                 installed: mysql.isInstalled,
                                 update: engine.update(for: "mysql"),
                                 action: { Task { await engine.installMySQL() } },
                                 onRemove: { componentToRemove = .database(mysql) },
                                 removeDisabledReason: Self.inUseReason(mysqlUsers),
                                 helpTopic: .databaseServer)
                    let maria = DatabaseServer.mariadb
                    let mariaUsers = engine.projects(usingDatabase: maria)
                    let unsupported = MySQLService.isIntelMac && !maria.isInstalled
                    ComponentRow(title: maria.displayName + (engine.database == maria ? String(localized: " – in use") : ""),
                                 detail: (unsupported ? String(localized: "Homebrew – can't be built on Intel Macs (openjdk)") : "Homebrew: mariadb")
                                    + Self.usageSuffix(mariaUsers.count),
                                 installed: maria.isInstalled,
                                 update: engine.update(for: "mariadb"),
                                 action: { Task { await engine.install(formula: "mariadb") } },
                                 actionTitle: unsupported ? String(localized: "Try Anyway") : String(localized: "Install"),
                                 onRemove: { componentToRemove = .database(maria) },
                                 removeDisabledReason: Self.inUseReason(mariaUsers),
                                 helpTopic: .databaseServer)
                    ComponentRow(title: String(localized: "Adminer (database management)"),
                                 detail: engine.adminerInstalled
                                    ? String(localized: "Version \(AdminerService.installedVersion ?? "?") – http://127.0.0.1:\(String(engine.settings.adminerPort))")
                                    : String(localized: "A single PHP file, approx. 0.5 MB – requires PHP ≥ \(AdminerService.minimumPHP)"),
                                 installed: engine.adminerInstalled,
                                 update: engine.update(for: "adminer"),
                                 action: { Task { await engine.installAdminer() } },
                                 onRemove: { componentToRemove = .adminer },
                                 helpTopic: .adminer)
                } header: {
                    Text("Database (one is enough – recommended: MySQL)")
                }

                Section {
                    ForEach(PHPService.sortVersions(Set(engine.installablePHP).union(engine.phpInstalled.keys)), id: \.self) { v in
                        let users = engine.projects(usingPHP: v)
                        ComponentRow(title: "PHP \(engine.phpDisplayVersion(v))",
                                     detail: String(localized: "FPM port \(String(PHPService.port(for: v)))")
                                        + (users.isEmpty ? "" : users.count == 1 ? String(localized: " – used by 1 project")
                                                                                 : String(localized: " – used by \(users.count) projects")),
                                     installed: engine.phpInstalled[v] != nil,
                                     update: engine.update(for: "php@\(v)"),
                                     action: { Task { await engine.installPHP(v) } },
                                     onRemove: { phpToRemove = v },
                                     removeDisabledReason: users.isEmpty ? nil
                                        : String(localized: "In use by: \(users.map(\.name).joined(separator: ", "))"),
                                     helpTopic: .phpVersions)
                        if engine.phpInstalled[v] != nil {
                            XdebugRow(version: v)
                        }
                    }
                } header: {
                    Text("PHP Versions")
                } footer: {
                    if PHPService.compilesFromSource {
                        Label(String(localized: "\(PHPService.compileHint). It is best to start installations and updates one after another."),
                              systemImage: "exclamationmark.triangle")
                            .font(.appCaption).foregroundStyle(.orange)
                    }
                }

                Section("HTTPS") {
                    HStack {
                        Image(systemName: engine.certTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle")
                            .foregroundStyle(engine.certTrusted ? .green : .orange)
                        VStack(alignment: .leading) {
                            Text(engine.certTrusted ? String(localized: "Local certificate is trusted")
                                                    : String(localized: "Local certificate is not trusted yet"))
                            Text("Required once after the first start (administrator password). Firefox uses its own certificates.")
                                .font(.appCaption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HelpButton(.certificate)
                        if !engine.certTrusted {
                            Button("Trust…") { Task { await engine.trustCertificate() } }
                                .disabled(engine.busy != nil)
                        }
                    }
                }

                Section(engine.database?.displayName ?? String(localized: "Database")) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Unassigned Databases")
                            Text("Show and delete databases without a project").font(.appCaption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HelpButton(.unassignedDatabases)
                        Button("Show…") { showOrphans = true }
                            .disabled(engine.database == nil || engine.busy != nil)
                    }
                    HStack {
                        TextField("Port", text: $portText).frame(width: 140)
                        Button("Apply") {
                            if let p = Int(portText), (1...65535).contains(p) {
                                engine.settings.mysqlPort = p
                                engine.saveSettings()
                            }
                        }
                        Spacer()
                        Text("Used at the next start. root access without a password.")
                            .font(.appCaption).foregroundStyle(.secondary)
                        HelpButton(.databasePort)
                    }
                    HStack {
                        TextField("Adminer port", text: $adminerPortText).frame(width: 140)
                        Button("Apply") {
                            if let p = Int(adminerPortText), (1024...65535).contains(p) {
                                engine.settings.adminerPort = p
                                engine.saveSettings()
                            }
                        }
                        Spacer()
                        Text("Port for Adminer, used at the next start.")
                            .font(.appCaption).foregroundStyle(.secondary)
                        HelpButton(.adminerPort)
                    }
                }

                if !engine.setupLog.isEmpty {
                    Section("Output") {
                        ScrollViewReader { proxy in
                            ScrollView {
                                Text(engine.setupLog)
                                    .font(.appCaption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("end")
                            }
                            .frame(height: 160)
                            .onChange(of: engine.setupLog) { proxy.scrollTo("end", anchor: .bottom) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .themedContentBackground()

            HStack {
                if let busy = engine.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.appCallout).foregroundStyle(.secondary)
                }
                else if let checked = engine.lastUpdateCheck {
                    Text("Updates last checked: \(checked.formatted(.relative(presentation: .named)))")
                        .font(.appCaption).foregroundStyle(.secondary)
                }
                Spacer()
                HelpButton(.updates)
                if engine.updates.count > 1 {
                    Button("Update All (\(engine.updates.count))") { Task { await engine.applyAllUpdates() } }
                        .disabled(engine.busy != nil || engine.checkingUpdates)
                        .fixedSize()
                }
                Button("Check for Updates") {
                    Task {
                        await engine.refreshEnvironment()
                        await engine.checkForUpdatesAndInstall()
                    }
                }
                .disabled(engine.busy != nil || engine.checkingUpdates || !Brew.isInstalled)
                .help("Checks installed components and looks online for new versions (Homebrew, MySQL, Adminer)")
                .fixedSize()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(engine.setupTask != nil)
                    .fixedSize()
            }
            .padding(20)
        }
        .frame(width: 720, height: 680)
        // Hintergrund auch hinter dem Footer setzen, sonst zeigt er im Dark-Slate-Theme die Standardfarbe des Sheets
        // (das Form oben deckt nur seinen eigenen Bereich ab).
        .themedContentBackground()
        .overlay { if let task = engine.setupTask { SetupProgressOverlay(task: task) } }
        .sheet(isPresented: $showOrphans) { OrphanDatabasesView().environmentObject(engine).appStyle() }
        .sheet(isPresented: $showBrewInstall) { HomebrewInstallSheet().environmentObject(engine).appStyle() }
        // Fehler aus der Einrichtung hier zeigen – der Alert im Hauptfenster läge hinter diesem Sheet.
        .alert("Error", isPresented: Binding(get: { engine.errorMessage != nil },
                                               set: { if !$0 { engine.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(engine.errorMessage ?? "")
        }
        .sheet(isPresented: Binding(get: { phpToRemove != nil }, set: { if !$0 { phpToRemove = nil } })) {
            ConfirmSheet(
                title: String(localized: "Uninstall PHP \(phpToRemove ?? "")?"),
                message: PHPService.compilesFromSource
                    ? String(localized: "The Homebrew formula will be removed. A later reinstall has to be compiled again on this Intel Mac (approx. 20–40 min).")
                    : String(localized: "The Homebrew formula will be removed. You can install it again at any time."),
                actions: [ConfirmAction(title: String(localized: "Uninstall")) {
                    if let v = phpToRemove { Task { await engine.uninstallPHP(v) } }
                }])
            .appStyle()
        }
        .sheet(isPresented: Binding(get: { componentToRemove != nil }, set: { if !$0 { componentToRemove = nil } })) {
            ConfirmSheet(
                title: componentToRemove?.title ?? "",
                message: componentToRemove?.message ?? "",
                actions: [ConfirmAction(title: String(localized: "Uninstall")) {
                    if let c = componentToRemove { Task { await uninstall(c) } }
                }])
            .appStyle()
        }
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            portText = "\(engine.settings.mysqlPort)"
            adminerPortText = "\(engine.settings.adminerPort)"
            Task { await engine.refreshEnvironment(); await engine.refreshFirewall() }
            if !Brew.isInstalled && !Self.offeredBrewInstall && engine.busy == nil {
                Self.offeredBrewInstall = true
                // Erst nach dem Einblenden der Einrichtung, sonst erscheint das zweite Sheet nicht zuverlässig.
                DispatchQueue.main.async { showBrewInstall = true }
            }
        }
    }
}

/// Dialog: Homebrew installieren (offizielles Skript, Administrator-Passwort für sudo).
struct HomebrewInstallSheet: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    private let isAdmin = Brew.userIsAdmin

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Install Homebrew", systemImage: "shippingbox").font(.title2.bold())
                HelpButton(.homebrew)
            }
            Text("Hafen needs Homebrew to install Caddy, PHP, Mailpit, MariaDB and Apache and keep them up to date. Hafen downloads the official installation script from brew.sh and runs it.")
            VStack(alignment: .leading, spacing: 4) {
                Text("• Install location: \(Brew.prefix)")
                Text("• If the Xcode Command Line Tools are missing, they are installed as well (several 100 MB).")
                Text("• Duration: about 5–15 minutes, progress appears in the setup log.")
            }
            .font(.appCallout).foregroundStyle(.secondary)

            if isAdmin {
                SecureField("Administrator password for “\(NSUserName())”", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(install)
                Text("The password is only used for the sudo prompts of this installation and is not stored.")
                    .font(.appCaption).foregroundStyle(.secondary)
            } else {
                Label("The user “\(NSUserName())” is not an administrator. Homebrew can only be installed by an administrator.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("Instructions on brew.sh") { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
                Spacer()
                Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Install", action: install)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isAdmin || password.isEmpty || engine.busy != nil)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func install() {
        guard isAdmin, !password.isEmpty, engine.busy == nil else { return }
        let pw = password
        password = ""
        dismiss()
        Task { await engine.installHomebrew(password: pw) }
    }
}

/// Fortschrittsfenster über der Einrichtung, solange installiert, deinstalliert oder aktualisiert wird.
/// Sperrt die Einrichtung darunter und zeigt die laufende Ausgabe; bei einem Fehler bleibt es offen.
struct SetupProgressOverlay: View {
    @EnvironmentObject var engine: Engine
    let task: SetupTask

    /// Ausgabe dieser Aufgabe (höchstens die letzten 20.000 Zeichen).
    private var output: String {
        let utf8 = engine.setupLog.utf8
        let text = String(decoding: utf8.dropFirst(min(task.logOffset, utf8.count)), as: UTF8.self)
        return String(text.suffix(20_000))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.3)
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if task.error != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.title2)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(task.title).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = task.error {
                    Text(error)
                        .font(.appCallout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let busy = engine.busy, busy != task.title {
                        Text(busy).font(.appCallout).foregroundStyle(.secondary)
                    }
                    Text("Please wait – Hafen is locked until this is finished. Depending on the component, this can take a few minutes.")
                        .font(.appCaption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if engine.quitAfterSetupTask {
                        Label("Hafen will quit once this is finished.", systemImage: "power")
                            .font(.appCaption).foregroundStyle(.secondary)
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(output.isEmpty ? String(localized: "(no output yet)") : output)
                            .font(.appCaption2.monospaced())
                            .foregroundStyle(output.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(height: 200)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: engine.setupLog) { proxy.scrollTo("end", anchor: .bottom) }
                    .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                }
                if task.error != nil {
                    HStack {
                        Spacer()
                        Button("OK") { engine.setupTask = nil }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
            .frame(width: 480)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 20)
        }
    }
}

/// Komponenten, die sich in der Einrichtung deinstallieren lassen (außer PHP, das eine Version trägt).
enum RemovableComponent: Equatable {
    case apache, mailpit, adminer
    case database(DatabaseServer)

    var title: String {
        switch self {
        case .apache: return String(localized: "Uninstall Apache?")
        case .mailpit: return String(localized: "Uninstall Mailpit?")
        case .adminer: return String(localized: "Uninstall Adminer?")
        case .database(let server): return String(localized: "Uninstall \(server.displayName)?")
        }
    }

    var message: String {
        switch self {
        case .apache:
            return String(localized: "The Homebrew formula and Hafen’s Apache configuration will be removed. You can install it again at any time.")
        case .mailpit:
            return String(localized: "The Homebrew formula will be removed. Emails are no longer caught. You can install it again at any time.")
        case .adminer:
            return String(localized: "The Adminer files will be removed. You can install it again at any time.")
        case .database(let server):
            let what = server.flavor == .mysql ? String(localized: "The downloaded MySQL program files will be removed.")
                                               : String(localized: "The Homebrew formula will be removed.")
            return what + " " + String(localized: "The data folder (\(server.dataDir.path)) is kept. You can install it again at any time.")
        }
    }
}

extension SetupView {
    private func uninstall(_ component: RemovableComponent) async {
        switch component {
        case .apache: await engine.uninstallApache()
        case .mailpit: await engine.uninstallMailpit()
        case .adminer: await engine.uninstallAdminer()
        case .database(let server): await engine.uninstallDatabase(server)
        }
    }

    private static func usageSuffix(_ count: Int) -> String {
        count == 0 ? "" : count == 1 ? String(localized: " – used by 1 project") : String(localized: " – used by \(count) projects")
    }

    private static func inUseReason(_ users: [Project]) -> String? {
        users.isEmpty ? nil : String(localized: "In use by: \(users.map(\.name).joined(separator: ", "))")
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            engine.errorMessage = String(localized: "Login item could not be changed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if enabled && SMAppService.mainApp.status == .requiresApproval {
            engine.errorMessage = String(localized: "Please allow Hafen in System Settings under “General → Login Items”.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

/// Xdebug für eine installierte PHP-Version: installieren bzw. ein-/ausschalten.
struct XdebugRow: View {
    @EnvironmentObject var engine: Engine
    let version: String

    var body: some View {
        HStack {
            Image(systemName: "ladybug").foregroundStyle(.secondary).padding(.leading, 24)
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    Text("Xdebug for PHP \(version)")
                    HelpButton(.xdebug)
                }
                Text(engine.xdebugInstalled.contains(version)
                     ? String(localized: "Port \(String(PHPService.xdebugClientPort)), start via browser extension or ?XDEBUG_TRIGGER=1")
                     : String(localized: "Homebrew: \(PHPService.xdebugFormula(for: version))"))
                    .font(.appCaption).foregroundStyle(.secondary)
                if let u = engine.update(for: "xdebug@\(version)") {
                    Text("Update available: \(u.installed) → \(u.available)").font(.appCaption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if let u = engine.update(for: "xdebug@\(version)") {
                Button("Update") { Task { await engine.applyUpdate(u) } }.disabled(engine.busy != nil)
            }
            if engine.xdebugInstalled.contains(version) {
                Toggle("", isOn: Binding(get: { engine.isXdebugEnabled(version) },
                                         set: { v in Task { await engine.setXdebug(version, enabled: v) } }))
                    .toggleStyle(.switch).labelsHidden()
                    .disabled(engine.busy != nil)
                    .help("Turn Xdebug on/off (PHP \(version) is restarted)")
            } else {
                Button("Install") { Task { await engine.installXdebug(version) } }
                    .disabled(engine.busy != nil || engine.checkingUpdates)
            }
        }
    }
}

struct ComponentRow: View {
    @EnvironmentObject var engine: Engine
    let title: String
    let detail: String
    let installed: Bool
    let update: ComponentUpdate?
    let action: () -> Void
    var actionTitle = String(localized: "Install")
    /// Optional: Deinstallieren-Button (nur bei installierten Komponenten).
    let onRemove: (() -> Void)?
    /// Grund, warum die Deinstallation gerade nicht möglich ist (deaktiviert den Button, Tooltip).
    let removeDisabledReason: String?
    /// Thema für den Info-Button neben dem Titel.
    let helpTopic: HelpTopic.ID?

    init(title: String, detail: String, installed: Bool, update: ComponentUpdate? = nil,
         action: @escaping () -> Void, actionTitle: String = String(localized: "Install"),
         onRemove: (() -> Void)? = nil, removeDisabledReason: String? = nil, helpTopic: HelpTopic.ID? = nil) {
        self.title = title
        self.detail = detail
        self.installed = installed
        self.update = update
        self.action = action
        self.actionTitle = actionTitle
        self.onRemove = onRemove
        self.removeDisabledReason = removeDisabledReason
        self.helpTopic = helpTopic
    }

    private var pendingUpdate: ComponentUpdate? { installed ? update : nil }
    private var locked: Bool { engine.busy != nil || engine.checkingUpdates }

    var body: some View {
        HStack {
            Group {
                if pendingUpdate != nil {
                    Image(systemName: "arrow.up.circle.fill").foregroundStyle(.orange)
                } else {
                    Image(systemName: installed ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(installed ? .green : .secondary)
                }
            }
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    Text(title)
                    if let helpTopic { HelpButton(helpTopic) }
                }
                Text(detail).font(.appCaption).foregroundStyle(.secondary)
                if let u = pendingUpdate {
                    Text("Update available: \(u.installed) → \(u.available)")
                        .font(.appCaption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if let u = pendingUpdate {
                Button("Update") { Task { await engine.applyUpdate(u) } }.disabled(locked)
            } else if !installed {
                Button(actionTitle, action: action).disabled(locked)
            }
            if installed, let onRemove {
                Button(action: onRemove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .disabled(locked || removeDisabledReason != nil)
                    .help(removeDisabledReason ?? String(localized: "Uninstall"))
            }
        }
    }
}
