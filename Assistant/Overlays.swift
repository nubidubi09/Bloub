import SwiftUI

/// Our own menus and dialogs, in glass instead of Apple's, and whether Settings fills the window. The window catches
/// right-clicks and asks this which chat or section is under the pointer.
@Observable final class Overlays {
    enum Target: Hashable { case chat(UUID), section(UUID), session(UUID), sessionSection(UUID), profile, todo(UUID) }
    enum Ask: Equatable {
        case renameChat(UUID), renameSection(UUID), newSection(moving: UUID?), deleteChat(UUID), deleteMemory(String?, project: String? = nil) // nil: everything (of yours, or of that project)
        case renameSession(UUID), deleteSession(UUID) // Code mode's sessions
        case newSessionSection(moving: UUID?), renameSessionSection(UUID)
        case addSkill // a GitHub link to a skill
        case deleteAllChats
        case subSession(UUID) // "New sub-session…" under this Code session
        case allowAll(UUID)   // every tool of this connector without asking
        case editTodo(UUID)
    }

    var hovered: Target?           // set by the sidebar rows as the pointer moves over them
    var menu: (target: Target, at: CGPoint)?
    var dialog: Ask?
    var text = ""                  // what is typed into a dialog
    private(set) var closes = 0    // a new number rebuilds the menu layer, so nothing that was closed can stay drawn
    var settings: SettingsPage? {  // Settings open in the window on this page; nil = the chats
        didSet { if settings != nil { memory = false; page = nil } }
    }
    var memory = false {           // Memory open in the window, like Settings: its folders on the left, a page on the right
        didSet { if memory { settings = nil; page = nil } }
    }
    var customizeTab = CustomizeView.Tab.skills // which tab Customize opens on, once
    /// A page in the window's main area, beside your chats or sessions: one at a time.
    enum Page { case customize, activity, todo }
    var page: Page? {
        didSet { if page != nil { settings = nil; memory = false } }
    }
    var customize: Bool {          // the Customize page: skills, connectors and plugins; `false` closes any page
        get { page == .customize }
        set { page = newValue ? .customize : nil }
    }
    var activity: Bool { page == .activity } // what Bloub did on his own
    var memoryQuery = ""           // Memory's search
    var memoryPage: String?        // the page Memory shows (its slug); nil = the first one
    var memoryProject: String?     // H1: the project folder's path whose memory is open; nil = your own memory
    var openSource: (MemorySource) -> Void = { _ in }   // H1: opens the chat or session a fact came from (set by the window)
    var sourceExists: (MemorySource) -> Bool = { _ in false }
    /// Your memory, or a project's (by its folder path).
    static func memory(of project: String?) -> Brain { project.map { Brain.project(root: URL(fileURLWithPath: $0)) } ?? .shared }
    var memoryClosed: Set<String> = [] // folders folded shut in Memory

    /// A right-click at `point` (window points, top left): opens the menu if it was on a chat or section.
    func rightClick(at point: CGPoint) -> Bool {
        guard menu == nil, dialog == nil, let hovered else { return false }
        open(hovered, at: point)
        return true
    }

    func open(_ target: Target, at point: CGPoint) {
        withAnimation(.spring(duration: 0.25, bounce: 0.2)) { menu = (target, point) }
    }

    func ask(_ what: Ask, text: String = "") {
        close() // the menu it came from goes at once
        self.text = text
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) { dialog = what }
    }

    /// A click at `point` while a menu or dialog is open: outside it, the click only closes it and is used up.
    /// `panel` is where the menu or dialog is right now; if that can't be told, the click counts as outside, so you can
    /// always get away from it.
    func clickOutside(at point: CGPoint, panel: CGRect?) -> Bool {
        guard menu != nil || dialog != nil, panel?.contains(point) != true else { return false }
        close()
        return true
    }

    /// You went somewhere else (another window or app): a menu closes; a question stays, with what you typed.
    func closeMenu() { if menu != nil { close() } }

    func close() {
        hovered = nil // the row may be gone; the pointer sets it again when it moves
        var now = Transaction()
        now.disablesAnimations = true // an animated removal could leave the closed menu on screen (Ben, 26 Nov)
        withTransaction(now) {
            menu = nil
            dialog = nil
            closes += 1
        }
    }
}

