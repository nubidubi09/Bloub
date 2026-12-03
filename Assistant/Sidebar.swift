import SwiftUI

/// Search, new chat or section, then Pinned, your sections and Recent; you at the bottom.
/// Right-click a chat or section, or click a chat's "…", for our glass menu (no Apple menus).
struct Sidebar: View {
    @Bindable var store: ChatStore
    let overlays: Overlays
    @Binding var mode: AppMode
    @Bindable var preferences: SidebarPreferences
    @State private var query = demoSearch
    @State private var showArchived = CommandLine.arguments.contains("-menuDemo") // for pictures
    @AppStorage("sidebarPinnedFolded") private var pinnedFolded = false
    @AppStorage("sidebarRecentFolded") private var recentFolded = false
    @State private var seeingMore: Set<String> = [] // groups opened past their first chats

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(preferences.ordered([SidebarItemID.chatSearch, SidebarItemID.chatNew],
                                        for: SidebarOrderKey.chatControls), id: \.self) { control in
                if control == SidebarItemID.chatSearch {
                    SearchField(text: $query)
                        .background(WindowProbe()) // lets the self-test check that the title row doesn't cover it
                } else {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                overlays.customize = false
                                mode = .chat
                                store.selected = nil
                            }
                        } label: {
                            Label("New chat", ink: "chat-new")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .keyboardShortcut("n")
                        Button {
                            overlays.ask(.newSection(moving: nil))
                        } label: {
                            InkIcon("folder-plus", size: 19)
                        }
                        .help("New section")
                        .accessibilityLabel("New section")
                    }
                    .buttonStyle(SolidButtonStyle())
                    .padding(.vertical, 4)
                }
            }
            VStack(alignment: .leading, spacing: 2) { // 34 points apart, like Code's rows (Ben)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if overlays.customize { store.selected = nil } // pressed again: back to the home screen
                        overlays.customize.toggle()
                    }
                } label: { Label("Customize", ink: "sliders") }
                    .buttonStyle(GlassMenuRow())
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(overlays.customize ? 0.22 : 0)))
                    .help("Skills, connectors and plugins")
                ActivityRow(overlays: overlays)
                TodoRow(overlays: overlays)
            }
            ScrollView { LazyVStack(alignment: .leading, spacing: 2) { // our own rows, evenly spaced like Claude's sidebar (Ben, 3 Dec)
                if !query.isEmpty {
                    let hits = store.historyHits(query), words = HistoryIndex.words(query)
                    Section(hits.count == 1 ? "1 result" : "\(hits.count) results") {
                        if hits.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
                        ForEach(hits) { hit in
                            HistoryResultRow(hit: hit, words: words, selected: store.selected?.uuidString == hit.id) { HistoryLink.open(hit.source) }
                        }
                    }
                } else {
                    ForEach(orderedGroups) { group in groupContent(group) }
                    if !store.archivedChats.isEmpty {
                        GroupHeader(title: "Archived · \(store.archivedChats.count)", folded: Binding(get: { !showArchived }, set: { showArchived = !$0 }))
                        if showArchived { limited(store.archivedChats, group: "archived", first: 15) }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8) }
            .scrollIndicators(.automatic)
            .foregroundStyle(Color(nsColor: .secondaryLabelColor)) // the group headings, readable in dark mode too
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -12)
            .animation(.easeOut(duration: 0.15), value: store.chats.map(\.id)) // only when chats come, go or move: never while one is being written
            .animation(.easeOut(duration: 0.15), value: store.sections.map(\.id))
            ProfileRow(overlays: overlays)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(SidebarFill()) // solid, apart from the chat side
        #if DEBUG
        .onAppear { if isTestRun, CommandLine.arguments.contains("-hoverChat"), let id = store.chats.dropFirst().first?.id { overlays.hovered = .chat(id) } } // a pointed-at row, for its picture
        #endif
    }

    private var orderedGroups: [SidebarChatGroup] {
        var groups: [SidebarChatGroup] = []
        if !store.pinned.isEmpty { groups.append(.pinned) }
        groups += store.sections.map(SidebarChatGroup.section)
        groups.append(.recent)
        let byID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        return preferences.ordered(groups.map(\.id), for: SidebarOrderKey.chatGroups).compactMap { byID[$0] }
    }

    @ViewBuilder private func groupContent(_ group: SidebarChatGroup) -> some View {
        // Like Claude's sidebar (Ben, 3 Dec): a heading with a chevron for every group; sections show 10 chats, Recents 15, then See more.
        switch group {
        case .pinned:
            GroupHeader(title: "Pinned", folded: $pinnedFolded)
            if !pinnedFolded { limited(store.pinned, group: "pinned", first: 10) }
        case .section(let section):
            let folded = Binding(get: { section.folded }, set: { store.setFolded(section.id, $0) })
            GroupHeader(title: section.name, folded: folded, hover: { hover(.section(section.id), $0) })
            if !section.folded { limited(store.chats(in: section.id), group: section.id.uuidString, first: 10) }
        case .recent:
            GroupHeader(title: "Recents", folded: $recentFolded)
            if !recentFolded { limited(store.chats(in: nil), group: "recent", first: 15) }
        }
    }

    @ViewBuilder private func limited(_ chats: [Chat], group: String, first: Int) -> some View {
        let open = seeingMore.contains(group)
        rows(open ? chats : Array(chats.prefix(first)))
        if chats.count > first {
            SeeMoreRow(hidden: chats.count - first, open: Binding(get: { open }, set: { if $0 { seeingMore.insert(group) } else { seeingMore.remove(group) } }))
        }
    }

    /// Chats keep the store's order: pinned first, then newest first (Ben, 24 Nov: no hand-ordered chats). What is nested
    /// under a chat comes right after it.
    private func rows(_ chats: [Chat]) -> some View {
        ForEach(chats.flatMap { chat in [(chat, false)] + (chat.folded || chat.archived ? [] : store.children(of: chat.id).map { ($0, true) }) }, id: \.0.id) { chat, child in
            ListRow(item: chat, selected: store.selected == chat.id && overlays.page == nil, child: child, hasChildren: !child && !store.children(of: chat.id).isEmpty,
                    overlays: overlays, target: .chat(chat.id),
                    open: { overlays.customize = false; store.selected = chat.id },
                    toggleFold: { store.setChildrenFolded(chat.id, !chat.folded) })
                .accessibilityActions { // the right-click menu, for VoiceOver
                    Button(chat.pinned ? "Unpin" : "Pin") { store.togglePin(chat.id) }
                    Button(chat.unread ? "Mark as read" : "Mark as unread") { store.setUnread(chat.id, !chat.unread) }
                    Button("Fork") { store.fork(chat.id) }
                    Button(chat.archived ? "Restore" : "Archive") { store.archive(chat.id, !chat.archived) }
                    Button("Rename") { overlays.ask(.renameChat(chat.id), text: chat.title) }
                    Button("Delete") { overlays.ask(.deleteChat(chat.id)) }
                }
        }
    }

    private func hover(_ target: Overlays.Target, _ inside: Bool) {
        if inside { overlays.hovered = target } else if overlays.hovered == target { overlays.hovered = nil }
    }
}

