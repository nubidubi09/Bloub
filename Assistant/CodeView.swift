import AppKit
import SwiftUI
import os

/// Code mode's sessions: their own list, saved on this Mac, never mixed with Chat's chats.
@Observable final class CodeSessions {
    private(set) var all: [CodeTask] = [] // newest first
    var current: CodeTask? {              // nil = the new-session screen
        didSet { if let current, current.unread { current.unread = false; save() } }
    }
    private(set) var sections: [ChatSection] = [] // your own groups of sessions (25 Nov), kept beside the sessions file
    var folder: URL?                      // the folder the next new session works in
    var homeConnectorsOff: Set<UUID> = [] // switched off on the new-session screen, for the session you start there
    @ObservationIgnored var finished: (() -> Void)? // after any session's turn
    var subDrafts: [UUID: CodeTask.SubProposal] = [:] // what you typed for a new sub-session: kept if the box closes
    var terminalOpen = false
    private(set) var browserOpen = false
    var tool = Tool.browser               // which one the column shows when both are open
    var browserFull = false               // the browser fills everything but the sidebar of sessions
    private(set) var environmentOpen = true
    private var hidForBrowser = false     // the panel made room for the browser: it comes back when the browser closes
    var openCode = false                  // the self-test opens the app in Code mode
    @ObservationIgnored var chatDocs: (() -> [HistoryDoc])? // your chats, for a session's look back (H5)
    private let file: URL
    private let saveDelay: Duration?
    private var saveTask: Task<Void, Never>?
    private var dirty = false

    init(file: URL = CodeSessions.defaultFile, saveDelay: Duration? = isTestRun ? nil : .seconds(1)) {
        self.file = file
        self.saveDelay = saveDelay
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([CodeTask.Saved].self, from: data) {
            all = saved.map { CodeTask(saved: $0, key: SettingsStore.shared.key) }
            all.forEach(watch)
        }
        sections = (try? JSONDecoder().decode([ChatSection].self, from: Data(contentsOf: sectionsFile))) ?? []
        folder = recentFolders.first
    }

    private var sectionsFile: URL { file.deletingPathExtension().appendingPathExtension("sections.json") }

    // MARK: Where a session sits (the same rules as for chats)

    var pinned: [CodeTask] { Nesting.top(all).filter(\.pinned) }
    func sessions(in section: UUID?) -> [CodeTask] { Nesting.top(all).filter { !$0.pinned && $0.section == section } }
    func children(of id: UUID) -> [CodeTask] { Nesting.children(of: id, in: all) }
    var archived: [CodeTask] { all.filter(\.archived) }
    func nestingParents(for id: UUID) -> [CodeTask] { Nesting.parents(for: id, in: all) }

    func togglePin(_ task: CodeTask) { task.pinned.toggle(); if task.pinned { task.parent = nil }; save() }
    func setUnread(_ task: CodeTask, _ unread: Bool) { task.unread = unread; save() }
    func setFolded(_ task: CodeTask, _ folded: Bool) { task.folded = folded; save() }
    func move(_ task: CodeTask, to section: UUID?) { task.section = section; task.pinned = false; task.parent = nil; save() }

    func nest(_ task: CodeTask, under parent: UUID?) {
        guard parent == nil || nestingParents(for: task.id).contains(where: { $0.id == parent }) else { return }
        task.parent = parent
        if let parent, let above = all.first(where: { $0.id == parent }) { task.pinned = false; above.folded = false }
        save()
    }

    func archive(_ task: CodeTask, _ on: Bool) {
        if on { for child in children(of: task.id) { child.parent = nil } } // what was under it moves back up
        task.archived = on
        task.parent = nil
        if on { task.pinned = false; task.unread = false; if current === task { current = nil } }
        save()
    }

    /// A copy of the session up to now, under the original, and opened. It works in the same folder, on the same files.
    /// The copy can't undo the original's changes (that stays with the original). Not while it is working.
    @discardableResult func fork(_ task: CodeTask) -> CodeTask? {
        guard !task.working else { return nil }
        var copy = task.saved
        copy.id = UUID()
        copy.origin = nil // a copy is its own session: it reports to nobody
        copy.copies = task.workspace.copies.deletingLastPathComponent().appending(path: copy.id.uuidString)
        copy.entries = copy.entries.map { entry in
            guard case .action(var action) = entry.kind else { return entry }
            action.change = nil
            return CodeTask.Entry(id: entry.id, kind: .action(action), date: entry.date)
        }
        copy.cost = 0
        copy.customTitle = task.title + " (fork)"
        copy.parent = task.archived ? nil : task.parent ?? task.id
        copy.pinned = false
        copy.unread = false
        copy.folded = false
        copy.archived = false
        let new = CodeTask(saved: copy, key: SettingsStore.shared.key)
        if let parent = copy.parent { all.first { $0.id == parent }?.folded = false }
        adopt(new)
        return new
    }

    func addSection(_ name: String) -> UUID {
        let section = ChatSection(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        sections.append(section)
        save()
        return section.id
    }

    func renameSection(_ id: UUID, to name: String) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func setSectionFolded(_ id: UUID, _ folded: Bool) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[i].folded = folded
        save()
    }

    /// Removes the section; its sessions go back to the list.
    func deleteSection(_ id: UUID) {
        sections.removeAll { $0.id == id }
        for task in all where task.section == id { task.section = nil }
        save()
    }

    nonisolated static var defaultFile: URL { URL.applicationSupportDirectory.appending(path: "Assistant/sessions.json") }

    /// Folders of earlier sessions, newest first, for the picker.
    var recentFolders: [URL] {
        var seen = Set<URL>()
        return all.map(\.workspace.root).filter { seen.insert($0).inserted }.prefix(5).map { $0 }
    }

    /// Rename in the "…" menu; an empty name goes back to the first question.
    func rename(_ task: CodeTask, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        task.customTitle = name.isEmpty ? nil : name
        save()
    }

    /// Takes a session out of the list, with its undo copies and its shell. A session that is working can't be deleted.
    func delete(_ task: CodeTask) {
        guard !task.working else { return }
        all.removeAll { $0 === task }
        for child in all where child.parent == task.id { child.parent = nil } // what was under it stays
        if current === task { current = nil }
        try? FileManager.default.removeItem(at: task.workspace.copies)
        task.terminal.shell.stop()
        save()
    }

    func plug(_ task: CodeTask?) -> ConnectorPlug {
        ConnectorPlug(store: task?.connectors ?? .shared, place: "session", off: { task?.connectorsOff ?? self.homeConnectorsOff }, set: { id, on in
            if let task { task.setConnector(id, on: on) } else if on { self.homeConnectorsOff.remove(id) } else { self.homeConnectorsOff.insert(id) }
        })
    }

    func newSession() {
        current = nil
        folder = folder ?? recentFolders.first
    }

    func chooseFolder() { if let url = Self.pickFolder() { folder = url } }

    /// The Mac's own folder picker.
    static func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Work here"
        panel.message = "Pick the folder Bloub may work in. He can't touch anything outside it."
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: Sub-sessions (Ben, 26 Nov)

    /// Start, on the card or in the box: a session of its own under `first`, with its model and approval mode, that knows
    /// only the brief. One level: a sub-session gets none of its own.
    @discardableResult func startSubSession(of first: CodeTask, _ wanted: CodeTask.SubProposal) -> CodeTask? {
        let brief = wanted.brief.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = wanted.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard first.origin == nil, !first.archived, !brief.isEmpty else { return nil }
        let task = first.subSession(folder: URL(fileURLWithPath: wanted.folder))
        task.origin = first.id
        task.customTitle = name.isEmpty ? nil : name
        task.parent = first.parent ?? first.id
        all.first { $0.id == task.parent }?.folded = false
        watch(task)
        all.insert(task, at: 0)
        save()
        task.send(brief)
        return task
    }

    /// Start on Bloub's proposal: you stay where you are.
    func startProposed(_ id: UUID, in first: CodeTask) {
        guard case .proposal(let wanted)? = first.entries.first(where: { $0.id == id })?.kind, wanted.state == .waiting,
              let task = startSubSession(of: first, wanted) else { return }
        first.proposalStarted(id, session: task.id)
    }

    /// What the "New sub-session" box shows: what you typed before, or an empty one in the same folder.
    func subDraft(_ first: UUID) -> CodeTask.SubProposal {
        subDrafts[first] ?? CodeTask.SubProposal(name: "", brief: "", folder: all.first { $0.id == first }?.workspace.root.path ?? "")
    }

    /// Start in your own box: it opens.
    func startDrafted(_ first: UUID) {
        guard let task = all.first(where: { $0.id == first }), let started = startSubSession(of: task, subDraft(first)) else { return }
        subDrafts[first] = nil
        current = started
    }

    private func report(_ task: CodeTask) {
        guard let first = all.first(where: { $0.id == task.origin }) else { return }
        let said = task.turnReport
        first.receive(CodeTask.SubReport(session: task.id, name: task.title, text: said.text, ok: said.ok))
    }

