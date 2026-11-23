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
        let store = ChatStore(file: tempFile(), asker: fakeClaude(["Hi"]))
        let id = store.newChat()
        store.ask("What's the weather?", in: id)
        #expect(store.chat(id)?.messages.map(\.text) == ["What's the weather?"])
        #expect(store.isThinking(id))
    }

    @Test func chatsSurviveARestart() {
        let file = tempFile()
        let store = ChatStore(file: file, asker: fakeClaude(["Hi"]))
        let id = store.newChat()
        _ = store.newChat() // an empty chat is never saved
        store.ask("Remember me", in: id)
        let reopened = ChatStore(file: file, asker: fakeClaude(["Hi"]))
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
    private func store() -> ChatStore {
        ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "chats-\(UUID().uuidString).json"),
                  asker: fakeClaude(["Hi"]))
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
        let s = store()
        let id = s.newChat()
        s.appFocused = false // for example, you asked in the notch
        s.ask("Hello", in: id)
        await finished(s, id)
        #expect(s.chat(id)?.unread == true)
        s.selected = id // opening the chat reads it
        #expect(s.chat(id)?.unread == false)
    }

    @Test func filesFromA1StillLoad() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "a1-\(UUID().uuidString).json")
        let old = #"[{"id":"\#(UUID().uuidString)","messages":[{"id":"\#(UUID().uuidString)","role":"user","text":"Old chat","date":0}],"created":0,"updated":0}]"#
        try Data(old.utf8).write(to: file)
        let s = ChatStore(file: file, asker: fakeClaude(["Hi"]))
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

/// Stands in for Claude in tests: sends these pieces of text, then token counts. No key, no cost.
@MainActor func fakeClaude(_ pieces: [String], declined: String? = nil) -> ChatStore.Asker {
    { _, _, _, _ in
        AsyncThrowingStream { go in
            go.yield(.usage(input: 1000, output: 0))
            for piece in pieces { go.yield(.text(piece)) }
            if let declined { go.yield(.declined(declined)) }
            go.yield(.usage(input: -1, output: 500))
            go.finish()
        }
    }
}

@MainActor struct ClaudeTests {
    private func store(_ asker: @escaping ChatStore.Asker) -> ChatStore {
        ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "c-\(UUID().uuidString).json"), asker: asker)
    }

    @Test func answersStreamInAndCostIsCounted() async throws {
        let s = store(fakeClaude(["Hello", " there"]))
        let id = s.newChat()
        s.ask("Hi", in: id)
        await finished(s, id)
        let answer = try #require(s.chat(id)?.messages.last)
        #expect(answer.text == "Hello there")
        #expect(!s.isThinking(id))
        // Opus 5.5 (the default): 1000 in at $4 and 500 out at $20 per million = $0.014
        #expect(abs((answer.cost ?? 0) - (1000 * 4 + 500 * 20) / 1_000_000) < 1e-9 || SettingsStore.shared.model != .opus)
        #expect(s.contextUsed(id) == 1500.0 / 1_000_000)
    }

    @Test func aRefusalReplacesWhatCameBefore() async throws {
        let s = store(fakeClaude(["Half an answ"], declined: "Claude can't help with that."))
        let id = s.newChat()
        s.ask("Something", in: id)
        await finished(s, id)
        let messages = try #require(s.chat(id)?.messages)
        #expect(messages.map(\.text) == ["Something", "Claude can't help with that."])
        #expect(messages.last?.notice == true)
    }

    @Test func errorsBecomeAPlainMessage() async throws {
        let s = store { _, _, _, _ in AsyncThrowingStream { $0.finish(throwing: Claude.Failure.noKey) } }
        let id = s.newChat()
        s.ask("Hi", in: id)
        await finished(s, id)
        #expect(s.chat(id)?.messages.last?.text == Claude.Failure.noKey.message)
    }

    @Test func streamEventsAreReadRight() throws {
        func parse(_ json: String) throws -> [Claude.Event] { try Claude.parse(data: Data(json.utf8)) }
        #expect(try parse(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#) == [.text("Hi")])
        #expect(try parse(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#) == [])
        #expect(try parse(#"{"type":"message_start","message":{"usage":{"input_tokens":25,"output_tokens":1}}}"#) == [.usage(input: 25, output: 1)])
        #expect(try parse(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":15}}"#) == [.usage(input: -1, output: 15)])
        #expect(try parse(#"{"type":"ping"}"#) == [])
        #expect(throws: Claude.Failure.busy) { try parse(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#) }
        #expect(Claude.failure(status: 401, body: Data()) == .badKey)
    }
}

@MainActor final class Flag { var stopped = false }

@MainActor struct StopTests {
    @Test func deletingAChatStopsItsAnswer() async {
        let flag = Flag()
        let s = ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "s-\(UUID().uuidString).json")) { _, _, _, _ in
            AsyncThrowingStream { go in // an answer that never ends by itself
                go.yield(.text("Still talk"))
                go.onTermination = { _ in Task { @MainActor in flag.stopped = true } }
            }
        }
        let id = s.newChat()
        s.ask("Hi", in: id)
        for _ in 0..<50 where s.chat(id)?.messages.count != 2 { try? await Task.sleep(for: .milliseconds(20)) }
        s.delete(id)
        for _ in 0..<50 where !flag.stopped { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(flag.stopped)
        #expect(s.chat(id) == nil)
    }
}

/// Waits until the answer in chat `id` is completely done (its cost is set at the very end), at most 2 seconds.
@MainActor func finished(_ store: ChatStore, _ id: UUID) async {
    for _ in 0..<100 {
        if store.chat(id)?.messages.last?.cost != nil { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
}
