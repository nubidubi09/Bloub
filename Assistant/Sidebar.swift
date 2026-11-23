import SwiftUI

/// Chat or Code, search, new chat or section, then Pinned, your sections and Recent; you at the bottom.
/// Right-click a chat to pin it, mark it unread, move it, rename or delete it. Drag chats onto a section.
struct Sidebar: View {
    @Bindable var store: ChatStore
    @Binding var mode: AppMode
    @State private var query = ""
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: UUID?

    /// What the name box is for.
    private enum Naming {
        case chat(UUID)
        case section(UUID)
        case newSection(moving: UUID?)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlassModeSwitch(mode: $mode)
            SearchField(text: $query)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(duration: 0.4)) {
                        mode = .chat
                        store.selected = nil
                    }
                } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .keyboardShortcut("n")
                Button {
                    startNaming(.newSection(moving: nil), current: "")
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .help("New section")
                .accessibilityLabel("New section")
            }
            .buttonStyle(HaloButtonStyle())
            .padding(.vertical, 4)
            List(selection: $store.selected) {
                if !query.isEmpty {
                    Section("Results") { rows(store.search(query)) }
                } else {
                    if !store.pinned.isEmpty {
                        Section("Pinned") { rows(store.pinned) }
                    }
                    ForEach(store.sections) { section in
                        Section(isExpanded: Binding(get: { !section.folded }, set: { store.setFolded(section.id, !$0) })) {
                            rows(store.chats(in: section.id))
                        } header: {
                            sectionHeader(section)
                        }
                    }
                    Section {
                        rows(store.chats(in: nil))
                    } header: {
                        Text("Recent")
                            .dropDestination(for: String.self) { ids, _ in move(ids, to: nil) }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -12)
            .animation(.spring(duration: 0.35), value: store.chats)
            .animation(.spring(duration: 0.35), value: store.sections)
            ProfileRow()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(Backdrop()) // the same backdrop as the chat side, so the glass has something to bend
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Save", action: saveName)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let id = deleting { withAnimation(.spring(duration: 0.35)) { store.delete(id) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }

    private func rows(_ chats: [Chat]) -> some View {
        ForEach(chats) { chat in
            HStack(spacing: 8) {
                Text(chat.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if chat.unread { UnreadDot() }
            }
            .tag(chat.id)
            .draggable(chat.id.uuidString)
            .contextMenu { menu(for: chat) }
        }
    }

    @ViewBuilder private func menu(for chat: Chat) -> some View {
        Button(chat.pinned ? "Unpin" : "Pin") { store.togglePin(chat.id) }
        Button(chat.unread ? "Mark as Read" : "Mark as Unread") { store.setUnread(chat.id, !chat.unread) }
        Menu("Move to Section") {
            Button("No Section") { store.move(chat.id, to: nil) }
                .disabled(chat.section == nil)
            ForEach(store.sections) { section in
                Button(section.name) { store.move(chat.id, to: section.id) }
                    .disabled(chat.section == section.id)
            }
            Divider()
            Button("New Section…") { startNaming(.newSection(moving: chat.id), current: "") }
        }
        Button("Rename…") { startNaming(.chat(chat.id), current: chat.title) }
        Divider()
        Button("Delete…", role: .destructive) { deleting = chat.id }
    }

    private func sectionHeader(_ section: ChatSection) -> some View {
        Text(section.name)
            .contextMenu {
                Button("Rename…") { startNaming(.section(section.id), current: section.name) }
                Button("Remove Section") { store.deleteSection(section.id) } // its chats go back to Recent
            }
            .dropDestination(for: String.self) { ids, _ in move(ids, to: section.id) }
    }

    private func move(_ ids: [String], to section: UUID?) {
        let chats = ids.compactMap(UUID.init(uuidString:))
        withAnimation(.spring(duration: 0.35)) { chats.forEach { store.move($0, to: section) } }
    }

    private var namingTitle: String {
        switch naming {
        case .chat: "Rename Chat"
        case .section: "Rename Section"
        case .newSection, nil: "New Section"
        }
    }

    private func startNaming(_ what: Naming, current: String) {
        name = current
        naming = what
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch naming {
        case .chat(let id): store.rename(id, to: trimmed)
        case .section(let id): if !trimmed.isEmpty { store.renameSection(id, to: trimmed) }
        case .newSection(let moving):
            guard !trimmed.isEmpty else { break }
            let section = store.addSection(trimmed)
            if let moving { store.move(moving, to: section) }
        case nil: break
        }
        naming = nil
    }
}

/// A glass search field: finds chats by title and by what was said in them.
struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search chats", text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .haloGlass(in: Capsule())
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
