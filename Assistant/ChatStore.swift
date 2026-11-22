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

/// A chat: its messages, newest last. The title is the first question.
nonisolated struct Chat: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var messages: [Message] = []
    var created = Date()
    var updated = Date()

    var title: String {
        let first = messages.first { $0.role == .user }?.text ?? "New chat"
        return first.count > 40 ? String(first.prefix(40)) + "…" : first
    }
}

/// Every chat, from the notch and the app, saved on this Mac. Both the notch and the app window use this one store.
@Observable final class ChatStore {
    static let answer = "Hey, not linked yet" // until the AI is connected in A4
    static let thinkSeconds = 2.0            // a pretend think until then

    private(set) var chats: [Chat] = []
    private(set) var thinking: Set<UUID> = []
    var selected: UUID?               // the chat open in the app window; nil = a new, empty chat
    private(set) var freshAnswer: UUID? // the answer that just arrived, so only it appears letter by letter
    private let file: URL

    /// `file` is where the chats are kept; tests pass their own.
    init(file: URL = ChatStore.defaultFile) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Chat].self, from: data) {
            chats = saved
        }
    }

    nonisolated static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "Assistant/chats.json")
    }

    var recent: [Chat] { chats.sorted { $0.updated > $1.updated } }
    var selectedChat: Chat? { chats.first { $0.id == selected } }
    func chat(_ id: UUID?) -> Chat? { chats.first { $0.id == id } }
    func isThinking(_ id: UUID?) -> Bool { id.map(thinking.contains) ?? false }

    /// A new, empty chat. It is only saved once it has a message.
    func newChat() -> UUID {
        let chat = Chat()
        chats.append(chat)
        return chat.id
    }

    /// Adds your question, then the answer after a short think.
    func ask(_ question: String, in id: UUID) {
        append(Message(role: .user, text: question), to: id)
        thinking.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.thinkSeconds) { [weak self] in
            guard let self else { return }
            let answer = Message(role: .assistant, text: Self.answer)
            withAnimation(.spring(duration: 0.5, bounce: 0.2)) {
                self.thinking.remove(id)
                self.append(answer, to: id)
                self.freshAnswer = answer.id
            }
        }
    }

    private func append(_ message: Message, to id: UUID) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[i].messages.append(message)
        chats[i].updated = message.date
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(chats.filter { !$0.messages.isEmpty }).write(to: file, options: .atomic)
        } catch {
            notchLog.error("saving chats failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