    /// Starts a session in the chosen folder with your first message.
    func start(_ text: String) {
        guard let folder else { return }
        let settings = SettingsStore.shared
        let task = CodeTask(workspace: Workspace(root: folder), mode: settings.approval, model: settings.model, key: SettingsStore.shared.key)
        for connector in homeConnectorsOff { task.setConnector(connector, on: false) } // what you switched off here
        homeConnectorsOff = []
        adopt(task)
        task.send(text)
    }

    /// Puts a task at the top of the list, opens it and keeps it saved.
    func adopt(_ task: CodeTask) {
        watch(task)
        all.insert(task, at: 0)
        current = task
        save()
    }

    /// For the look back and your search: the sessions of one folder, plus your chats. Another folder's sessions are never in it.
    func historyDocs(folder: String, excluding id: UUID? = nil) -> [HistoryDoc] {
        let sessions = all.map { other in
            (id: other.id, title: other.title, date: other.entries.last?.date ?? .distantPast, folder: other.workspace.root.path,
             texts: other.entries.compactMap { entry -> String? in
                switch entry.kind { case .you(let said), .bloub(let said): said; default: nil }
            },
             yours: other.entries.compactMap { entry -> Bool? in
                switch entry.kind { case .you: true; case .bloub: false; default: nil }
            })
        }
        return HistoryIndex.docs(of: sessions, inFolder: folder, excluding: id) + (chatDocs?() ?? [])
    }

    /// Every session, for Bloub on his own: his own work looks at all your folders.
    func allDocs() -> [HistoryDoc] {
        all.map { other in
            let said = other.entries.compactMap { entry -> (String, Bool)? in
                switch entry.kind { case .you(let said): (said, true); case .bloub(let said): (said, false); default: nil }
            }
            return HistoryDoc(kind: .session, id: other.id.uuidString, title: other.title, date: other.entries.last?.date ?? .distantPast,
                              texts: said.map(\.0), yours: said.map(\.1), folder: other.workspace.root.path)
        }
    }

    /// Your search in Code: where your words are in this folder's sessions and in your chats, and, by name only, the sessions
    /// of other folders (Ben, 25 Nov). Their messages are never looked into.
    func historyHits(_ query: String) -> [HistoryHit] {
        guard let folder = (current?.workspace.root ?? self.folder)?.path else { return HistoryIndex.search(query, in: chatDocs?() ?? []) }
        let here = URL(fileURLWithPath: folder).standardizedFileURL.path
        let elsewhere = all.filter { $0.workspace.root.standardizedFileURL.path != here }.map {
            HistoryDoc(kind: .session, id: $0.id.uuidString, title: $0.title, date: $0.entries.last?.date ?? .distantPast, texts: [], folder: $0.workspace.root.path)
        }
        return HistoryIndex.search(query, in: historyDocs(folder: folder) + elsewhere)
    }

    private func watch(_ task: CodeTask) {
        task.brain = .shared
        task.historyDocs = { [weak self, weak task] in // the sessions of this folder only, plus your chats (Ben, 25 Nov)
            guard let self, let task else { return [] }
            return self.historyDocs(folder: task.workspace.root.path, excluding: task.id)
        }
        task.didChange = { [weak self] in self?.save() }
        task.didFinish = { [weak self, weak task] in
            guard let self, let task else { return }
            self.report(task) // a sub-session tells the one that started it
            if self.current !== task { task.unread = true } // done while you were elsewhere: a dot, like a chat
            self.finished?() // Bloub on his own looks again a little later
        }
        task.showBrowser = { [weak self, weak task] in // Bloub opened or looks at a page: you see it at once
            guard let self, self.current === task else { return }
            self.browser(true)
            self.tool = .browser
        }
    }

    enum Tool { case browser, terminal }

    /// What the column on the right shows: the tab you picked, or whichever of the two is open.
    var shownTool: Tool? {
        if browserOpen && (tool == .browser || !terminalOpen) { return .browser }
        return terminalOpen ? .terminal : nil
    }

    func toggle(_ which: Tool) {
        if which == .browser { browser(!browserOpen) } else { terminalOpen.toggle() }
        if which == .browser ? browserOpen : terminalOpen { tool = which }
    }

    /// Opens a project file (an .html you made, for example) in the session's browser, in front.
    func openInBrowser(_ task: CodeTask, _ url: URL) {
        browser(true)
        tool = .browser
        task.browser.open(url, root: task.workspace.root)
    }

    /// The header's button: you hide or show the Environment panel yourself.
    func toggleEnvironment() {
        environmentOpen.toggle()
        hidForBrowser = false
    }

    /// Ben, 24 Nov: the Environment panel makes room when the browser opens, and comes back when it closes.
    private func browser(_ open: Bool) {
        guard open != browserOpen else { return }
        browserOpen = open
        if !open { browserFull = false }
        if open, environmentOpen { environmentOpen = false; hidForBrowser = true }
        if !open, hidForBrowser { environmentOpen = true; hidForBrowser = false }
    }

    /// Waits a second after the last change and writes off the main thread; `flush()` (the app quitting) writes at once.
    func save() {
        dirty = true
        saveTask?.cancel()
        guard let saveDelay else { return write(wait: true) }
        saveTask = Task {
            try? await Task.sleep(for: saveDelay)
            if !Task.isCancelled { write(wait: false) }
        }
    }

    func flush() {
        saveTask?.cancel()
        if dirty { write(wait: true) }
    }