/// The layer over the whole window that shows the menu or a dialog.
struct OverlayLayer: View {
    let store: ChatStore
    let code: CodeSessions
    @Bindable var overlays: Overlays
    @State private var menuHeight: CGFloat = 320

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if overlays.menu != nil || overlays.dialog != nil {
                    Color.black.opacity(overlays.dialog == nil ? 0.001 : 0.18) // a click outside closes it
                        .ignoresSafeArea()
                        .onTapGesture { overlays.close() }
                        .transition(.opacity)
                }
                if let menu = overlays.menu, menu.target == .profile { // pops up from your profile, bottom left
                    GlassMenu(store: store, code: code, overlays: overlays, target: menu.target)
                        .frame(width: 220)
                        .background(WindowProbe(name: "overlay"))
                        .padding(.leading, 12)
                        .padding(.bottom, 56)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .transition(.asymmetric(insertion: .scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity), removal: .identity))
                } else if let menu = overlays.menu {
                    let x = min(menu.at.x, geo.size.width - 230)
                    // Near the bottom it opens above the row instead of being pushed up over it.
                    let y = menu.at.y + menuHeight < geo.size.height - 8 ? menu.at.y : min(menu.at.y - 30 - menuHeight, geo.size.height - menuHeight - 8)
                    GlassMenu(store: store, code: code, overlays: overlays, target: menu.target)
                        .id(menu.target) // a fresh menu per chat, so "Move to section" starts folded
                        .frame(width: 220)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }
                        .background(WindowProbe(name: "overlay"))
                        .offset(x: max(8, x), y: max(8, y))
                        .transition(.asymmetric(insertion: .scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity),
                                                removal: .identity)) // gone at once: a fading menu stayed, unseen, and took your clicks
                }
                if let ask = overlays.dialog {
                    GlassDialog(store: store, code: code, overlays: overlays, ask: ask)
                        .frame(width: { if case .subSession = ask { 440 } else { 340 } }())
                        .background(WindowProbe(name: "overlay"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.asymmetric(insertion: .modifier(active: Settle(progress: 0, anchor: .center), identity: Settle(progress: 1, anchor: .center)),
                                                removal: .identity)) // like the menu: nothing may stay behind and take clicks
                }
            }
            .id(overlays.closes)
        }
        .ignoresSafeArea()
    }
}

