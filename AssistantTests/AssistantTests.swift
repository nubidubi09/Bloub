import CoreGraphics
import Foundation
import Testing
@testable import Assistant

struct NotchGeometryTests {
    @Test func notchSitsInTheGapAtTheTop() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rect = NotchPanel.notchRect(screen: screen,
                                        leftArea: CGRect(x: 0, y: 950, width: 657, height: 32),
                                        rightArea: CGRect(x: 855, y: 950, width: 657, height: 32),
                                        topInset: 32)
        #expect(rect == CGRect(x: 657, y: 950, width: 198, height: 32))
    }

    @Test func screenWithoutNotchGetsTopCentreArea() {
        let rect = NotchPanel.notchRect(screen: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                        leftArea: nil, rightArea: nil, topInset: 0)
        #expect(rect == CGRect(x: 400, y: 768, width: 200, height: 32))
    }
}

struct BloubMathTests {
    @Test func blinkClosesToTenPercentThenOpens() {
        #expect(BloubEngine.blinkOpenness(sinceBlink: 0) == 1)
        #expect(abs(BloubEngine.blinkOpenness(sinceBlink: 0.4 * 0.19) - 0.1) < 0.0001)
        #expect(BloubEngine.blinkOpenness(sinceBlink: 0.19) == 1)
        #expect(BloubEngine.blinkOpenness(sinceBlink: 5) == 1)
    }

    @Test func gazeNeverLongerThanOne() {
        let far = BloubEngine.gaze(dx: 5000, dy: -3000)
        #expect(hypot(far.x, far.y) <= 1.0001)
        let near = BloubEngine.gaze(dx: 10, dy: 0)
        #expect(near.x > 0 && near.x < 0.3 && near.y == 0)
    }
}

@MainActor struct ChatStoreTests {
    private func tempFile() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "chats-\(UUID().uuidString).json")
    }

    @Test func askSavesTheQuestionAndThinks() {
        let store = ChatStore(file: tempFile())
        let id = store.newChat()
        store.ask("What's the weather?", in: id)
        #expect(store.chat(id)?.messages.map(\.text) == ["What's the weather?"])
        #expect(store.isThinking(id))
    }

    @Test func chatsSurviveARestart() {
        let file = tempFile()
        let store = ChatStore(file: file)
        let id = store.newChat()
        _ = store.newChat() // an empty chat is never saved
        store.ask("Remember me", in: id)
        let reopened = ChatStore(file: file)
        #expect(reopened.chats.count == 1)
        #expect(reopened.chats.first?.messages.first?.text == "Remember me")
    }

    @Test func longQuestionsMakeShortTitles() {
        var chat = Chat()
        chat.messages = [Message(role: .user, text: String(repeating: "a", count: 60))]
        #expect(chat.title.count == 41) // 40 characters and an ellipsis
        #expect(Chat().title == "New chat")
    }
}

@MainActor struct ChatToolsTests {
    private func store(thinkSeconds: Double = 2) -> ChatStore {
        ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "chats-\(UUID().uuidString).json"),
                  thinkSeconds: thinkSeconds)
    }

    @Test func pinnedChatsShowOnlyUnderPinned() {
        let s = store()
        let id = s.newChat()
        s.ask("Pin me", in: id)
        s.togglePin(id)
        #expect(s.pinned.map(\.id) == [id])
        #expect(s.chats(in: nil).isEmpty)
    }

    @Test func sectionsHoldChatsUntilRemoved() {
        let s = store()
        let id = s.newChat()
        s.ask("School stuff", in: id)
        let school = s.addSection("School")
        s.move(id, to: school)
        #expect(s.chats(in: school).map(\.id) == [id])
        s.deleteSection(school)
        #expect(s.sections.isEmpty)
        #expect(s.chats(in: nil).map(\.id) == [id])
    }

    @Test func searchFindsWhatWasSaid() {
        let s = store()
        let id = s.newChat()
        s.ask("Plan my trip to Berlin", in: id)
        s.rename(id, to: "Trip")
        #expect(s.search("berlin").map(\.id) == [id])
        #expect(s.search("trip").map(\.id) == [id])
        #expect(s.search("Hamburg").isEmpty)
    }

    @Test func deletingTheOpenChatClosesIt() {
        let s = store()
        let id = s.newChat()
        s.ask("Delete me", in: id)
        s.selected = id
        s.delete(id)
        #expect(s.chat(id) == nil)
        #expect(s.selected == nil)
    }

    @Test func answersYouAreNotLookingAtAreUnread() async throws {
        let s = store(thinkSeconds: 0.05)
        let id = s.newChat()
        s.appFocused = false // for example, you asked in the notch
        s.ask("Hello", in: id)
        try await Task.sleep(for: .milliseconds(300))
        #expect(s.chat(id)?.unread == true)
        s.selected = id // opening the chat reads it
        #expect(s.chat(id)?.unread == false)
    }

    @Test func filesFromA1StillLoad() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "a1-\(UUID().uuidString).json")
        let old = #"[{"id":"\#(UUID().uuidString)","messages":[{"id":"\#(UUID().uuidString)","role":"user","text":"Old chat","date":0}],"created":0,"updated":0}]"#
        try Data(old.utf8).write(to: file)
        let s = ChatStore(file: file)
        #expect(s.chats.count == 1)
        #expect(s.chats.first?.title == "Old chat")
        #expect(s.chats.first?.pinned == false)
    }
}

@MainActor struct KeychainTests {
    @Test func keysAreSavedReadAndRemoved() {
        let account = "test-\(UUID().uuidString)"
        Keychain.save("sk-test-123", account: account)
        #expect(Keychain.read(account: account) == "sk-test-123")
        Keychain.save("", account: account) // empty removes it
        #expect(Keychain.read(account: account) == nil)
    }
}