    private func write(wait: Bool) {
        dirty = false
        let tasks = all.map(\.saved), sections = sections, file = file, sectionsFile = sectionsFile
        let job = {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(tasks).write(to: file, options: .atomic)
                try JSONEncoder().encode(sections).write(to: sectionsFile, options: .atomic)
            } catch {
                notchLog.error("saving sessions failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if wait { Self.writer.sync(execute: job) } else { Self.writer.async(execute: job) }
    }

    private static let writer = DispatchQueue(label: "bloub.sessions.save", qos: .utility) // one at a time, in order
}

/// Code mode's sidebar: search, new session, your sessions; you at the bottom. No chats here.
struct SessionSidebar: View {
    let sessions: CodeSessions
    let overlays: Overlays
    @Bindable var preferences: SidebarPreferences
    @State private var query = demoSearch
    @State private var showArchived = CommandLine.arguments.contains("-menuDemo") // for pictures
    @AppStorage("codePinnedFolded") private var pinnedFolded = false
    @AppStorage("codeSessionsFolded") private var loneFolded = false
    @State private var seeingMore: Set<String> = [] // groups opened past their first sessions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) { // the rows close together (Ben, 24 Nov)
            ForEach(preferences.ordered([
                SidebarItemID.codeNewSession, SidebarItemID.codeSearch, SidebarItemID.codeArtifacts,
                SidebarItemID.codeScheduled, SidebarItemID.codeCustomize
            ], for: SidebarOrderKey.codeControls), id: \.self) { control in
                if control == SidebarItemID.codeNewSession {
                    Button { withAnimation(.spring(duration: 0.35)) { overlays.customize = false; sessions.newSession() } } label: {
                        Label("New session", ink: "plus").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(SolidButtonStyle())
                    .padding(.bottom, 6)
                    .background(WindowProbe()) // lets the self-test check that the title row doesn't cover the top of the sidebar
                } else if control == SidebarItemID.codeSearch {
                    SearchField(text: $query, prompt: "Search sessions").padding(.bottom, 6)
                } else if control == SidebarItemID.codeArtifacts {
                    Button {} label: { Label("Artifacts", ink: "copy") }.help("Coming later")
                        .buttonStyle(GlassMenuRow())
                } else if control == SidebarItemID.codeScheduled {
                    Button {} label: { Label("Scheduled", ink: "clock") }.help("Coming later")
                        .buttonStyle(GlassMenuRow())
                } else {
                    Button {
                        withAnimation(.spring(duration: 0.35)) {
                            if overlays.customize { sessions.newSession() } // pressed again: back to the home screen
                            overlays.customize.toggle()
                        }
                    } label: {
                        Label("Customize", ink: "sliders")
                    }
                    .help("Skills, connectors and plugins")
                    .buttonStyle(GlassMenuRow())
                }
            }
            ActivityRow(overlays: overlays)
            TodoRow(overlays: overlays)
            }
            .padding(.vertical, 4)
            ScrollView { LazyVStack(alignment: .leading, spacing: 2) { // our own rows, evenly spaced like Claude's sidebar (Ben, 3 Dec)
                if !query.isEmpty {
                    let hits = sessions.historyHits(query), words = HistoryIndex.words(query)
                    Section(hits.count == 1 ? "1 result" : "\(hits.count) results") {
                        if hits.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
                        ForEach(hits) { hit in
                            HistoryResultRow(hit: hit, words: words, selected: hit.kind == .session && sessions.current?.id.uuidString == hit.id) {
                                overlays.customize = false
                                HistoryLink.open(hit.source)
                            }
                        }
                    }
                } else {
                    // Like Claude's sidebar (Ben, 3 Dec): headings with chevrons; sections show 10, Sessions 15, then See more.
                    if !sessions.pinned.isEmpty {
                        GroupHeader(title: "Pinned", folded: $pinnedFolded)
                        if !pinnedFolded { limited(sessions.pinned, group: "pinned", first: 10) }
                    }
                    ForEach(sessions.sections) { section in
                        GroupHeader(title: section.name, folded: Binding(get: { section.folded }, set: { sessions.setSectionFolded(section.id, $0) }), hover: { inside in
                            if inside { overlays.hovered = .sessionSection(section.id) } else if overlays.hovered == .sessionSection(section.id) { overlays.hovered = nil }
                        })
                        if !section.folded { limited(sessions.sessions(in: section.id), group: section.id.uuidString, first: 10) }
                    }
                    GroupHeader(title: "Sessions", folded: $loneFolded)
                    if !loneFolded { limited(sessions.sessions(in: nil), group: "sessions", first: 15) }
                    if !sessions.archived.isEmpty {
                        GroupHeader(title: "Archived · \(sessions.archived.count)", folded: Binding(get: { !showArchived }, set: { showArchived = !$0 }))
                        if showArchived { limited(sessions.archived, group: "archived", first: 15) }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8) }
            .scrollIndicators(.automatic)
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -12)
            ProfileRow(overlays: overlays)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(SidebarFill()) // solid, apart from the chat side
    }

    @ViewBuilder private func limited(_ tasks: [CodeTask], group: String, first: Int) -> some View {
        let open = seeingMore.contains(group)
        rows(open ? tasks : Array(tasks.prefix(first)))
        if tasks.count > first {
            SeeMoreRow(hidden: tasks.count - first, open: Binding(get: { open }, set: { if $0 { seeingMore.insert(group) } else { seeingMore.remove(group) } }))
        }
    }

    /// Each session, with what is nested under it.
    private func rows(_ tasks: [CodeTask]) -> some View {
        ForEach(tasks.flatMap { task in [(task, false)] + (task.folded || task.archived ? [] : sessions.children(of: task.id).map { ($0, true) }) }, id: \.0.id) { task, child in
            ListRow(item: task, selected: sessions.current === task, child: child, hasChildren: !child && !sessions.children(of: task.id).isEmpty,
                    overlays: overlays, target: .session(task.id),
                    open: { overlays.customize = false; sessions.current = task }, // picking a session leaves the Customize page
                    toggleFold: { sessions.setFolded(task, !task.folded) },
                    status: task.origin == nil ? nil : task.waitsForYou ? .waiting : task.working ? .working : nil)
                .accessibilityActions {
                    Button(task.archived ? "Restore" : "Archive") { sessions.archive(task, !task.archived) }
                    Button("Rename") { overlays.ask(.renameSession(task.id), text: task.title) }
                    if task.origin == nil && !task.archived { Button("New sub-session") { overlays.ask(.subSession(task.id)) } }
                    Button("Delete") { overlays.ask(.deleteSession(task.id)) }
                }
        }
    }
}

/// Code mode: the new-session screen (pick a folder, Bloub peeking behind the picker) or a session, with the
/// environment panel and, when open, the browser and the terminal on the far right.
struct CodeView: View {
    @Bindable var sessions: CodeSessions
    let place: WindowPlace
    var top: CGFloat = 0 // room for the title row in full screen: only the middle column has the row above it
    var headerRoom: (leading: CGFloat, trailing: CGFloat) = (0, 0) // the title row's buttons, when the sidebar is hidden
    @State private var width: CGFloat = 0

    static let chatMin: CGFloat = 380, panel: CGFloat = 290, toolMin: CGFloat = 320

    /// The browser or terminal gives way first: down to 320; up to 480, or 770 when the Environment panel has made
    /// room. The chat keeps the rest, at least 420 when it can.
    // shortcut: below 990 pt with the panel open (full screen on a screen under 1280 pt with the sidebar open) the
    // columns overflow; the panel could fold away there if such screens matter
    static func toolWidth(_ width: CGFloat, panel: Bool = true) -> CGFloat {
        let beside = panel ? Self.panel : 0
        return min(480 + Self.panel - beside, max(toolMin, width - beside - 420))
    }

    var body: some View {
        Group {
            if let task = sessions.current {
                if sessions.browserFull && sessions.shownTool == .browser { // the browser over everything but the sidebar (Ben, 24 Nov)
                    ToolColumn(sessions: sessions, task: task, tool: .browser, full: true,
                               room: headerRoom.leading, top: place.fullScreen ? MainView.fullScreenTop : 0)
                        .ignoresSafeArea(.container, edges: .top)
                } else {
                // A solid header over everything, with a line under it, like Claude's (Ben, 24 Nov); the columns below.
                VStack(spacing: 0) {
                    SessionHeader(title: task.title, sessions: sessions, height: place.rowHeight,
                                  top: place.fullScreen ? MainView.fullScreenTop : 0, room: headerRoom,
                                  above: sessions.all.first { $0.id == task.origin }.map { first in (first.title, { sessions.current = first }) })
                        .zIndex(1) // above the messages: they scroll under it and must not show through (Ben, 24 Nov)
                    HStack(spacing: 0) {
                        SessionView(task: task, sessions: sessions)
                        if sessions.environmentOpen {
                            EnvironmentPanel(task: task, sessions: sessions)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        if let tool = sessions.shownTool {
                            ToolColumn(sessions: sessions, task: task, tool: tool)
                                .frame(width: Self.toolWidth(width, panel: sessions.environmentOpen))
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .clipped() // nothing from the columns draws over the header
                }
                .ignoresSafeArea(.container, edges: .top) // the header sits in the title band, level with the traffic lights
                }
            } else {
                HStack(spacing: 0) { NewSession(sessions: sessions, place: place).padding(.top, top) }
            }
        }
        .animation(.spring(duration: 0.35), value: sessions.shownTool)
        .animation(.spring(duration: 0.35), value: sessions.environmentOpen)
        // Written after the layout pass, like the sidebar's width (a write during it crashed the app, 24 Nov).
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { new in
            DispatchQueue.main.async {
                if abs(width - new) >= 1 { width = new }
                fit()
            }
        }
        .onChange(of: sessions.shownTool) { fit() }
        .onChange(of: sessions.environmentOpen) { fit() }
        .onChange(of: sessions.current == nil) { fit() }
        .onDisappear { place.window?.minSize.width = WindowPlace.smallest.width }
    }

    /// Ben, 24 Nov: opening the browser or the terminal must never push the Environment panel out of the window.
    /// So the window can't get narrower than the open columns need, and widens (up to the screen) when one opens.
    private func fit() {
        guard let window = place.window, width > 0 else { return }
        let needed = sessions.current == nil ? 0
            : Self.chatMin + (sessions.environmentOpen ? Self.panel : 0) + (sessions.shownTool == nil ? 0 : Self.toolMin)
        let beside = window.frame.width - width // the sidebar
        window.minSize.width = max(WindowPlace.smallest.width, beside + needed)
        guard width < needed - 0.5, !window.styleMask.contains(.fullScreen), let screen = window.screen?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(screen.width, frame.width + needed - width)
        frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
        window.setFrame(frame, display: true, animate: true)
    }
}

/// Nothing started yet: the folder picker in the middle, Bloub hiding behind it, the typing row below.
private struct NewSession: View {
    @Bindable var sessions: CodeSessions
    let place: WindowPlace
    @State private var text = debugTyped

    var body: some View {
        VStack(spacing: 0) {
            if PlanUsage.shared.visible { HStack { PlanUsageCard(); Spacer() }.padding([.top, .leading], 16) } // your plan, top left (Ben, 3 Dec)
            Spacer()
            ZStack(alignment: .topTrailing) {
                PeekingBloub(place: place).padding(.trailing, 22)
                picker
            }
            .frame(width: 320)
            Spacer()
            TypingRow(text: $text, prompt: sessions.folder == nil ? "Choose a folder first" : "Describe a task for Bloub",
                      busy: sessions.folder == nil, inCode: true, send: {
                sessions.start(text)
                text = ""
            }, plug: sessions.plug(nil))
            CodeBar(folder: sessions.folder, model: SettingsStore.shared.model, mode: SettingsStore.shared.approval, used: 0,
                    pickModel: { SettingsStore.shared.model = $0 }, pickMode: { SettingsStore.shared.approval = $0 })
        }
        .frame(maxWidth: .infinity)
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(sessions.recentFolders, id: \.self) { folder in
                Button { sessions.folder = folder } label: {
                    HStack {
                        Label(folder.lastPathComponent, ink: "folder")
                        Spacer()
                        if sessions.folder == folder { InkIcon("check", size: 15) }
                    }
                }
            }
            if let folder = sessions.folder, !sessions.recentFolders.contains(folder) {
                HStack { Label(folder.lastPathComponent, ink: "folder"); Spacer(); InkIcon("check", size: 15) }
                    .font(.system(size: 15)).padding(.horizontal, 10).frame(height: 28)
            }
            if !sessions.recentFolders.isEmpty || sessions.folder != nil { Divider().padding(.vertical, 3) }
            Button { sessions.chooseFolder() } label: {
                HStack { Text("Choose folder…"); Spacer(); InkIcon("chevron-down", size: 13) }
            }
        }
        .buttonStyle(GlassMenuRow())
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))) // not see-through: Bloub hides behind it
        .solidCard(padding: 0)
    }
}

/// Bloub hiding behind the folder picker: he peeks over its edge and sinks back, his eyes on you, as if to say: press it.
private struct PeekingBloub: View {
    let place: WindowPlace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var active: Bool { AppFront.shared.active } // holds still while Bloub isn't the app in front

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !active)) { timeline in
            let t = reduceMotion ? 1.0 : timeline.date.timeIntervalSinceReferenceDate
            // 0 hidden, 1 peeking with his eyes over the edge; the self-test holds him up so its picture can check him
            let peek = reduceMotion || isTestRun ? 1 : (sin(t * 0.9) + 1) / 2
            Bloub(center: place.center, caret: nil, typedAt: .distantPast, entrance: .greet(big: false),
                  maxTravel: 0, maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                .frame(width: 54, height: 54)
                .rotationEffect(.degrees(reduceMotion || isTestRun ? 0 : sin(t * 0.7) * 7))
                .offset(x: reduceMotion || isTestRun ? 0 : sin(t * 0.45) * 8, y: 30 - 72 * peek)
        }
        .frame(width: 70, height: 60, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// A session: what you and Bloub said and did, the typing row and the bar under it.
private struct SessionView: View {
    let task: CodeTask
    let sessions: CodeSessions
    @State private var text = debugTyped
    @State private var seen: Set<UUID>? // what was already there when the session opened: shown, not typed again
    @State private var typedOut = Set<UUID>() // answers whose last letter is out: the sources under them wait for it
    @State private var viewport: CGFloat = 0  // the message area's height, for the room under the newest message

    var body: some View {
        sessionBody
    }

    private var sessionBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        let home = task.working ? nil : task.entries.last { if case .bloub = $0.kind { true } else { false } }?.id
                        let items = shown
                        ForEach(items) { item in
                            switch item {
                            case .entry(let entry):
                                row(entry)
                                    .background { if entry.id == home { WindowProbe(name: "home") } } // floating Bloub sits here
                                    .padding(.leading, { if case .you = entry.kind { 0 } else { MessageRow.gutter } }())
                                    .id(entry.id)
                            case .web(let id, let steps): // a run of searches and pages, one block like Chat's
                                WebSteps(steps: steps, live: task.working && id == items.last?.id)
                                    .padding(.leading, MessageRow.gutter)
                                    .id(id)
                            case .commands(let id, let ran):
                                RanCommands(commands: ran)
                                    .padding(.leading, MessageRow.gutter)
                                    .id(id)
                            }
                        }
                        let questions = task.connectors.requests.filter { $0.chat == task.id } // a connector tool waits for your OK
                        ForEach(questions) { ToolRequestCard(request: $0, store: task.connectors).padding(.leading, MessageRow.gutter).id($0.id) }
                        if task.working, questions.isEmpty {
                            ThinkingDots(ink: .primary).background(WindowProbe(name: "home")).padding(.leading, MessageRow.gutter).id("working")
                        }
                        if task.planWaiting {
                            HStack(spacing: 10) {
                                Text("That's Bloub's plan. Nothing changes until you say yes.")
                                    .font(.system(size: 15)).foregroundStyle(.secondary)
                                Spacer()
                                Button("Approve plan") { task.approvePlan() }.buttonStyle(SolidButtonStyle(prominent: true))
                            }
                            .solidCard(padding: 12)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 16)
                    .padding(.bottom, viewport * 0.7) // room under the newest message: your message can sit at the top
                    .frame(maxWidth: .infinity)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
                .onChange(of: task.entries.count) {
                    guard let last = task.entries.last else { return }
                    if case .you = last.kind { withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(last.id, anchor: .top) } }
                }
                .onChange(of: task.connectors.requests.first { $0.chat == task.id }?.id, initial: true) { _, question in
                    guard let question else { return }
                    Task { try? await Task.sleep(for: .milliseconds(250)); withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(question, anchor: .center) } }
                }
            }
            TypingRow(text: $text, prompt: "Type / for commands", busy: task.working, inCode: true, here: task.skills,
                      send: { task.send(text); text = "" }, stop: { task.stop() },
                      queue: { task.queue($0) }, queued: task.queued, unqueue: { task.unqueue($0) },
                      sendNow: { task.sendNow($0) }, sentNow: task.sendingNow,
                      goesIn: task.runs.first?.run.state == .working ? "Goes in when the subagent finishes" : "Goes in after this step",
                      takeBack: { task.takeBack(sentNow: $0) }, plug: sessions.plug(task))
            CodeBar(folder: task.workspace.root, model: task.model, mode: task.mode, used: Double(task.lastRead) / 1_000_000,
                    pickModel: { task.model = $0 }, choices: task.modelChoices, pickMode: { task.mode = $0 })
        }
        .frame(minWidth: CodeView.chatMin)
        .onAppear { seen = Set(task.entries.map(\.id)); if text.isEmpty { text = task.draft } }
        .onChange(of: text) { task.draft = text } // your unsent words stay with this session
        .onChange(of: task.id) { seen = Set(task.entries.map(\.id)); text = task.draft }
    }

    /// What the list shows: the entries, with each run of web steps gathered into one block.
    private enum Shown: Identifiable {
        case entry(CodeTask.Entry), web(UUID, [Claude.Step]), commands(UUID, [CodeTask.Action])
        var id: UUID { switch self { case .entry(let entry): entry.id; case .web(let id, _), .commands(let id, _): id } }
    }

    private var shown: [Shown] {
        var items: [Shown] = []
        for entry in task.entries {
            // Commands he ran in a row become one line, "Ran 2 commands ›" (Ben's reference, 24 Nov); one that still
            // waits for your OK stays a full card with Run / Don't.
            if case .action(let action) = entry.kind, action.words.hasPrefix("Run "), action.state != .asking {
                if case .commands(let id, let ran)? = items.last { items[items.count - 1] = .commands(id, ran + [action]) }
                else { items.append(.commands(entry.id, [action])) }
                continue
            }
            guard case .web(let step) = entry.kind else { items.append(.entry(entry)); continue }
            if case .web(let id, let steps)? = items.last { items[items.count - 1] = .web(id, steps + [step]) }
            else { items.append(.web(entry.id, [step])) }
        }
        if task.working, !task.thinkingNow.isEmpty { // what he thinks right now joins the steps, live
            if case .web(let id, let steps)? = items.last { items[items.count - 1] = .web(id, steps + [.thinking(task.thinkingNow)]) }
            else { items.append(.web(Self.thinkingID, [.thinking(task.thinkingNow)])) }
        }
        return items
    }

    private static let thinkingID = UUID()

    /// Bloub's last words in each of your turns. Only they get Copy: an invisible Copy under his remarks in between
    /// left a gap before his steps (Ben, 24 Nov).
    private var finals: Set<UUID> {
        var ids = Set<UUID>(), last: UUID?
        for entry in task.entries {
            if case .you = entry.kind { if let last { ids.insert(last) }; last = nil }
            if case .bloub = entry.kind { last = entry.id }
        }
        if let last, !task.working { ids.insert(last) }
        return ids
    }

    @ViewBuilder private func row(_ entry: CodeTask.Entry) -> some View {
        switch entry.kind {
        case .you(let said):
            VStack(alignment: .trailing, spacing: 4) {
                if task.origin != nil, entry.id == task.entries.first?.id { // a sub-session starts with its brief
                    Text("Brief from \(sessions.all.first { $0.id == task.origin }?.title ?? "a deleted session")")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer(minLength: 80)
                    SentText(text: said, here: task.skills)
                        .font(.system(size: 17))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
        case .bloub(let said): // a new answer types itself out, like in Chat
            CodeAnswer(said: said, typing: (seen.map { !$0.contains(entry.id) } ?? false) && !typedOut.contains(entry.id), final: finals.contains(entry.id), date: entry.date,
                       typed: Binding(get: { typedOut.contains(entry.id) },
                                      set: { if $0 { typedOut.insert(entry.id) } else { typedOut.remove(entry.id) } }))
        case .sources(let sources): // they wait until the answer above has typed its last letter
            let before = task.entries.prefix { $0.id != entry.id }.last { if case .bloub = $0.kind { true } else { false } }
            let settled = before.map { typedOut.contains($0.id) } ?? true
            SourcesLine(sources: sources).opacity(settled ? 1 : 0).allowsHitTesting(settled).animation(.easeOut(duration: 0.25), value: settled)
        case .plan(let steps):
            PlanCard(steps: steps)
        case .notice(let said):
            Label(said, ink: "warning", size: 19).font(.system(size: 16)).foregroundStyle(.secondary)
        case .failure(let said): // Claude couldn't be reached: say why and offer to ask again
            VStack(alignment: .leading, spacing: 6) {
                Label(said, ink: "warning", size: 19).font(.system(size: 16)).foregroundStyle(.secondary)
                if entry.id == task.entries.last?.id, !task.working {
                    Button { task.retry() } label: { Label("Try again", ink: "regenerate", size: 14) }
                        .buttonStyle(MessageActionStyle()).padding(.leading, -8)
                }
            }
        case .ask(let question):
            QuestionBox(text: question.text, options: question.options, answer: question.answer) { task.answerQuestion(entry.id, with: $0) }
        case .review(let review):
            SkillReviewView(review: review) { task.resolveReview(entry.id, $0) }
        case .suggestion(let id):
            SkillSuggestionView(id: id)
        case .proposal(let proposal):
            SubProposalCard(proposal: proposal, firstFolder: task.workspace.root.path,
                            edit: { new in task.edit(proposal: entry.id) { $0 = new } },
                            start: { sessions.startProposed(entry.id, in: task) },
                            decline: { task.answer(entry.id, yes: false) },
                            open: sessions.all.first { $0.id == proposal.session }.map { other in { sessions.current = other } })
        case .report(let report):
            SubReportCard(report: report,
                          open: sessions.all.first { $0.id == report.session }.map { other in { sessions.current = other } })
        case .subagent(let run):
            SubagentLine(run: run) { task.stopSubagent() }
        case .limit(let said):
            VStack(alignment: .leading, spacing: 6) {
                Label(said, ink: "warning", size: 19).font(.system(size: 16)).foregroundStyle(.secondary)
                Button { Budget.shared.openSettings?() } label: { Label("Change limit", ink: "sliders", size: 14) }
                    .buttonStyle(MessageActionStyle()).padding(.leading, -8)
            }
        case .browser(let line, let looked):
            Label(line, ink: looked ? "review" : "web", size: 13)
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2) }
        case .web: // shown gathered, as a WebSteps block
            EmptyView()
        case .action(let action):
            ActionRow(action: action,
                      allow: { task.answer(entry.id, yes: true) },
                      refuse: { task.answer(entry.id, yes: false) },
                      undo: { task.undo(entry.id) },
                      open: action.state == .done && action.path.lowercased().hasSuffix(".html") && !action.words.hasPrefix("Delete")
                          ? { if let url = try? task.workspace.resolve(action.path) { sessions.openInBrowser(task, url) } } : nil)
        }
    }
}

