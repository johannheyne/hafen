import SwiftUI

enum EditorMode: Identifiable {
    /// Neues Projekt, optional direkt in einem Ordner.
    case new(group: String?)
    case edit(Project)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let p): return p.id.uuidString
        }
    }
}

/// Eingabe eines Ordnernamens (neuer Ordner für ein Projekt – optional als Unterordner – oder Umbenennen).
enum FolderPrompt {
    case new(Project.ID, parent: String?)
    case rename(String)
}

struct ContentView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.openWindow) private var openWindow
    /// Rechts angezeigtes Projekt (nil = Übersicht).
    @State private var selection: Project.ID?
    /// Zuletzt angezeigtes Projekt über Neustarts hinweg (UUID-String, leer = Übersicht).
    @AppStorage("selectedProject") private var storedSelection = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var editor: EditorMode?
    @State private var showSetup = false
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""
    /// Eingeklappte Ordner (zeilenweise gespeichert).
    @AppStorage("collapsedGroups") private var collapsedGroupsRaw = ""
    /// Gerade gezogener Ordner (nil = Projekt oder nichts); bestimmt, ob beim Ablegen auf einem Ordner
    /// auch „davor/danach einordnen“ möglich ist.
    @State private var draggedFolder: String?
    @Environment(\.appTheme) private var theme
    /// Auswahl der Seitenleiste ist hervorgehoben (Fenster aktiv, Liste fokussiert); nur für „Dark Slate“ gepflegt.
    @State private var sidebarEmphasized = false

    /// Suche in Name, Domains, Ordner, Datenbank und PHP-Version (mehrere Begriffe = alle müssen passen).
    private var filteredProjects: [Project] {
        let terms = searchText.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return engine.projects }
        return engine.projects.filter { p in
            let haystack = ([p.name, p.documentRoot, "php \(p.phpVersion)", p.phpVersion, p.backend.displayName, p.database?.name ?? "", p.group ?? ""] + p.domains)
                .joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    /// Ordner je Projekt („Ohne Ordner“ als eigener Schlüssel).
    private var groupAssignment: [Project.ID: String] {
        Dictionary(uniqueKeysWithValues: engine.projects.map { ($0.id, $0.group ?? Self.ungroupedKey) })
    }

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private var collapsedGroups: Set<String> {
        Set(collapsedGroupsRaw.split(separator: "\n").map(String.init))
    }

    private func setCollapsed(_ group: String, _ collapsed: Bool) {
        var set = collapsedGroups
        if collapsed { set.insert(group) } else { set.remove(group) }
        collapsedGroupsRaw = set.sorted().joined(separator: "\n")
    }

    /// Beim Suchen sind alle Ordner aufgeklappt.
    private func expanded(_ group: String) -> Binding<Bool> {
        Binding(get: { isSearching || !collapsedGroups.contains(group) },
                set: { if !isSearching { setCollapsed(group, !$0) } })
    }

    private var sidebarToggle: some View {
        Button {
            withAnimation { columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly }
        } label: {
            Label("Toggle Sidebar", systemImage: "sidebar.left")
        }
        .labelStyle(.iconOnly)
        // Ohne Bezel-Fläche hinter dem Symbol (macOS 15 zeichnet sonst einen Hintergrund).
        .buttonStyle(.borderless)
        .help("Show or hide the sidebar")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Ab macOS 26 ohne die gemeinsame (Glas-)Fläche hinter dem Symbol.
        if #available(macOS 26, *) {
            ToolbarItem(placement: .navigation) { sidebarToggle }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { sidebarToggle }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Group {
            if let busy = engine.busy {
                ProgressView().controlSize(.small)
                Text(busy).font(.appCallout).foregroundStyle(.secondary)
            }
            Button {
                Task { engine.isRunning ? await engine.stopAll() : await engine.startAll() }
            } label: {
                Label(engine.isRunning ? "Stop" : "Start",
                      systemImage: engine.isRunning ? "stop.fill" : "play.fill")
            }
            .disabled(engine.busy != nil)
            .help(engine.isRunning ? "Stop all servers" : "Start all servers")
            .buttonStyle(.automatic)

            actionButton(.databases)
            if MainAction.mail.isAvailable(engine) { actionButton(.mail) }
            actionButton(.newProject)
            actionButton(.logs)
            actionButton(.setup)
            Button { openWindow(id: HelpWindow.id) } label: { Label("Help", systemImage: "questionmark.circle") }
                .help("Open Hafen Help")
                .buttonStyle(.automatic)
            }
            .labelStyle(.iconOnly)
        }
    }

    /// Toolbar-Button einer gemeinsamen Aktion (Titel, Symbol, Hinweis und Freigabe aus `MainAction`).
    private func actionButton(_ action: MainAction) -> some View {
        Button { perform(action) } label: {
            if action == .setup {
                Label(action.title, systemImage: action.systemImage(engine))
                    .foregroundStyle(action.tint(engine) ?? Color.primary)
            } else {
                Label(action.title, systemImage: action.systemImage(engine))
            }
        }
        .disabled(action.isDisabled(engine))
        .help(action.help(engine))
        .buttonStyle(.automatic)
    }

    /// Führt eine Aktion aus Toolbar oder Übersicht aus.
    private func perform(_ action: MainAction) {
        switch action {
        case .newProject: editor = .new(group: nil)
        case .databases: engine.openDatabase(nil)
        case .mail: engine.openMailpit()
        case .logs: openWindow(id: "logs")
        case .setup: showSetup = true
        }
    }

    /// Auswahl der Liste: die Übersicht steht für „kein Projekt“.
    private var listSelection: Binding<SidebarItem?> {
        Binding(get: { selection.map(SidebarItem.project) ?? .overview },
                set: { item in
                    if case .project(let id) = item { selection = id } else { selection = nil }
                })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .overlay {
                    if engine.projects.isEmpty {
                        ContentUnavailableView("No Projects", systemImage: "globe",
                                               description: Text("Click “+” to add a project."))
                    } else if filteredProjects.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
                .onExitCommand { selection = nil }   // Esc in der Liste: zurück zur Übersicht
                .safeAreaInset(edge: .top, spacing: 0) { sidebarSearchBar }
                .safeAreaInset(edge: .bottom) { ServiceStatusView().padding(10) }
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
                .themedSidebarBackground()
                .toolbar(removing: .sidebarToggle)
        } detail: {
            if let id = selection, let project = engine.projects.first(where: { $0.id == id }) {
                ProjectDetailView(project: project, onEdit: { editor = .edit(project) })
            } else {
                OverviewView(perform: perform)
            }
        }
        .toolbar { toolbarContent }
        .sheet(item: $editor) { mode in
            ProjectEditorSheet(mode: mode) { saved in selection = saved.id }
                .environmentObject(engine)
                .appStyle()
        }
        .sheet(isPresented: $showSetup) {
            SetupView().environmentObject(engine).appStyle()
        }
        .alert(folderPromptTitle, isPresented: Binding(get: { folderPrompt != nil },
                                                       set: { if !$0 { folderPrompt = nil } })) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button(folderPromptAction, action: commitFolderPrompt)
        } message: {
            if case .new = folderPrompt { Text("Separate subfolders with “/”, e.g. Clients/Agency") }
        }
        // Während die Einrichtung offen ist, zeigt sie den Fehler selbst (ein Alert hier läge verdeckt dahinter).
        .alert("Error", isPresented: Binding(get: { engine.errorMessage != nil && !showSetup },
                                               set: { if !$0 { engine.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(engine.errorMessage ?? "")
        }
        .onChange(of: groupAssignment) { old, new in
            // Wird ein Projekt in einen zugeklappten Ordner verschoben, diesen samt übergeordneten Ordnern aufklappen.
            for (id, group) in new where old[id] != nil && old[id] != group {
                let paths = group == Self.ungroupedKey ? [group] : ProjectRules.groupPathWithAncestors(group)
                for path in paths where collapsedGroups.contains(path) { setCollapsed(path, false) }
            }
        }
        .onAppear {
            // Fehlende Komponenten erst nach dem ersten Umgebungs-Scan beurteilen – vorher gilt alles als
            // „nicht installiert“, und die Einrichtung würde bei jedem Start kurz aufgehen.
            if engine.interruptedTask != nil || (engine.environmentScanned && !engine.setupComplete) { showSetup = true }
            selection = SidebarItem.restoredSelection(storedSelection, in: engine.projects)
        }
        .onChange(of: selection) { _, new in storedSelection = SidebarItem.storedValue(new) }
        .onChange(of: engine.projects.map(\.id)) { _, ids in
            // Gelöschtes Projekt: zurück zur Übersicht.
            if let id = selection, !ids.contains(id) { selection = nil }
        }
        .onChange(of: engine.environmentScanned) { _, scanned in
            if scanned && !engine.setupComplete { showSetup = true }
        }
    }
}

// MARK: - Seitenleiste mit Ordnern

extension ContentView {
    /// Breite einer Symbolspalte (Pfeil, Ordnersymbol, Statuspunkt) und Abstand zwischen den Spalten.
    static let iconSlot: CGFloat = 16
    static let slotSpacing: CGFloat = 10
    /// Einrückung je Verschachtelungsebene: genau eine Symbolspalte, damit der Pfeil einer Ebene
    /// unter dem Ordnersymbol der Ebene darüber steht.
    private static let indent: CGFloat = iconSlot + slotSpacing
    /// Zeilen sind in der Liste von sich aus weiter eingerückt als Abschnittsüberschriften;
    /// dieser Versatz wird bei der Einrückung abgezogen.
    private static let rowInset: CGFloat = 0
    /// Rechter Abstand der Abschnittsüberschriften, damit ihr rechter Rand mit dem der Listenzeilen fluchtet.
    private static let headerTrailing: CGFloat = 14
    /// Präfix für gezogene Ordner (Projekte werden als UUID-String gezogen).
    private static let folderDragPrefix = "hafen-ordner:"

    /// Eigenes Suchfeld mit Menü „Neu / Import“ daneben (statt `.searchable`, das nur das Feld platzieren kann).
    private var sidebarSearchBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search projects", text: $searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { if searchText.isEmpty { searchFocused = false } else { searchText = "" } }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(0.6)))
            .background(Button("") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden())

            Button { perform(.newProject) } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help(MainAction.newProject.help(engine))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var sidebar: some View {
        let projects = filteredProjects
        let groups = isSearching
            ? engine.groups.filter { g in projects.contains { ProjectRules.isGroup($0.group, inside: g) } }
            : engine.groups
        let ungrouped = projects.filter { $0.group == nil }
        return List(selection: listSelection) {
            Label("Overview", systemImage: "house")
                .fontWeight(.medium)
                .padding(.vertical, 4)
                .tag(SidebarItem.overview)
                .sidebarSelectionBackground(isSelected: selection == nil, emphasized: sidebarEmphasized)
                .help("Show the overview (or press Esc in the list)")
                .contextMenu { SidebarDisplayMenu() }
            ForEach(groups.filter { ProjectRules.parentGroup($0) == nil }, id: \.self) { group in
                let isOpen = expanded(group)
                Section {
                    if isOpen.wrappedValue {
                        folderContents(group, projects: projects, groups: groups)
                    }
                } header: {
                    folderLabel(group, projects: projects, isOpen: isOpen, verticalPadding: 6)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.trailing, Self.headerTrailing)
                }
                .collapsible(false)
            }
            if groups.isEmpty {
                ForEach(ungrouped) { row($0, depth: 0, chevronSlot: false) }
            } else if !isSearching || !ungrouped.isEmpty {
                let isOpen = expanded(Self.ungroupedKey)
                Section {
                    if isOpen.wrappedValue {
                        ForEach(ungrouped) { row($0, depth: 1) }
                    }
                } header: {
                    HStack(spacing: 8) {
                        HStack(spacing: Self.slotSpacing) {
                            chevron(isOpen.wrappedValue)
                            Image(systemName: "tray").frame(width: Self.iconSlot)
                            Text("No Folder")
                        }
                        Spacer()
                        Text("\(ungrouped.count)").monospacedDigit().foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.vertical, 6)
                    .padding(.trailing, Self.headerTrailing)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.15)) { isOpen.wrappedValue.toggle() }
                    }
                    .dropDestination(for: String.self) { items, _ in dropOnUngrouped(items) }
                    .help("Drag projects or folders here to move them to the top level")
                    .contextMenu { SidebarDisplayMenu() }
                }
                .collapsible(false)
            }
        }
        .background(SidebarSelectionAccessor(theme: theme, emphasized: $sidebarEmphasized))
    }

    /// Inhalt eines Ordners: zuerst die Unterordner (rekursiv), dann die Projekte direkt darin.
    private func folderContents(_ group: String, projects: [Project], groups: [String]) -> AnyView {
        let depth = ProjectRules.groupDepth(group)
        let subgroups = groups.filter { ProjectRules.parentGroup($0) == group }
        let members = projects.filter { $0.group == group }
        return AnyView(Group {
            ForEach(subgroups, id: \.self) { sub in
                let isOpen = expanded(sub)
                folderLabel(sub, projects: projects, isOpen: isOpen, verticalPadding: 3)
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, inset(depth + 1))
                if isOpen.wrappedValue {
                    folderContents(sub, projects: projects, groups: groups)
                }
            }
            // Projekte stehen auf derselben Ebene wie die Unterordner, eine Stufe tiefer als der Ordner.
            ForEach(members) { row($0, depth: depth + 1) }
        })
    }

    /// Kopfzeile eines Ordners (oberste Ebene als Abschnittsüberschrift, Unterordner als Zeile).
    private func folderLabel(_ group: String, projects: [Project], isOpen: Binding<Bool>,
                             verticalPadding: CGFloat) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: Self.slotSpacing) {
                chevron(isOpen.wrappedValue)
                Image(systemName: "folder").frame(width: Self.iconSlot)
                Text(ProjectRules.groupName(group))
            }
            Spacer()
            StartWithAllBadge(included: engine.settings.groupStartsWithAll(group),
                              subject: String(localized: "The projects in this folder"))
            Text("\(projects.filter { ProjectRules.isGroup($0.group, inside: group) }.count)")
                .monospacedDigit().foregroundStyle(.tertiary)
            groupRunButton(group)
        }
        .padding(.vertical, verticalPadding)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.15)) { isOpen.wrappedValue.toggle() }
        }
        .onDrag {
            draggedFolder = group
            return NSItemProvider(object: (Self.folderDragPrefix + group) as NSString)
        }
        .modifier(FolderDropTarget(
            position: { y, height in dropPosition(on: group, y: y, height: height, isOpen: isOpen.wrappedValue) },
            perform: { items, position in drop(items, on: group, position: position) }))
        .contextMenu { groupMenu(group) }
        .help("Drag projects or folders here to move them into “\(ProjectRules.groupName(group))”. Drag a folder onto the upper or lower edge to place it before or after.")
    }

    @ViewBuilder
    private func groupMenu(_ group: String) -> some View {
        let parent = ProjectRules.parentGroup(group)
        if groupIsServed(group) {
            Button("Stop Folder") { Task { await engine.stopGroup(group) } }
        } else {
            Button("Start Folder") { Task { await engine.startGroup(group) } }
                .disabled(!groupCanStart(group))
        }
        StartWithAllPicker(selection: Binding(
            get: { engine.settings.groupStartWithAll[group] },
            set: { engine.setGroupStartWithAll(group, $0) }),
                           inherited: engine.settings.groupStartsWithAll(parent),
                           inheritedFrom: engine.settings.groupStartSourceLabel(parent))
        Divider()
        Button("New Project in This Folder…") { editor = .new(group: group) }
        Divider()
        Button("Rename…") { folderName = ProjectRules.groupName(group); folderPrompt = .rename(group) }
        Button("Move Up") { engine.shiftGroup(group, by: -1) }
            .disabled(ProjectRules.siblingGroup(of: group, offset: -1, in: engine.groups) == nil)
        Button("Move Down") { engine.shiftGroup(group, by: 1) }
            .disabled(ProjectRules.siblingGroup(of: group, offset: 1, in: engine.groups) == nil)
        Menu("Move To") {
            Button("Top Level") { moveGroup(group, into: nil) }
                .disabled(parent == nil)
            let targets = engine.groups.filter { !ProjectRules.isGroup($0, inside: group) && $0 != parent }
            if !targets.isEmpty { Divider() }
            ForEach(targets, id: \.self) { target in
                Button(ProjectRules.groupDisplayName(target)) { moveGroup(group, into: target) }
            }
        }
        Button("Dissolve Folder") {
            engine.dissolveGroup(group)
            remapCollapsed { $0 == group ? nil : ProjectRules.groupAfterDissolving($0, group) }
        }
        Divider()
        SidebarDisplayMenu()
    }

    /// Schlüssel für den Auf-/Zuklapp-Zustand von „Ohne Ordner“ (kein gültiger Ordnername).
    static let ungroupedKey = "\u{1}ohne-ordner"

    private func chevron(_ open: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: Self.iconSlot)
            .foregroundStyle(.secondary)
    }

    /// Mindestens ein Projekt des Ordners (einschließlich Unterordnern) wird ausgeliefert.
    private func groupIsServed(_ group: String) -> Bool {
        engine.projects(inGroup: group).contains { engine.isServed($0) }
    }

    private func groupCanStart(_ group: String) -> Bool {
        engine.busy == nil && engine.projects(inGroup: group).contains { $0.enabled }
    }

    private func groupRunButton(_ group: String) -> some View {
        let served = groupIsServed(group)
        let name = ProjectRules.groupName(group)
        return Button {
            Task { served ? await engine.stopGroup(group) : await engine.startGroup(group) }
        } label: {
            Image(systemName: served ? "stop.fill" : "play.fill")
                .font(.system(size: 13))
                .foregroundStyle(served ? Color.green : Color.secondary)
        }
        .buttonStyle(.borderless)
        .disabled(engine.busy != nil || (!served && !groupCanStart(group)))
        .help(served ? "Stop only the projects in “\(name)”" : "Start only the projects in “\(name)”")
        // Das Symbol hat seitlichen Weißraum; so schließt das Quadrat bündig mit den Kapseln der Projektzeilen ab.
        .padding(.trailing, -2)
    }

    /// Linker Abstand einer Zeile auf der gegebenen Ebene (0 = oberste Ebene).
    private func inset(_ depth: Int) -> CGFloat {
        max(CGFloat(depth) * Self.indent - Self.rowInset, 0)
    }

    /// Projektzeile; `chevronSlot` hält links eine leere Pfeilspalte frei, damit Statuspunkt und Name
    /// unter Ordnersymbol und Ordnername derselben Ebene stehen.
    private func row(_ project: Project, depth: Int, chevronSlot: Bool = true) -> some View {
        ProjectRow(project: project, chevronSlot: chevronSlot)
            .padding(.leading, inset(depth))
            .tag(SidebarItem.project(project.id))
            .sidebarSelectionBackground(isSelected: selection == project.id, emphasized: sidebarEmphasized)
            // `.draggable` statt `.onDrag`: `.onDrag` schluckt in List-Zeilen unter macOS den Klick auf Text
            // und Statuspunkt, sodass sich das Projekt nicht mehr auswählen lässt. Die Nutzlast wird erst
            // beim Ziehbeginn ausgewertet und setzt dabei den Ordner-Ziehzustand zurück.
            .draggable(projectDragPayload(project))
            .dropDestination(for: String.self) { items, _ in drop(items, into: project.group) }
            .contextMenu { folderMenu(for: project) }
    }

    private func projectDragPayload(_ project: Project) -> String {
        draggedFolder = nil
        return project.id.uuidString
    }

    @ViewBuilder
    private func folderMenu(for project: Project) -> some View {
        if engine.isServed(project) {
            Button("Stop Project") { Task { await engine.stop(project) } }
                .disabled(engine.busy != nil)
        } else {
            Button("Start Project") { Task { await engine.start(project) } }
                .disabled(engine.busy != nil || !project.enabled)
        }
        StartWithAllPicker(selection: Binding(get: { project.startWithAll },
                                              set: { engine.setStartWithAll(project, $0) }),
                           inherited: engine.settings.groupStartsWithAll(project.group),
                           inheritedFrom: engine.settings.groupStartSourceLabel(project.group))
            .disabled(!project.enabled)
        Divider()
        Menu("Move to Folder") {
            ForEach(engine.groups, id: \.self) { group in
                Button(ProjectRules.groupDisplayName(group)) { engine.move([project.id], toGroup: group) }
                    .disabled(project.group == group)
            }
            if !engine.groups.isEmpty { Divider() }
            Button("New Folder…") { folderName = ""; folderPrompt = .new(project.id, parent: nil) }
            if let group = project.group {
                Button("New Subfolder in “\(ProjectRules.groupName(group))”…") {
                    folderName = ""; folderPrompt = .new(project.id, parent: group)
                }
            }
        }
        if project.group != nil {
            Button("Remove from Folder") { engine.move([project.id], toGroup: nil) }
        }
        Divider()
        Button("Edit…") { editor = .edit(project) }
        Divider()
        SidebarDisplayMenu()
    }

    /// Abgelegte Projekte bzw. Ordner in einen Ordner verschieben (nil = oberste Ebene / ohne Ordner).
    private func drop(_ items: [String], into group: String?) -> Bool {
        draggedFolder = nil
        var handled = false
        for item in items where item.hasPrefix(Self.folderDragPrefix) {
            let folder = String(item.dropFirst(Self.folderDragPrefix.count))
            guard engine.groups.contains(folder), ProjectRules.parentGroup(folder) != group,
                  !(group.map { ProjectRules.isGroup($0, inside: folder) } ?? false) else { continue }
            moveGroup(folder, into: group)
            handled = true
        }
        let ids = items.compactMap(UUID.init(uuidString:))
            .filter { id in engine.projects.contains { $0.id == id && $0.group != group } }
        if !ids.isEmpty {
            engine.move(ids, toGroup: group)
            handled = true
        }
        return handled
    }

    /// Wohin ein Element beim Ablegen auf der Kopfzeile von `group` käme (nil = nicht möglich). Projekte landen
    /// immer im Ordner; ein Ordner wird am oberen Rand davor, am unteren danach eingeordnet, in der Mitte
    /// hineingelegt. Bei aufgeklapptem Ordner mit Inhalt bedeutet der untere Rand „hinein“ (die Linie stünde
    /// sonst zwischen Ordner und erstem Unterelement).
    private func dropPosition(on group: String, y: CGFloat, height: CGFloat, isOpen: Bool) -> FolderDropPosition? {
        guard let folder = draggedFolder, engine.groups.contains(folder) else { return .into }
        if ProjectRules.isGroup(group, inside: folder) { return nil }          // nicht in sich selbst
        let edge = max(height * 0.3, 1)
        if y < edge { return .before }
        let hasContents = engine.groups.contains { ProjectRules.parentGroup($0) == group }
            || engine.projects.contains { $0.group == group }
        if y > height - edge && !(isOpen && hasContents) { return .after }
        return ProjectRules.parentGroup(folder) == group ? nil : .into      // liegt schon darin
    }

    /// Ablegen auf einer Ordner-Kopfzeile: Ordner je nach Position davor/danach einordnen oder hineinlegen,
    /// Projekte immer hineinlegen.
    private func drop(_ items: [String], on group: String, position: FolderDropPosition) -> Bool {
        draggedFolder = nil
        guard position != .into else { return drop(items, into: group) }
        var handled = false
        for item in items where item.hasPrefix(Self.folderDragPrefix) {
            let folder = String(item.dropFirst(Self.folderDragPrefix.count))
            guard engine.groups.contains(folder), folder != group,
                  !ProjectRules.isGroup(group, inside: folder) else { continue }
            placeGroup(folder, relativeTo: group, after: position == .after)
            handled = true
        }
        let others = items.filter { !$0.hasPrefix(Self.folderDragPrefix) }
        if !others.isEmpty, drop(others, into: group) { handled = true }
        return handled
    }

    /// Ablegen auf „Ohne Ordner“: Projekte aus ihrem Ordner nehmen, Ordner ans Ende der obersten Ebene stellen.
    private func dropOnUngrouped(_ items: [String]) -> Bool {
        draggedFolder = nil
        var handled = false
        for item in items where item.hasPrefix(Self.folderDragPrefix) {
            let folder = String(item.dropFirst(Self.folderDragPrefix.count))
            guard engine.groups.contains(folder) else { continue }
            if let last = engine.groups.last(where: { ProjectRules.parentGroup($0) == nil && $0 != folder }) {
                placeGroup(folder, relativeTo: last, after: true)
            } else {
                moveGroup(folder, into: nil)
            }
            handled = true
        }
        let others = items.filter { !$0.hasPrefix(Self.folderDragPrefix) }
        if !others.isEmpty, drop(others, into: nil) { handled = true }
        return handled
    }

    private func placeGroup(_ group: String, relativeTo sibling: String, after: Bool) {
        guard let placed = engine.placeGroup(group, relativeTo: sibling, after: after), placed != group else { return }
        remapCollapsed { ProjectRules.relocatedGroup($0, from: group, to: placed) }
        if let parent = ProjectRules.parentGroup(placed) {
            for path in ProjectRules.groupPathWithAncestors(parent) { setCollapsed(path, false) }
        }
    }

    private func moveGroup(_ group: String, into parent: String?) {
        guard let moved = engine.moveGroup(group, into: parent), moved != group else { return }
        remapCollapsed { ProjectRules.relocatedGroup($0, from: group, to: moved) }
        if let parent { for path in ProjectRules.groupPathWithAncestors(parent) { setCollapsed(path, false) } }
    }

    /// Gemerkten Auf-/Zuklapp-Zustand an geänderte Ordnerpfade anpassen (nil = Eintrag entfällt).
    private func remapCollapsed(_ transform: (String) -> String?) {
        let updated = collapsedGroups.compactMap { $0 == Self.ungroupedKey ? $0 : transform($0) }
        collapsedGroupsRaw = Set(updated).sorted().joined(separator: "\n")
    }

    private var folderPromptTitle: String {
        switch folderPrompt {
        case .rename(let old): return String(localized: "Rename folder “\(ProjectRules.groupName(old))”")
        case .new(_, let parent?): return String(localized: "New subfolder in “\(ProjectRules.groupName(parent))”")
        default: return String(localized: "New Folder")
        }
    }

    private var folderPromptAction: String {
        if case .rename = folderPrompt { return String(localized: "Rename") }
        return String(localized: "Create")
    }

    private func commitFolderPrompt() {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let prompt = folderPrompt else { return }
        switch prompt {
        case .new(let id, let parent):
            engine.move([id], toGroup: parent.map { $0 + String(ProjectRules.groupSeparator) + name } ?? name)
        case .rename(let old):
            guard let renamed = engine.renameGroup(old, to: name), renamed != old else { return }
            remapCollapsed { ProjectRules.relocatedGroup($0, from: old, to: renamed) }
        }
    }
}

