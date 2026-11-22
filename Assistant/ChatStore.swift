import SwiftUI
import os

/// One message in a chat.
nonisolated struct Message: Codable, Identifiable, Equatable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
}

/// A chat: its messages, newest last. Its title is your own name for it, or else the first question.
nonisolated struct Chat: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var messages: [Message] = []
    var created = Date()
    var updated = Date()
    var name: String?     // your own name for it
    var pinned = false
    var unread = false
    var section: UUID?    // the section it was moved into; nil = Recent

    init() {}

    // Chats saved before A2 have none of the newer fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        messages = try c.decode([Message].self, forKey: .messages)
        created = try c.decode(Date.self, forKey: .created)
        updated = try c.decode(Date.self, forKey: .updated)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        unread = try c.decodeIfPresent(Bool.self, forKey: .unread) ?? false
        section = try c.decodeIfPresent(UUID.self, forKey: .section)
    }

    var title: String {
        if let name, !name.isEmpty { return name }
        let first = messages.first { $0.role == .user }?.text ?? "New chat"
        return first.count > 40 ? String(first.prefix(40)) + "…" : first
    }

    /// Search looks at the title and at everything said in the chat.
    func matches(_ query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query) || messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
    }
}

/// A named group of chats in the sidebar, like "School" or "Voronda".
nonisolated struct ChatSection: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var folded = false
}

private nonisolated struct Saved: Codable {
    var chats: [Chat]
    var sections: [ChatSection]
}

/// Every chat, from the notch and the app, saved on this Mac. Both the notch and the app window use this one store.
@Observable final class ChatStore {
    static let answer = "Hey, not linked yet" // until the AI is connected in A4

    private(set) var chats: [Chat] = []
    private(set) var sections: [ChatSection] = []
    private(set) var thinking: Set<UUID> = []
    /// The chat open in the app window; nil = a new, empty chat. Opening a chat marks it read.
    var selected: UUID? {
        didSet { if let selected { setUnread(selected, false) } }
    }
    var appFocused = false              // the app window is in front; answers that arrive otherwise count as unread
    private(set) var freshAnswer: UUID? // the answer that just arrived, so only it appears letter by letter
    private let file: URL
    private let thinkSeconds: Double    // a pretend think until the AI is connected

    /// `file` is where the chats are kept and `thinkSeconds` how long the pretend think takes; tests pass their own.
    init(file: URL = ChatStore.defaultFile, thinkSeconds: Double = 2) {
        self.file = file
        self.thinkSeconds = thinkSeconds
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            chats = saved.chats
            sections = saved.sections
        } else if let older = try? JSONDecoder().decode([Chat].self, from: data) { // the file as A1 wrote it
            chats = older
        }
    }

    nonisolated static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "Assistant/chats.json")
    }

    // What the sidebar shows. Pinned chats show only under Pinned.
    private var saved: [Chat] { chats.filter { !$0.messages.isEmpty }.sorted { $0.updated > $1.updated } }
    var pinned: [Chat] { saved.filter(\.pinned) }
    func chats(in section: UUID?) -> [Chat] { saved.filter { !$0.pinned && $0.section == section } }
    func search(_ query: String) -> [Chat] { saved.filter { $0.matches(query) } }

    var selectedChat: Chat? { chats.first { $0.id == selected } }
    func chat(_ id: UUID?) -> Chat? { chats.first { $0.id == id } }
    func isThinking(_ id: UUID?) -> Bool { id.map(thinking.contains) ?? false }

    /// A new, empty chat. It is only saved once it has a message.
    func newChat() -> UUID {
        let chat = Chat()
        chats.append(chat)
        return chat.id
    }

    /// Adds your question, then the answer after a short think. An answer you are not looking at counts as unread.
    func ask(_ question: String, in id: UUID) {
        append(Message(role: .user, text: question), to: id)
        thinking.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + thinkSeconds) { [weak self] in
            guard let self else { return }
            let answer = Message(role: .assistant, text: Self.answer)
            withAnimation(.spring(duration: 0.5, bounce: 0.2)) {
                self.thinking.remove(id)
                self.append(answer, to: id)
                self.freshAnswer = answer.id
                if !(self.appFocused && self.selected == id) { self.setUnread(id, true) }
            }
        }
    }

    func togglePin(_ id: UUID) { update(id) { $0.pinned.toggle() } }

    func setUnread(_ id: UUID, _ unread: Bool) {
        guard let chat = chat(id), chat.unread != unread else { return }
        update(id) { $0.unread = unread }
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.name = name.isEmpty ? nil : name }
    }

    /// Moving a chat into a section takes it out of Pinned.
    func move(_ id: UUID, to section: UUID?) {
        update(id) {
            $0.section = section
            $0.pinned = false
        }
    }

    func delete(_ id: UUID) {
        chats.removeAll { $0.id == id }
        thinking.remove(id)
        if selected == id { selected = nil }
        save()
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

    func setFolded(_ id: UUID, _ folded: Bool) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[i].folded = folded
        save()
    }

    /// Removes the section; its chats go back to Recent.
    func deleteSection(_ id: UUID) {
        sections.removeAll { $0.id == id }
        for i in chats.indices where chats[i].section == id { chats[i].section = nil }
        save()
    }

    private func append(_ message: Message, to id: UUID) {
        update(id) {
            $0.messages.append(message)
            $0.updated = message.date
        }
    }

    private func update(_ id: UUID, _ change: (inout Chat) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        change(&chats[i])
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Saved(chats: chats.filter { !$0.messages.isEmpty }, sections: sections))
            try data.write(to: file, options: .atomic)
        } catch {
            notchLog.error("saving chats failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