/// One of Bloub's answers in Code mode. Under his last words of a turn, only when you point at them (Ben, 24 Nov):
/// a small copy icon and when it was said, like Claude's.
struct CodeAnswer: View {
    let said: String
    let typing: Bool
    var final = true // his last words of a turn: they get the copy icon
    var date: Date? = nil
    var typed: Binding<Bool>? = nil
    @State private var hovering = CommandLine.arguments.contains("-hoverActions") // self-test: the row as it looks when pointed at

    /// "Just now", then "1 minute ago", "2 hours ago"…
    static func ago(_ date: Date, now: Date = .now) -> String {
        now.timeIntervalSince(date) < 60 ? "Just now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AnswerView(text: said, typing: typing, typed: typed)
                .font(.system(size: 17))
                .lineSpacing(3)
                .textSelection(.enabled)
            if final {
                HStack(spacing: 4) {
                    CopyButton(text: said, iconOnly: true)
                    if let date {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text(Self.ago(date)).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                    }
                }
                .opacity(hovering && typed?.wrappedValue != false ? 1 : 0)
                .padding(.leading, -8)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// The typing row, in glass, with the solid send button on top.
struct TypingRow: View {
    @Binding var text: String
    let prompt: String
    var busy = false
    var inCode = false             // the "/" menu shows the Code-only commands too
    var here: [Skill] = []         // skills installed only for this chat or session
    let send: () -> Void
    var stop: (() -> Void)? = nil // while busy, Stop takes the send button's place
    var files: TypingFiles? = nil  // Chat: the + and the files waiting to go (P3); Code has none yet
    var queue: ((String) -> Void)? = nil   // while he works: Return or ↵ puts your message in line
    var queued: [String] = []              // what is in line
    var unqueue: ((Int) -> Void)? = nil
    var sendNow: ((Int) -> Void)? = nil    // Send now on a waiting message
    var sentNow: [String] = []             // Code: pressed, waiting for his next step
    var goesIn = ""
    var takeBack: (Int) -> Void = { _ in }
    var plug: ConnectorPlug? = nil         // which connectors this chat or session may use
    @State private var width: CGFloat = 0
    @FocusState private var typing: Bool
    @State private var slash = SlashController()
    @State private var dictation = Dictation()

    var body: some View {
        let nothing = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (files?.attachments.isEmpty ?? true)
        let empty = nothing || busy
        VStack(alignment: .leading, spacing: 8) {
            if let files, !files.attachments.isEmpty || files.refused != nil {
                AttachTray(attachments: files.attachments, folder: files.folder, refused: files.refused, remove: files.remove)
                    .padding(.top, 4)
            }
            if let unqueue {
                QueueTray(items: queued, remove: unqueue, sendNow: sendNow, sentNow: sentNow, goesIn: goesIn, takeBack: takeBack)
                    .padding(.top, 4)
            }
            if let problem = dictation.problem {
                Text(problem).font(.system(size: 13)).foregroundStyle(.red).padding(.horizontal, 6)
            }
            HStack(alignment: .bottom, spacing: 10) {
                PlusButton(attach: files?.attach, plug: plug)
                TextField(inCode && busy && width < 400 ? "Type /" : prompt, text: $text, axis: .vertical) // a narrow column keeps one line
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .lineLimit(1...8)
                    .focused($typing)
                    .slashKeys(slash, text: $text, inCode: inCode, here: here)
                    .onSubmit {
                        if slash.pickSelected(text: &text, inCode: inCode, here: here) { return }
                        if busy { if let queue, !nothing { queue(text); text = "" } } else if !empty { send() } // Return while he works: in line
                    }
                    .padding(.vertical, 6)
                MicButton(dictation: dictation, text: $text)
                if busy {
                    if let queue { QueueButton(empty: nothing) { queue(text); text = "" } }
                    if let stop { StopButton(action: stop) }
                } else { SendButton(empty: empty, action: send) }
            }
        }
        .background(WindowProbe(name: "input")) // floating Bloub watches you type here
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: text) { FloatingBloub.lastTyped = .now }
        .padding(.leading, files == nil && plug?.store.all.isEmpty != false ? 18 : 8)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .haloGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), cornerRadius: 22, glow: typing)
        .slashMenu(slash, text: $text, inCode: inCode, here: here)
        .animation(.spring(duration: 0.3), value: typing)
        .animation(.spring(duration: 0.3), value: files?.attachments.map(\.id))
        .frame(maxWidth: 720)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .onAppear { typing = true }
    }
}

