import SwiftUI

/// Our own menus and dialogs, in glass instead of Apple's, and whether Settings fills the window. The window catches
/// right-clicks and asks this which chat or section is under the pointer.
@Observable final class Overlays {
    enum Target: Hashable { case chat(UUID), section(UUID), session(UUID), profile }
    enum Ask: Equatable {
        case renameChat(UUID), renameSection(UUID), newSection(moving: UUID?), deleteChat(UUID), deleteMemory(String?, project: String? = nil) // nil: everything (of yours, or of that project)
        case renameSession(UUID), deleteSession(UUID) // Code mode's sessions
        case addSkill // a GitHub link to a skill
        case deleteAllChats
    }

    var hovered: Target?           // set by the sidebar rows as the pointer moves over them
    var menu: (target: Target, at: CGPoint)?
    var dialog: Ask?
    var text = ""                  // what is typed into a dialog
    var settings: SettingsPage? {  // Settings open in the window on this page; nil = the chats
        didSet { if settings != nil { memory = false; customize = false } }
    }
    var memory = false {           // Memory open in the window, like Settings: its folders on the left, a page on the right
        didSet { if memory { settings = nil; customize = false } }
    }
    var customize = false {        // the Customize page: skills, connectors and plugins
        didSet { if customize { settings = nil; memory = false } }
    }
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
        guard let hovered else { return false }
        open(hovered, at: point)
        return true
    }

    func open(_ target: Target, at point: CGPoint) {
        withAnimation(.spring(duration: 0.25, bounce: 0.2)) { menu = (target, point) }
    }

    func ask(_ what: Ask, text: String = "") {
        self.text = text
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
            menu = nil
            dialog = what
        }
    }

    func close() {
        hovered = nil // the row may be gone; the pointer sets it again when it moves
        withAnimation(.spring(duration: 0.25)) {
            menu = nil
            dialog = nil
        }
    }
}

/// The layer over the whole window that shows the menu or a dialog.
struct OverlayLayer: View {
    let store: ChatStore
    let code: CodeSessions
    @Bindable var overlays: Overlays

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
                        .padding(.leading, 12)
                        .padding(.bottom, 56)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .transition(.scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
                } else if let menu = overlays.menu {
                    let x = min(menu.at.x, geo.size.width - 230)
                    // Near the bottom it opens above the row instead of being pushed up over it.
                    let y = menu.at.y + 220 < geo.size.height ? menu.at.y : menu.at.y - 30 - 220
                    GlassMenu(store: store, code: code, overlays: overlays, target: menu.target)
                        .id(menu.target) // a fresh menu per chat, so "Move to section" starts folded
                        .frame(width: 220)
                        .offset(x: max(8, x), y: max(8, y))
                        .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
                }
                if let ask = overlays.dialog {
                    GlassDialog(store: store, code: code, overlays: overlays, ask: ask)
                        .frame(width: 340)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.modifier(active: Settle(progress: 0, anchor: .center), identity: Settle(progress: 1, anchor: .center)))
                }
            }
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
    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch target {
            case .chat(let id):
                if let chat = store.chat(id) { chatItems(chat) }
            case .section(let id):
                Button("Rename…") { overlays.ask(.renameSection(id), text: store.sections.first { $0.id == id }?.name ?? "") }
                Button("Remove section") { act { store.deleteSection(id) } } // its chats go back to Recent
            case .session(let id):
                if let task = code.all.first(where: { $0.id == id }) { sessionItems(task) }
            case .profile:
                profileItems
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
    }

    @ViewBuilder private func chatItems(_ chat: Chat) -> some View {
        Button(chat.pinned ? "Unpin" : "Pin") { act { store.togglePin(chat.id) } }
        Button(chat.unread ? "Mark as read" : "Mark as unread") { act { store.setUnread(chat.id, !chat.unread) } }
        Button { withAnimation(.spring(duration: 0.25)) { moving.toggle() } } label: {
            HStack {
                Text("Move to section")
                Spacer()
                InkIcon("chevron-right", size: 12).rotationEffect(.degrees(moving ? 90 : 0))
            }
        }
        if moving {
            Group {
                if chat.section != nil {
                    Button("No section") { act { store.move(chat.id, to: nil) } }
                }
                ForEach(store.sections.filter { $0.id != chat.section }) { section in
                    Button(section.name) { act { store.move(chat.id, to: section.id) } }
                }
                Button("New section…") { overlays.ask(.newSection(moving: chat.id)) }
            }
            .padding(.leading, 12)
        }
        Button("Rename…") { overlays.ask(.renameChat(chat.id), text: chat.title) }
        Divider().padding(.vertical, 3)
        Button("Delete…") { overlays.ask(.deleteChat(chat.id)) }
            .buttonStyle(GlassMenuRow(destructive: true))
    }

    /// Code sessions: rename, and delete (not while it is working: it would go on writing to a session that is gone).
    @ViewBuilder private func sessionItems(_ task: CodeTask) -> some View {
        Button("Rename…") { overlays.ask(.renameSession(task.id), text: task.title) }
        Divider().padding(.vertical, 3)
        Button(task.working ? "Delete… (it is working)" : "Delete…") { overlays.ask(.deleteSession(task.id)) }
            .buttonStyle(GlassMenuRow(destructive: true))
            .disabled(task.working)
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
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(SolidButtonStyle(prominent: true, destructive: isDelete))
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

    private var title: String {
        switch ask {
        case .renameChat: "Rename chat"
        case .renameSection: "Rename section"
        case .renameSession: "Rename session"
        case .addSkill: "Add a skill"
        case .deleteAllChats: "Delete all your chats?"
        case .deleteSession: "Delete this session?"
        case .newSection: "New section"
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
        case .newSection: "Create"
        case .addSkill: "Read it"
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
            case .addSkill: if !name.isEmpty { SlashActions.shared.reviewLink(name) }
            case .deleteAllChats: store.deleteAll()
            case .deleteChat(let id): store.delete(id)
            case .renameSession(let id): if let task = code.all.first(where: { $0.id == id }) { code.rename(task, to: name) }
            case .deleteSession(let id): if let task = code.all.first(where: { $0.id == id }) { code.delete(task) }
            case .deleteMemory(let slug?, let project): Overlays.memory(of: project).delete(slug)
            case .deleteMemory(nil, let project): Overlays.memory(of: project).forgetAll()
            }
        }
        overlays.close()
    }
}