/// Wohin ein auf einer Ordner-Kopfzeile abgelegtes Element kommt.
enum FolderDropPosition {
    case before, into, after
}

/// Ablageziel einer Ordner-Kopfzeile mit Positionsanzeige: Einfügelinie oben/unten (davor/danach einordnen)
/// bzw. Hervorhebung (hinein). Die Linie beginnt am linken Rand der Zeile, also auf Höhe des Ordnerpfeils.
private struct FolderDropTarget: ViewModifier {
    /// Position für die Mausposition (y, Zeilenhöhe); nil = Ablegen nicht möglich.
    let position: (CGFloat, CGFloat) -> FolderDropPosition?
    let perform: ([String], FolderDropPosition) -> Bool
    @State private var height: CGFloat = 0
    @State private var current: FolderDropPosition?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .background {
                if current == .into {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.18)).padding(-2)
                }
            }
            .overlay(alignment: current == .after ? .bottom : .top) {
                if current == .before || current == .after {
                    InsertionLine().offset(y: current == .before ? -2 : 2)
                }
            }
            .onDrop(of: [.utf8PlainText, .plainText],
                    delegate: Delegate(height: height, position: position, perform: perform, current: $current))
    }

    private struct Delegate: DropDelegate {
        let height: CGFloat
        let position: (CGFloat, CGFloat) -> FolderDropPosition?
        let perform: ([String], FolderDropPosition) -> Bool
        @Binding var current: FolderDropPosition?

        func validateDrop(info: DropInfo) -> Bool {
            info.hasItemsConforming(to: [.plainText])
        }

        func dropEntered(info: DropInfo) { current = position(info.location.y, height) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            let new = position(info.location.y, height)
            if new != current { current = new }
            return DropProposal(operation: new == nil ? .forbidden : .move)
        }

        func dropExited(info: DropInfo) { current = nil }

        func performDrop(info: DropInfo) -> Bool {
            defer { current = nil }
            guard let target = position(info.location.y, height) else { return false }
            let providers = info.itemProviders(for: [.plainText])
            guard !providers.isEmpty else { return false }
            // Texte asynchron laden und erst danach (auf dem Main-Thread) gemeinsam ablegen.
            let lock = NSLock()
            var items: [String] = []
            let group = DispatchGroup()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    if let text = object as? String {
                        lock.lock(); items.append(text); lock.unlock()
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) { _ = perform(items, target) }
            return true
        }
    }
}