/// What the typing row and the home box need for attaching: the files waiting, where their copies are, why one was
/// refused, and what + and × do.
struct TypingFiles {
    let attachments: [Attachment]
    let folder: URL
    let refused: String?
    let attach: () -> Void
    let remove: (Attachment) -> Void
}

/// The send arrow: a solid raised button sitting on the glass, bright when there is something to send.
struct SendButton: View {
    let empty: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            InkIcon("send", size: 17)
                .foregroundStyle(empty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                .frame(width: 30, height: 30)
                .background(Circle().fill(empty ? AnyShapeStyle(Color(nsColor: .controlColor)) : AnyShapeStyle(bloubAccent)))
                .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(empty)
        .growsOnHover()
        .help("Send")
        .accessibilityLabel("Send")
        .animation(.spring(duration: 0.3), value: empty)
    }
}

/// Under Code mode's typing row: the folder on the left; model, effort, approval rule and how full the memory is.
private struct CodeBar: View {
    let folder: URL?
    let model: AIModel
    let mode: ApprovalMode
    let used: Double
    let pickModel: (AIModel) -> Void
    var choices: [AIModel]? = nil          // a begun session: only its provider's
    let pickMode: (ApprovalMode) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
        HStack(spacing: 12) {
            Label(folder?.lastPathComponent ?? "No folder", ink: "folder", size: 16).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Group {
                ModelMenu(model: model, choices: choices, pick: pickModel)
                if model.isClaude { Text("High").foregroundStyle(.secondary) } // Code mode asks Claude to think harder than chat
                ChipMenu(title: mode.name, options: ApprovalMode.allCases.map { ($0, $0.name) }, pick: pickMode, danger: mode == .turbo)
                UsageRing(budget: .shared, memory: used)
            }
            .fixedSize() // the choices keep their size; the folder name gives way
        }
        HStack { PlanUsageLine(); Spacer() } // your plan's usage, like in Chat (mockup 2); its own row, the bar above is full
        if !model.isClaude { // mockup approved 26 Nov
            Text("No web search with this model." + (choices?.contains(.opus) == false
                 ? " This session stays with \(model.provider.name); start a new one to change provider." : ""))
                .font(.system(size: 12.5)).foregroundStyle(.tertiary).multilineTextAlignment(.trailing)
        }
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .frame(maxWidth: 720)
        .padding(.horizontal, 40)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }
}