/// The right-click menu for a chat or a section.
struct GlassMenu: View {
    let store: ChatStore
    let code: CodeSessions
    let overlays: Overlays
    let target: Overlays.Target
    @State private var moving = false
    @State private var nesting = false
    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch target {
            case .chat, .session:
                if let item { itemMenu(item) }
            case .sessionSection(let id):
                Button("Rename…") { overlays.ask(.renameSessionSection(id), text: code.sections.first { $0.id == id }?.name ?? "") }
                Button("Remove section") { act { code.deleteSection(id) } } // its sessions go back to the list
            case .section(let id):
                Button("Rename…") { overlays.ask(.renameSection(id), text: store.sections.first { $0.id == id }?.name ?? "") }
                Button("Remove section") { act { store.deleteSection(id) } } // its chats go back to Recent
            case .profile:
                profileItems
            case .todo(let id):
                Button("Edit…") { overlays.ask(.editTodo(id), text: TodoStore.shared.items.first { $0.id == id }?.text ?? "") }
                Button("Not a to-do") { act { TodoStore.shared.dismiss(id) } }
                Divider().padding(.vertical, 3)
                Button("Delete") { act { TodoStore.shared.delete(id) } }.buttonStyle(GlassMenuRow(destructive: true))
            }
        }
        .buttonStyle(GlassMenuRow())
        .padding(6)
        .glassCard()
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onExitCommand { overlays.close() }
        .onKeyPress { press in // the letters next to the items
            guard press.modifiers.isEmpty, let letter = press.characters.lowercased().first else { return .ignored }
            return choose(letter) ? .handled : .ignored
        }
    }

    /// A chat or a session, as the menu sees it: the same menu for both (mockup approved 25 Nov).
    private struct ItemActions {
        let item: any Listed
        let sections: [ChatSection]
        let parents: [any Listed]
        let busy: Bool // a working session can't be forked or deleted
        let pin, unread, rename, fork, archive, delete, newSection: () -> Void
        var sub: (() -> Void)? = nil // a Code session that isn't a sub-session itself
        let move, nest: (UUID?) -> Void
    }

    private var item: ItemActions? {
        switch target {
        case .chat(let id):
            guard let chat = store.chat(id) else { return nil }
            return ItemActions(item: chat, sections: store.sections, parents: store.nestingParents(for: id), busy: false,
                               pin: { store.togglePin(id) }, unread: { store.setUnread(id, !chat.unread) },
                               rename: { overlays.ask(.renameChat(id), text: chat.title) }, fork: { store.fork(id) },
                               archive: { store.archive(id, !chat.archived) }, delete: { overlays.ask(.deleteChat(id)) },
                               newSection: { overlays.ask(.newSection(moving: id)) },
                               move: { store.move(id, to: $0) }, nest: { store.nest(id, under: $0) })
        case .session(let id):
            guard let task = code.all.first(where: { $0.id == id }) else { return nil }
            return ItemActions(item: task, sections: code.sections, parents: code.nestingParents(for: id), busy: task.working,
                               pin: { code.togglePin(task) }, unread: { code.setUnread(task, !task.unread) },
                               rename: { overlays.ask(.renameSession(id), text: task.title) }, fork: { code.fork(task) },
                               archive: { code.archive(task, !task.archived) }, delete: { overlays.ask(.deleteSession(id)) },
                               newSection: { overlays.ask(.newSessionSection(moving: id)) },
                               sub: task.origin == nil ? { overlays.ask(.subSession(id)) } : nil,
                               move: { code.move(task, to: $0) }, nest: { code.nest(task, under: $0) })
        default:
            return nil
        }
    }

    /// What a letter does; the items call this too. An archived one only comes back, is renamed or deleted.
    @discardableResult private func choose(_ letter: Character) -> Bool {
        guard let a = item else { return false }
        switch letter {
        case "p" where !a.item.archived: act(a.pin)
        case "u" where !a.item.archived: act(a.unread)
        case "r": a.rename()
        case "f" where !a.item.archived && !a.busy: act(a.fork)
        case "s" where !a.item.archived && a.sub != nil: a.sub?()
        case "a": act(a.archive)
        case "d" where !a.busy: a.delete()
        default: return false
        }
        return true
    }

    @ViewBuilder private func itemMenu(_ a: ItemActions) -> some View {
        if !a.item.archived {
            entry(a.item.pinned ? "Unpin" : "Pin", "p")
            entry(a.item.unread ? "Mark as read" : "Mark as unread", "u")
        }
        entry("Rename…", "r")
        if !a.item.archived {
            entry("Fork", "f").disabled(a.busy)
            if a.sub != nil { entry("New sub-session…", "s") }
            Divider().padding(.vertical, 3)
            opener("Move to section", open: moving) { moving.toggle(); nesting = false }
            if moving {
                Group {
                    if a.item.section != nil { Button("No section") { act { a.move(nil) } } }
                    ForEach(a.sections.filter { $0.id != a.item.section }) { section in
                        Button(section.name) { act { a.move(section.id) } }
                    }
                    Button("New section…") { a.newSection() }
                }
                .padding(.leading, 12)
            }
            opener("Nest under", open: nesting) { nesting.toggle(); moving = false }
            if nesting {
                Group {
                    if a.item.parent != nil { Button("On its own") { act { a.nest(nil) } } }
                    ForEach(a.parents.prefix(8), id: \.id) { parent in
                        Button { act { a.nest(parent.id) } } label: { Text(parent.title).lineLimit(1) }
                    }
                    if a.parents.isEmpty && a.item.parent == nil { Text("Nothing to put it under").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 10) }
                }
                .padding(.leading, 12)
            }
        }
        Divider().padding(.vertical, 3)
        entry(a.item.archived ? "Restore" : "Archive", "a")
        entry(a.busy ? "Delete… (it is working)" : "Delete…", "d")
            .buttonStyle(GlassMenuRow(destructive: true))
            .disabled(a.busy)
    }

    private func entry(_ title: String, _ letter: Character) -> some View {
        Button { choose(letter) } label: {
            HStack {
                Text(title)
                Spacer()
                Text(String(letter).uppercased()).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
    }

    private func opener(_ title: String, open: Bool, toggle: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(duration: 0.25)) { toggle() } } label: {
            HStack {
                Text(title)
                Spacer()
                InkIcon("chevron-right", size: 12).rotationEffect(.degrees(open ? 90 : 0))
            }
        }
    }

    @ViewBuilder private var profileItems: some View {
        Button { act { overlays.memory = true } } label: {
            Label("Memory", ink: "memory")
        }
        Button { act { overlays.settings = .profile } } label: {
            HStack {
                Label("Settings", ink: "settings")
                Spacer()
                Text("⌘,").foregroundStyle(.secondary)
            }
        }
        Group { // not linked yet
            Button {} label: { Label("Usage", ink: "usage") }
            Button {} label: { Label("Help", ink: "help") }
        }
        .disabled(true)
        Divider().padding(.vertical, 3)
        Button {
            openURL(URL(string: "https://platform.claude.com/settings/keys")!)
            overlays.close()
        } label: {
            HStack {
                Label("Get a Claude key", ink: "key")
                Spacer()
                InkIcon("external", size: 14).foregroundStyle(.secondary)
            }
        }
    }

    private func act(_ change: () -> Void) {
        withAnimation(.spring(duration: 0.35)) { change() }
        overlays.close()
    }
}