private enum SidebarChatGroup: Identifiable {
    case pinned
    case section(ChatSection)
    case recent

    var id: String {
        switch self {
        case .pinned: SidebarItemID.pinned
        case .section(let section): SidebarItemID.section(section.id)
        case .recent: SidebarItemID.recent
        }
    }
}

/// The "…" on a hovered chat: opens the same menu as a right-click, just below it.
struct MoreButton: View {
    let overlays: Overlays
    let target: Overlays.Target
    var visible = true
    @State private var frame = CGRect.zero // in window points, top left, like the right-click
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button { overlays.open(target, at: CGPoint(x: frame.minX, y: frame.maxY + 4)) } label: {
            HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 4, height: 4) } } // real round dots, not commas (Ben, 3 Dec)
                .foregroundStyle(Color(nsColor: .labelColor).opacity(hovering ? 1 : 0.8))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color(nsColor: .labelColor).opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { hovering = $0 }
        .focused($focused)
        .opacity(visible || focused ? 1 : 0) // shows on hover, or when the keyboard lands on it
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .help("More")
        .accessibilityLabel("More")
    }
}

/// A glass search field: finds chats by title and by what was said in them.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search chats"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            InkIcon("search", size: 16)
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused($focused)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: {
                    InkIcon("error", size: 15)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background { // ⌘F jumps here
            Button("Search") { focused = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
        .solidField()
    }
}

/// A small glowing dot: an answer arrived that you haven't seen.
struct UnreadDot: View {
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 7, height: 7)
            .shadow(color: Color(red: 0.5, green: 0.55, blue: 1).opacity(0.7), radius: 4)
            .accessibilityLabel("Unread")
    }
}