/// A small choice in a bar: a click opens our glass list of options just above it.
/// The model menu: Claude's three, then yours, under their provider's name.
struct ModelMenu: View {
    let model: AIModel
    var choices: [AIModel]? = nil
    let pick: (AIModel) -> Void

    var body: some View {
        _ = SettingsStore.shared.providers // redraw when you add or remove one
        let list = choices ?? AIModel.all
        var menu = ChipMenu(title: model.name, options: list.map { ($0, $0.menuName) },
                            heading: list.contains { !$0.isClaude } ? { $0.provider.name } : nil, pick: pick)
        menu.startsOpen = CommandLine.arguments.contains("-openModelMenu") // for its picture
        return menu
    }
}

/// Orange for Turbo; otherwise the colour around it stays.
struct DangerTint: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.foregroundStyle(.orange) } else { content }
    }
}

struct ChipMenu<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    var heading: ((Value) -> String)? = nil // a line above the first option of each group
    let pick: (Value) -> Void
    var startsOpen = false
    var danger = false // Turbo (Ben, 3 Dec): a small warning sign and orange text
    @State private var open = false
    @FocusState private var chosen: Int? // the option the keyboard is on

    var body: some View {
        Button { withAnimation(.spring(duration: 0.25)) { open.toggle() } } label: {
            HStack(spacing: 3) {
                if danger { InkIcon("warning", size: 12) }
                Text(title)
                InkIcon("chevrons-up-down", size: 12)
            }
            .modifier(DangerTint(on: danger))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { if startsOpen { open = true } }
        .overlay(alignment: .bottomTrailing) {
            if open {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(options.indices, id: \.self) { i in
                        if let heading, i == 0 || heading(options[i - 1].0) != heading(options[i].0) {
                            Text(heading(options[i].0)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.top, 5)
                        }
                        Button(options[i].1) {
                            pick(options[i].0)
                            withAnimation(.spring(duration: 0.25)) { open = false }
                        }
                        .focused($chosen, equals: i)
                    }
                }
                .onAppear { chosen = 0 } // the keyboard lands in the list: arrows move, Return picks
                .onMoveCommand { direction in
                    let step = direction == .down ? 1 : direction == .up ? -1 : 0
                    chosen = ((chosen ?? 0) + step + options.count) % options.count
                }
                .buttonStyle(GlassMenuRow())
                .padding(6)
                .frame(width: heading == nil ? 180 : 250)
                .glassCard()
                .fixedSize()
                .offset(y: -26) // just above the chip
                .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                .onExitCommand { open = false }
            }
        }
        .zIndex(open ? 1 : 0)
    }
}

/// The panel on the right: where Bloub works, how full his memory is, what he made and changed.
private struct EnvironmentPanel: View {
    let task: CodeTask
    let sessions: CodeSessions
    @State private var detailsOpen = false

    var body: some View {
        let used = task.lastRead
        let made = Array(Set(task.changes.map(\.path))).sorted()
        let counts = task.workspace.lines(task.changes)
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                heading("Environment")
                EnvRow(icon: "laptop", title: "This Mac")
                EnvRow(icon: "folder", title: task.workspace.root.lastPathComponent, help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([task.workspace.root])
                }
                EnvRow(icon: "terminal", title: "Terminal", value: sessions.terminalOpen ? "Open" : "Closed",
                       help: sessions.terminalOpen ? "Close the terminal" : "Open the terminal") { sessions.toggle(.terminal) }
                EnvRow(icon: "web", title: "Browser", value: sessions.browserOpen ? "Open" : "Closed",
                       help: sessions.browserOpen ? "Close the browser" : "Open the browser") { sessions.toggle(.browser) }
                separator
                let runs = task.runs
                if !runs.isEmpty { // appears with the first subagent (mockup approved 26 Nov)
                    heading("Running tasks")
                    ForEach(runs, id: \.id) { item in TaskRow(run: item.run) { task.stopSubagent() } }
                    separator
                }
                heading("Context")
                let claude = task.model.isClaude // only Claude's memory size is known; others show what was last read
                HStack {
                    Text(claude ? "\(Int((Double(used) / 10_000).rounded()))% used" : "Last request")
                    Spacer()
                    Text(used.formatted(.number.notation(.compactName)) + (claude ? " / 1M" : " tokens")).foregroundStyle(.secondary)
                }
                .font(.system(size: 15))
                .monospacedDigit()
                .padding(.bottom, 6)
                if claude { ContextBar(task: task).padding(.bottom, 6) }
                EnvRow(icon: "chevron-right", title: "Details", turn: detailsOpen ? 90 : 0) {
                    withAnimation(.spring(duration: 0.3)) { detailsOpen.toggle() }
                }
                if detailsOpen { ContextBreakdown(task: task).padding(.vertical, 4) }
                separator
                let on = task.connectors.all.filter { $0.offersTools && !task.connectorsOff.contains($0.id) }.count
                EnvRow(title: "Connectors", value: on == 0 ? "None" : "\(on) on", help: "Manage connectors") { SlashActions.shared.openConnectors() }
                EnvRow(title: "Skills and plugins", value: "Later", quiet: true)
                separator
                heading("Outputs")
                if made.isEmpty { EnvRow(title: "Nothing yet", quiet: true) }
                ForEach(made, id: \.self) { path in
                    EnvRow(icon: "file", title: path, help: path.lowercased().hasSuffix(".html") ? "Open in the browser" : "Open") {
                        guard let url = try? task.workspace.resolve(path) else { return }
                        if path.lowercased().hasSuffix(".html") { sessions.openInBrowser(task, url) } else { SafeOpen.open(url) }
                    }
                }
                separator
                heading("Changes")
                if counts.isEmpty { EnvRow(title: "None yet", quiet: true) }
                ForEach(counts, id: \.path) { file in
                    HStack(spacing: 8) {
                        Text(file.path).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text("+\(file.added)").foregroundStyle(.green)
                        Text("−\(file.removed)").foregroundStyle(.red)
                    }
                    .font(.system(size: 15))
                    .monospacedDigit()
                    .frame(minHeight: 32)
                }
                if !counts.isEmpty {
                    Button("Undo all") { task.undoAll() }.buttonStyle(SolidButtonStyle()).padding(.top, 6)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .scrollIndicators(.never)
        .contentMargins(.top, 0, for: .scrollContent)
        .frame(width: CodeView.panel)
        .background(Color.primary.opacity(0.03))
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.08)).frame(width: 0.5) }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold)).padding(.bottom, 6)
    }

    private var separator: some View { Divider().padding(.vertical, 14) }
}

/// A subagent in the panel: while it works, what Bloub asked it to do, with Stop; afterwards what it cost, and it opens
/// to the task and the report.
private struct TaskRow: View {
    let run: CodeTask.SubagentRun
    let stop: () -> Void
    @State private var open = CommandLine.arguments.contains("-tasksOpen") // for pictures