/// Rename, new section, or the warning before deleting.
struct GlassDialog: View {
    let store: ChatStore
    let code: CodeSessions
    @Bindable var overlays: Overlays
    let ask: Overlays.Ask
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 17, weight: .semibold))
            if isDelete {
                Text(isSessionDelete ? "This removes the session and its undo history. The files in your folder stay as they are."
                                     : "This can't be undone.")
                    .font(.system(size: 15)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if case .subSession(let id) = ask {
                SubSessionForm(draft: Binding(get: { code.subDraft(id) }, set: { code.subDrafts[id] = $0 }),
                               firstFolder: code.all.first { $0.id == id }?.workspace.root.path ?? "")
                Text("You write it: nothing is sent until Start.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else if case .allowAll(let id) = ask {
                let connector = ConnectorStore.shared.connector(id)
                Text(connector?.kind == .calendar ? "Bloub could then read your events without asking you. Adding events still shows them to you first." :
                     "Bloub could then read, change and delete things in \(connector?.name ?? "it") without asking you."
                     + (connector?.service?.movesMoney == true ? " That includes payments and anything else that moves money." : ""))
                    .font(.system(size: 15)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if case .addSkill = ask {
                GlassField(title: "github.com/owner/repo/…", text: $overlays.text)
                    .focused($typing)
                    .onSubmit(confirm)
                Text("Paste the link to a skill folder. Public repositories need no login. Bloub reads it and shows you everything before anything is saved.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                GlassField(title: "Name", text: $overlays.text)
                    .focused($typing)
                    .onSubmit(confirm)
            }
            HStack {
                Spacer()
                Button("Cancel") { overlays.close() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(SolidButtonStyle())
                Button(confirmTitle, action: confirm)
                    .keyboardShortcut(isForm || isAllowAll ? nil : .defaultAction) // Return must not start a long brief or allow all
                    .buttonStyle(SolidButtonStyle(prominent: true, destructive: isDelete))
                    .disabled(emptyBrief)
            }
        }
        .padding(20)
        .glassCard()
        .onAppear { typing = true }
        .onExitCommand { overlays.close() }
    }

    private var isDelete: Bool {
        switch ask {
        case .deleteChat, .deleteMemory, .deleteSession, .deleteAllChats: true
        default: false
        }
    }

    private var isSessionDelete: Bool { if case .deleteSession = ask { true } else { false } }
    private var isForm: Bool { if case .subSession = ask { true } else { false } }
    private var isAllowAll: Bool { if case .allowAll = ask { true } else { false } }
    private var emptyBrief: Bool {
        guard case .subSession(let id) = ask else { return false }
        return code.subDraft(id).brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var title: String {
        switch ask {
        case .renameChat: "Rename chat"
        case .renameSection: "Rename section"
        case .subSession(let id): "New sub-session of \u{201C}\(code.all.first { $0.id == id }?.title ?? "")\u{201D}"
        case .renameSession: "Rename session"
        case .editTodo: "Edit to-do"
        case .addSkill: "Add a skill"
        case .allowAll(let id): "Allow all \(ConnectorStore.shared.connector(id)?.tools.count ?? 0) \(ConnectorStore.shared.connector(id)?.name ?? "") tools?"
        case .deleteAllChats: "Delete all your chats?"
        case .deleteSession: "Delete this session?"
        case .newSection, .newSessionSection: "New section"
        case .renameSessionSection: "Rename section"
        case .deleteChat: "Delete this chat?"
        case .deleteMemory(let slug?, let project): "Delete \u{201C}\(Overlays.memory(of: project).page(slug)?.title ?? slug)\u{201D} from Bloub's memory?"
        case .deleteMemory(nil, let project): project == nil ? "Forget everything Bloub knows about you?" : "Forget everything Bloub knows about this project?"
        }
    }

    private var confirmTitle: String {
        switch ask {
        case .deleteChat, .deleteMemory(_?, _), .deleteSession: "Delete"
        case .deleteAllChats: "Delete all"
        case .deleteMemory(nil, _): "Forget everything"
        case .newSection, .newSessionSection: "Create"
        case .addSkill: "Read it"
        case .subSession: "Start"
        case .allowAll: "Allow all"
        default: "Save"
        }
    }

    private func confirm() {
        guard overlays.dialog == ask else { return } // Return can arrive twice: as submit and as the default button
        let name = overlays.text.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(.spring(duration: 0.35)) {
            switch ask {
            case .renameChat(let id): store.rename(id, to: name)
            case .renameSection(let id): if !name.isEmpty { store.renameSection(id, to: name) }
            case .newSection(let moving):
                guard !name.isEmpty else { return }
                let section = store.addSection(name)
                if let moving { store.move(moving, to: section) }
            case .newSessionSection(let moving):
                guard !name.isEmpty else { return }
                let section = code.addSection(name)
                if let moving, let task = code.all.first(where: { $0.id == moving }) { code.move(task, to: section) }
            case .renameSessionSection(let id): if !name.isEmpty { code.renameSection(id, to: name) }
            case .addSkill: if !name.isEmpty { SlashActions.shared.reviewLink(name) }
            case .deleteAllChats: store.deleteAll()
            case .deleteChat(let id): store.delete(id)
            case .renameSession(let id): if let task = code.all.first(where: { $0.id == id }) { code.rename(task, to: name) }
            case .deleteSession(let id): if let task = code.all.first(where: { $0.id == id }) { code.delete(task) }
            case .subSession(let id): code.startDrafted(id)
            case .allowAll(let id): ConnectorStore.shared.setAll(.allow, in: id)
            case .editTodo(let id): TodoStore.shared.edit(id, to: name)
            case .deleteMemory(let slug?, let project): Overlays.memory(of: project).delete(slug)
            case .deleteMemory(nil, let project): Overlays.memory(of: project).forgetAll()
            }
        }
        overlays.close()
    }
}
