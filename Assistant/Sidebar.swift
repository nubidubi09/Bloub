import SwiftUI

/// Chat or Code, search, new chat or section, then Pinned, your sections and Recent; you at the bottom.
/// Right-click a chat or section for our glass menu (no Apple menus). Drag chats onto a section.
struct Sidebar: View {
    @Bindable var store: ChatStore
    let overlays: Overlays
    @Binding var mode: AppMode
    @State private var query = ""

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
                    overlays.ask(.newSection(moving: nil))
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .help("New section")
                .accessibilityLabel("New section")
            }
            .buttonStyle(SolidButtonStyle())
            .padding(.vertical, 4)
            List {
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
                            Text(section.name)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onHover { hover(.section(section.id), $0) }
                                .dropDestination(for: String.self) { ids, _ in move(ids, to: section.id) }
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
    }

    private func rows(_ chats: [Chat]) -> some View {
        ForEach(chats) { chat in
            let selected = store.selected == chat.id
            Button { store.selected = chat.id } label: {
                HStack(spacing: 8) {
                    Text(chat.title)
                        .lineLimit(1)
                        .fontWeight(selected ? .medium : .regular)
                    Spacer(minLength: 4)
                    if chat.unread { UnreadDot() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground( // our own calm highlight instead of Apple's selection colour
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.primary.opacity(selected ? 0.1 : 0))
                    .padding(.horizontal, 8)
            )
            .accessibilityAddTraits(selected ? .isSelected : [])
            .draggable(chat.id.uuidString)
            .onHover { hover(.chat(chat.id), $0) }
            .accessibilityActions { // the right-click menu, for VoiceOver
                Button(chat.pinned ? "Unpin" : "Pin") { store.togglePin(chat.id) }
                Button(chat.unread ? "Mark as read" : "Mark as unread") { store.setUnread(chat.id, !chat.unread) }
                Button("Rename") { overlays.ask(.renameChat(chat.id), text: chat.title) }
                Button("Delete") { overlays.ask(.deleteChat(chat.id)) }
            }
        }
    }

    private func hover(_ target: Overlays.Target, _ inside: Bool) {
        if inside { overlays.hovered = target } else if overlays.hovered == target { overlays.hovered = nil }
    }

    private func move(_ ids: [String], to section: UUID?) {
        let chats = ids.compactMap(UUID.init(uuidString:))
        withAnimation(.spring(duration: 0.35)) { chats.forEach { store.move($0, to: section) } }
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