    var body: some View {
        let working = run.state == .working
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                InkIcon(working ? "clock" : run.state == .finished ? "check" : "close", size: 13)
                    .foregroundStyle(working ? bloubTint : run.state == .finished ? Color.green : Color.secondary)
                    .padding(.top, 2)
                Button { toggle() } label: {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(run.name).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if !working { Text(ending).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 4)
                        if !working { chevron.padding(.top, 3) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(run.name), \(working ? "working" : ending)")
                .accessibilityHint(open ? "Hides its task" : "Shows its task")
                if working { Button("Stop", action: stop).buttonStyle(PillButtonStyle()).accessibilityLabel("Stop \(run.name)") }
            }
            VStack(alignment: .leading, spacing: 4) {
                if open {
                    if !working { label("Task Bloub gave it") }
                    words(run.task)
                    if !run.report.isEmpty {
                        label("Its report")
                        words(run.report)
                    }
                } else if working {
                    Text(run.task).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2)
                }
                if working {
                    Button { toggle() } label: {
                        HStack(spacing: 4) { chevron; Text(open ? "Less" : "Whole task") }
                            .font(.system(size: 12)).foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 21)
        }
        .padding(.vertical, 5)
    }

    private var chevron: some View {
        InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary)
    }
    private func toggle() { withAnimation(.spring(duration: 0.3)) { open.toggle() } }
    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 3)
    }
    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
    private var ending: String {
        let cost = run.cost > 0 ? MessageRow.price(run.cost) : ""
        let how = run.state == .stopped ? "Stopped" : run.state == .failed ? "Didn't finish" : cost.isEmpty ? "Finished" : ""
        return [how, cost].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One line of the environment panel: an icon, what it is, and a value on the right. Lines that do something
/// light up under the pointer, like Claude's.
private struct EnvRow: View {
    var icon: String? = nil
    let title: String
    var value: String? = nil
    var quiet = false
    var turn: Double = 0 // degrees, for the Details chevron
    var help: String? = nil
    var action: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        let line = HStack(spacing: 12) {
            if let icon { InkIcon(icon, size: icon.hasPrefix("chevron") ? 12 : 17).rotationEffect(.degrees(turn)).foregroundStyle(.secondary) }
            Text(title).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(quiet ? HierarchicalShapeStyle.secondary : .primary)
            Spacer(minLength: 8)
            if let value { Text(value).foregroundStyle(.secondary) }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 8)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) {
                line.background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(hovering ? 0.07 : 0)))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(help ?? "")
            .padding(.horizontal, -8) // the text lines up with the headings; the hover reaches a little past it
        } else {
            line.padding(.horizontal, -8)
        }
    }
}

private let contextColors: [Color] = [Color(red: 0.22, green: 0.54, blue: 0.87), Color(red: 0.5, green: 0.47, blue: 0.87),
                                      Color(red: 0.11, green: 0.62, blue: 0.46), Color(red: 0.73, green: 0.46, blue: 0.09)]

/// How full Bloub's memory for this session is, as one thin bar coloured by what fills it.
private struct ContextBar: View {
    let task: CodeTask

    var body: some View {
        let parts = task.contextParts
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(parts.indices, id: \.self) { i in
                    Rectangle().fill(contextColors[i % 4]).frame(width: max(1, geo.size.width * CGFloat(parts[i].tokens) / 1_000_000))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 5)
        .background(Capsule().fill(.primary.opacity(0.08)))
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel("Context used")
        .accessibilityValue("\(Int((Double(task.lastRead) / 10_000).rounded())) percent")
    }
}

/// What fills Bloub's memory in this session, roughly (text counted at about 4 characters a token).
private struct ContextBreakdown: View {
    let task: CodeTask

    var body: some View {
        let parts = task.contextParts
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parts.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2.5).fill(contextColors[i % 4]).frame(width: 10, height: 10)
                    Text(parts[i].name)
                    Spacer()
                    Text(parts[i].tokens.formatted(.number.notation(.compactName))).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2.5).fill(.primary.opacity(0.12)).frame(width: 10, height: 10)
                Text("Free space")
                Spacer()
                Text((1_000_000 - parts.map(\.tokens).reduce(0, +)).formatted(.number.notation(.compactName)))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Text("Compact session: later").foregroundStyle(.secondary).padding(.top, 2)
        }
        .font(.system(size: 14))
    }
}

/// Above a session, level with the traffic lights, solid with a line under it: its name on the left and on the far
/// right (Ben, 24 Nov) the list button that hides and shows the Environment panel. The name gets a menu later
/// (rename, fork, share, archive, delete).
private struct SessionHeader: View {
    let title: String
    let sessions: CodeSessions
    let height: CGFloat
    let top: CGFloat
    let room: (leading: CGFloat, trailing: CGFloat)
    var above: (title: String, open: () -> Void)? = nil // a sub-session: the way back to the one that started it
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let open = sessions.environmentOpen
        HStack(spacing: 8) {
            if let above {
                Button(action: above.open) {
                    HStack(spacing: 4) {
                        InkIcon("chevron-left", size: 12)
                        Text(above.title).lineLimit(1)
                    }
                    .font(.system(size: 14.5)).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back to \(above.title)")
                Text("/").foregroundStyle(.tertiary)
            }
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button { sessions.toggleEnvironment() } label: {
                InkIcon("list", size: 18)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(open ? 0.1 : 0)).padding(-5))
            }
            .buttonStyle(TitleIconStyle())
            .help(open ? "Hide the Environment panel" : "Show the Environment panel")
            .accessibilityLabel(open ? "Hide the Environment panel" : "Show the Environment panel")
        }
        .padding(.leading, 18 + room.leading)
        .padding(.trailing, 18 + room.trailing)
        .frame(height: height)
        .padding(.top, top)
        .background(scheme == .dark ? Color(white: 0.115) : Color(white: 0.965)) // solid, not see-through
        .overlay(alignment: .bottom) { Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5) }
    }
}

/// The column on the far right: the browser and the terminal, two tabs when both are open (mockup approved 24 Nov).
private struct ToolColumn: View {
    let sessions: CodeSessions
    let task: CodeTask
    let tool: CodeSessions.Tool
    var full = false       // the browser over everything but the sidebar
    var room: CGFloat = 0  // left room for the title row's buttons when the sidebar is hidden
    var top: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if sessions.browserOpen { tab(.browser, "Browser", "web") }
                if sessions.terminalOpen { tab(.terminal, "Terminal", "terminal") }
                Spacer()
                let close = tool == .browser ? "Close the browser" : "Close the terminal"
                Button { sessions.toggle(tool) } label: { InkIcon("close", size: 14).frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(close).accessibilityLabel(close)
            }
            .padding(.leading, 12 + room)
            .padding(.trailing, 12)
            .padding(.top, 10 + top)
            .padding(.bottom, 6)
            switch tool {
            case .browser:
                BrowserPane(browser: task.browser, root: task.workspace.root, full: sessions.browserFull, stop: { task.stop() }) {
                    withAnimation(.spring(duration: 0.35)) { sessions.browserFull.toggle() }
                }
                .id(task.id) // each session has its own
            case .terminal: TerminalPane(shell: task.terminal.shell).id(task.id) // one shell per session
            }
        }
        .background(Color.primary.opacity(0.03))
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.08)).frame(width: 0.5) }
    }

    private func tab(_ which: CodeSessions.Tool, _ title: String, _ icon: String) -> some View {
        let on = which == tool
        return Button { sessions.tool = which } label: {
            Label(title, ink: icon, size: 14)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(on ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(on ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The browser: back, forward, reload, the address (a web address, a file of the project or words to search) and
/// your own browser. A line says so while Bloub looks at the page.
private struct BrowserPane: View {
    @Bindable var browser: Browser
    let root: URL
    var full = false
    var stop: () -> Void = {} // Bloub is using the page: Stop ends his turn
    let toggleFull: () -> Void
    private static let prompt = "Address, project file or search"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                button("chevron-left", "Back", enabled: browser.canGoBack) { browser.back() }
                button("chevron-right", "Forward", enabled: browser.canGoForward) { browser.forward() }
                button("regenerate", "Reload", enabled: browser.url != nil) { browser.reload() }
                HStack(spacing: 6) {
                    InkIcon(browser.url?.isFileURL == true ? "file" : "web", size: 12).foregroundStyle(.secondary)
                    TextField(Self.prompt, text: $browser.address)
                        .textFieldStyle(.plain)
                        .onSubmit { browser.go(browser.address, root: root) }
                        .onExitCommand { browser.showAddress() } // Esc
                        // Left without Return (Ben, 24 Nov: a page was open, the bar empty): the page's address comes
                        // back, as in other browsers. AppKit's own signal: SwiftUI's focus state missed it.
                        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { note in
                            guard let field = note.object as? NSTextField,
                                  (field.placeholderString ?? field.placeholderAttributedString?.string) == Self.prompt,
                                  note.userInfo?["NSTextMovement"] as? Int != NSTextMovement.return.rawValue else { return }
                            DispatchQueue.main.async { browser.showAddress() } // after the field has written its text
                        }
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.06)))
                .padding(.horizontal, 4)
                button("expand", full ? "Leave full screen (Esc)" : "Full screen", enabled: true, action: toggleFull)
                    .keyboardShortcut(full ? .cancelAction : nil)
                Menu {
                    Button("Save a copy…") { browser.saveCopy() }.disabled(browser.url == nil)
                    Button("Open in your default browser") { browser.openInDefaultBrowser() }.disabled(browser.url == nil)
                    Divider()
                    Button(full ? "Leave full screen" : "Full screen", action: toggleFull)
                } label: {
                    InkIcon("more", size: 14).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(.secondary)
                .help("More")
                .accessibilityLabel("More")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            Divider()
            if browser.driving {
                HStack(spacing: 8) {
                    InkIcon("web", size: 13)
                    Text("Bloub is using this page").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button("Stop", action: stop)
                        .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.75)))
                        .help("Stop Bloub")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(bloubTint)
                .transition(.opacity)
            }
            if browser.looking {
                Label("Bloub is looking at this page", ink: "review", size: 13)
                    .font(.system(size: 12.5))
                    .foregroundStyle(bloubTint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(bloubTint.opacity(0.12))
                    .transition(.opacity)
            }
            if browser.url == nil && !browser.loading {
                VStack(spacing: 8) {
                    InkIcon(browser.failure == nil ? "web" : "warning", size: 28).foregroundStyle(.secondary)
                    Text(browser.failure == nil ? "Nothing open yet" : "Couldn't open this page").font(.system(size: 15, weight: .medium))
                    Text(browser.failure ?? "Type a web address, a file of this project or a search above. Bloub opens what he builds here to show you.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WebPage(browser: browser)
            }
        }
        .animation(.easeOut(duration: 0.2), value: browser.looking)
        .animation(.easeOut(duration: 0.2), value: browser.driving)
        .overlay { if browser.driving { Rectangle().strokeBorder(bloubTint, lineWidth: 2).allowsHitTesting(false) } } // he is working here
    }

    private func button(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { InkIcon(icon, size: 14).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!enabled)
            .help(label)
            .accessibilityLabel(label)
    }
}

/// The terminal: a real shell of yours, in the project folder. When you type `exit` it says so and starts again on click.
private struct TerminalPane: View {
    let shell: LiveShell

    var body: some View {
        ShellView(shell: shell)
            .id(shell.generation)
            .padding(.leading, 8)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.08), ignoresSafeAreaEdges: []) // dark also in light mode, only behind itself
            .overlay(alignment: .bottom) {
                if let ended = shell.ended {
                    HStack(spacing: 10) {
                        Text(ended.map { $0 == 0 ? "The shell ended." : "The shell ended with code \($0)." } ?? "The shell was stopped.")
                            .foregroundStyle(.secondary)
                        Button("Start again") { shell.restart() }.buttonStyle(SolidButtonStyle(prominent: true))
                    }
                    .font(.system(size: 13))
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(12)
                }
            }
            .environment(\.colorScheme, .dark)
    }
}