/// Einfügelinie mit Punkt am Anfang (wie in Finder und Mail).
private struct InsertionLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(Color.accentColor, lineWidth: 2).frame(width: 7, height: 7)
            Rectangle().fill(Color.accentColor).frame(height: 2)
        }
        .frame(height: 7)
        .allowsHitTesting(false)
    }
}

/// Schlüssel der Listenanzeige, gemeinsam für Menü und Zeile.
enum SidebarDisplay {
    static let statusDotKey = "sidebarShowsStatusDot"
    static let serverKey = "sidebarShowsServer"
    static let phpVersionKey = "sidebarShowsPHPVersion"
}

/// Untermenü, das Statuspunkt, Webserver und PHP-Version in der Projektliste ein- und ausblendet.
struct SidebarDisplayMenu: View {
    @AppStorage(SidebarDisplay.statusDotKey) private var showsStatusDot = true
    @AppStorage(SidebarDisplay.serverKey) private var showsServer = true
    @AppStorage(SidebarDisplay.phpVersionKey) private var showsPHPVersion = true

    var body: some View {
        Menu("Show in List") {
            Toggle("Status dot", isOn: $showsStatusDot)
            Toggle("Web server", isOn: $showsServer)
            Toggle("PHP version", isOn: $showsPHPVersion)
        }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var engine: Engine
    @AppStorage(SidebarDisplay.statusDotKey) private var showsStatusDot = true
    @AppStorage(SidebarDisplay.serverKey) private var showsServer = true
    @AppStorage(SidebarDisplay.phpVersionKey) private var showsPHPVersion = true
    let project: Project
    var chevronSlot = false

    private var statusColor: Color {
        if !project.enabled { return .gray }
        if engine.phpInstalled[project.phpVersion] == nil { return .orange }
        return engine.isServed(project) ? .green : .secondary.opacity(0.4)
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(alignment: .top, spacing: ContentView.slotSpacing) {
                if chevronSlot { Color.clear.frame(width: ContentView.iconSlot, height: 1) }
                if showsStatusDot {
                    Circle().fill(statusColor).frame(width: 11, height: 11)
                        .frame(width: ContentView.iconSlot, height: 17) // Höhe der ersten Textzeile
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).fontWeight(.medium)
                    Text(project.primaryDomain).font(.appCaption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if project.enabled {
                StartWithAllBadge(included: engine.settings.startsWithAll(project), subject: String(localized: "This project"))
            }
            if showsServer {
                Text(verbatim: project.backend.displayName)
                    .font(.appCaption2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            if showsPHPVersion {
                Text("PHP \(engine.phpDisplayVersion(project.phpVersion))")
                    .font(.appCaption2.monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .opacity(project.enabled ? 1 : 0.55)
        .padding(.vertical, 2)
    }
}

/// Auswahl, ob ein Projekt bzw. Ordner bei „Alle Server starten“ mitstartet (nil = übernehmen).
struct StartWithAllPicker: View {
    @Binding var selection: Bool?
    /// Wert, der ohne eigene Festlegung gilt.
    let inherited: Bool
    /// Woher der übernommene Wert stammt („Ordner“ oder „Grundeinstellung“).
    let inheritedFrom: String

    var body: some View {
        let state = inherited ? String(localized: "starts with all") : String(localized: "does not start with all")
        Picker("On Start All", selection: $selection) {
            Text("Same as \(inheritedFrom) (\(state))").tag(Bool?.none)
            Text("Start with all").tag(Bool?.some(true))
            Text("Don't start with all").tag(Bool?.some(false))
        }
        .help("Applies to “Start All Servers” and the automatic start when Hafen opens")
    }
}

/// Kennzeichnet Abweichungen von der Grundeinstellung: ausgeschlossen (wenn sonst alles startet)
/// bzw. ausgewählt (wenn sonst nur Ausgewähltes startet).
struct StartWithAllBadge: View {
    @EnvironmentObject var engine: Engine
    let included: Bool
    let subject: String

    var body: some View {
        if included != engine.settings.startAllByDefault {
            Image(systemName: included ? "bolt.fill" : "bolt.slash")
                .font(.system(size: 11))
                .foregroundStyle(included ? Color.accentColor : Color.secondary)
                .help(included ? "\(subject) starts with “Start All Servers”"
                               : "\(subject) does not start with “Start All Servers”")
        }
    }
}

struct ServiceStatusView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.appTheme) private var theme

    var body: some View {
        let running = engine.processes.running
        let names = ["caddy", MySQLService.processName]
            + (running.contains("apache") || engine.processes.failures["apache"] != nil ? ["apache"] : [])
            + (engine.mailpitActive ? [MailpitService.processName] : [])
            + running.filter { $0.hasPrefix("php-") }.sorted()
        VStack(alignment: .leading, spacing: 4) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 6) {
                    Circle().fill(running.contains(name) ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 9, height: 9)
                    Text(label(name)).font(.appCaption)
                    Spacer()
                }
            }
            ForEach(Array(engine.processes.failures.values).sorted(), id: \.self) { msg in
                Text(msg).font(.appCaption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .overlay(alignment: .topTrailing) { HelpButton(.serviceStatus).padding(6) }
        .background(theme == .darkSlate ? AnyShapeStyle(Color.slateStatus) : AnyShapeStyle(.background.secondary),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    private func label(_ name: String) -> String {
        switch name {
        case "caddy": return String(localized: "Web server (Caddy :80/:443)")
        case MySQLService.processName:
            let dbName = engine.database?.displayName ?? String(localized: "Database")
            return String(localized: "\(dbName) (:\(String(engine.settings.mysqlPort)))")
        case MailpitService.processName: return "Mailpit (:\(MailpitService.webPort), SMTP :\(MailpitService.smtpPort))"
        case "apache": return "Apache"
        default:
            let v = String(name.dropFirst(4))
            let xdebug = engine.xdebugInstalled.contains(v) && engine.isXdebugEnabled(v) ? ", Xdebug" : ""
            return String(localized: "PHP \(engine.phpDisplayVersion(v)) (FPM :\(String(PHPService.port(for: v)))\(xdebug))")
        }
    }
}