/// The commands Bloub ran, as one quiet line that opens to show each one.
struct RanCommands: View {
    let commands: [CodeTask.Action]
    @State private var open = false

    static func summary(_ commands: [CodeTask.Action]) -> String {
        var failed = 0, declined = 0
        for command in commands {
            switch command.state {
            case .failed: failed += 1
            case .refused: declined += 1
            default: break
            }
        }
        let notes = [failed > 0 ? "\(failed) failed" : nil, declined > 0 ? "\(declined) not allowed" : nil].compactMap { $0 }
        return "Ran \(commands.count) \(commands.count == 1 ? "command" : "commands")" + (notes.isEmpty ? "" : " (\(notes.joined(separator: ", ")))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    InkIcon("terminal", size: 13)
                    Text(Self.summary(commands))
                    InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Hide the commands" : "Show the commands")
            if open {
                ForEach(commands.indices, id: \.self) { i in
                    let command = commands[i]
                    HStack(spacing: 8) {
                        Text(String(command.words.dropFirst(4))).font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        switch command.state {
                        case .failed(let why): Text(why).font(.system(size: 12)).foregroundStyle(.red).lineLimit(1)
                        case .refused(let why): Text("Not done: \(why)").font(.system(size: 12)).lineLimit(1)
                        default: Text("Ran").font(.system(size: 12))
                        }
                    }
                }
            }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(.secondary)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2) }
    }
}

/// One thing Bloub does: waiting for your OK, done (with Undo), undone, refused or failed.
private struct ActionRow: View {
    let action: CodeTask.Action
    let allow: () -> Void
    let refuse: () -> Void
    let undo: () -> Void
    var open: (() -> Void)? = nil // an .html file he wrote: a click shows it in the browser

    private var isCommand: Bool { action.words.hasPrefix("Run ") }
    private var isDelete: Bool { action.words.hasPrefix("Delete") }
    private var isBrowser: Bool { action.path == "browser" || action.path == "subagent" } // a question card: a page (P4c) or a subagent

    /// A question: the words in full (a cut-off command could hide anything), the buttons on their own row under them.
    private var askBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                InkIcon(icon, size: 17).foregroundStyle(.secondary).frame(width: 18).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    if let note = action.note { Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(.orange) }
                    Text(PageRules.visible(action.words)).font(.system(size: 14.5, design: isBrowser ? .default : .monospaced))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            switch action.state {
            case .asking:
                HStack(spacing: 8) {
                    Spacer()
                    Button("Don't", action: refuse).buttonStyle(SolidButtonStyle()).fixedSize()
                    Button(isDelete ? "Delete" : isCommand ? "Run" : "Allow", action: allow)
                        .buttonStyle(SolidButtonStyle(prominent: true, destructive: isDelete)).fixedSize()
                }
            case .done: Text("Allowed").font(.system(size: 13.5)).foregroundStyle(.secondary)
            case .refused(let why): Text("Not done: \(why)").font(.system(size: 13.5)).foregroundStyle(.secondary)
            default: EmptyView()
            }
        }
        .solidCard(padding: 12)
    }

    var body: some View {
        if isBrowser || action.state == .asking { askBody } else { commandBody }
    }

    private var commandBody: some View {
        HStack(spacing: 10) {
            InkIcon(icon, size: 17).foregroundStyle(.secondary).frame(width: 18)
            if let open {
                Button(action: open) { Text(action.words).font(.system(size: 15, design: .monospaced)).lineLimit(1).truncationMode(.middle) }
                    .buttonStyle(.plain).help("Open in the browser")
            } else {
                Text(action.words).font(.system(size: 15, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            switch action.state {
            case .asking: EmptyView() // asked in `askBody`
            case .done:
                if isCommand { Text("Ran").font(.system(size: 14)).foregroundStyle(.secondary) } // a command can't be undone
                else if action.change != nil { Button("Undo", action: undo).buttonStyle(SolidButtonStyle()).fixedSize() } // a fork has none for old changes
            case .undone:
                Text("Undone").font(.system(size: 14)).foregroundStyle(.secondary)
            case .refused(let why):
                Text("Not done: \(why)").font(.system(size: 14)).foregroundStyle(.secondary)
            case .failed(let why):
                Text(why).font(.system(size: 14)).foregroundStyle(.red).lineLimit(2)
            }
        }
        .solidCard(padding: 10)
    }

    private var icon: String {
        action.path == "subagent" ? "sparkle" : isBrowser ? "web" : isCommand ? "terminal" : isDelete ? "trash" : action.words.hasPrefix("Write") ? "file-plus" : "edit"
    }
}

/// A subagent's line in the session: working with Stop, then how it ended; its report opens under it.
private struct SubagentLine: View {
    let run: CodeTask.SubagentRun
    let stop: () -> Void
    @State private var open = CommandLine.arguments.contains("-stepsOpen") // for pictures

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                InkIcon(run.state == .working ? "clock" : run.state == .finished ? "check" : "close", size: 13)
                    .foregroundStyle(run.state == .working ? bloubTint : run.state == .finished ? Color.green : Color.secondary)
                Button { withAnimation(.spring(duration: 0.3)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(words).lineLimit(1)
                        if !run.report.isEmpty { InkIcon("chevron-right", size: 10).rotationEffect(.degrees(open ? 90 : 0)) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if run.state == .working { Button("Stop", action: stop).buttonStyle(SolidButtonStyle()).fixedSize() }
            }
            if open, !run.report.isEmpty { Text(run.report).font(.system(size: 13.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(.secondary)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 2) }
    }

    private var words: String {
        let cost = run.cost > 0 ? " · " + MessageRow.price(run.cost) : ""
        switch run.state {
        case .working: return "Subagent working: \(run.name)…"
        case .finished: return "Subagent finished: \(run.name)\(cost)"
        case .stopped: return "Subagent stopped: \(run.name)\(cost)"
        case .failed: return "Subagent didn't finish: \(run.name)\(cost)"
        }
    }
}

/// His checklist, like the one Claude shows while it works (Ben, 3 Dec): a tick when done, a turning circle for the
/// step he is on, a dashed circle for what is still to come.
struct PlanCard: View {
    let steps: [CodeTask.PlanStep]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func mark(_ state: CodeTask.PlanStep.State) -> some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(bloubAccent)
                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
            case .working:
                Circle().stroke(Color(nsColor: .labelColor).opacity(0.2), lineWidth: 2)
                Circle().trim(from: 0, to: 0.3).stroke(Color(nsColor: .labelColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(reduceMotion ? 0 : 360))
                    .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: steps)
            case .pending:
                Circle().strokeBorder(Color(nsColor: .secondaryLabelColor), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2.5]))
            }
        }
        .frame(width: 16, height: 16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(spacing: 10) {
                    mark(step.state)
                    Text(step.text).font(.system(size: 15))
                        .foregroundStyle(step.state == .pending ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .strikethrough(false)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(step.text), \(step.state == .done ? "done" : step.state == .working ? "in progress" : "to do")")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .solidCard(padding: 14)
    }
}
