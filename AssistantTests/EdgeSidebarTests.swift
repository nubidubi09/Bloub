import AppKit
import Testing
@testable import Assistant

struct EdgeSidebarTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func onlyTheLeftEdgeAwayFromTheCornersShowsTheHandle() {
        #expect(EdgeSidebar.touches(CGPoint(x: 0, y: 491), screen: screen))
        #expect(EdgeSidebar.touches(CGPoint(x: 0.5, y: 100), screen: screen))
        #expect(!EdgeSidebar.touches(CGPoint(x: 8, y: 491), screen: screen))
        #expect(!EdgeSidebar.touches(CGPoint(x: 0, y: 975), screen: screen)) // the Apple menu
        #expect(!EdgeSidebar.touches(CGPoint(x: 0, y: 5), screen: screen))   // a hot corner
        #expect(!EdgeSidebar.touches(CGPoint(x: -900, y: 491), screen: screen)) // a screen further left
        #expect(!EdgeSidebar.away(CGPoint(x: 40, y: 800), screen: screen))
        #expect(EdgeSidebar.away(CGPoint(x: 61, y: 491), screen: screen))
        #expect(EdgeSidebar.away(CGPoint(x: -5, y: 491), screen: screen))
    }

    @Test func chatsAreGroupedByDayAndTheListIsOnlyAsTallAsNeeded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_014_400) // midday-ish, so "an hour ago" stays today
        func chat(_ hoursAgo: Double) -> Chat {
            var chat = Chat()
            chat.updated = now - hoursAgo * 3600
            return chat
        }
        let days = EdgeSidebar.days([chat(1), chat(2), chat(24), chat(72), chat(96), chat(24 * 400)], now: now, calendar: calendar)
        #expect(days.map(\.chats.count) == [2, 1, 1, 1, 1]) // one group per day
        #expect(days[0].heading.hasPrefix("Today, "))
        #expect(days[1].heading.hasPrefix("Yesterday, "))
        #expect(!days[2].heading.contains(":")) // older days: the date, no time
        #expect(days[4].heading.contains("20")) // another year says which
        // top 48 + search 36 + 2 + (day 26, 2, row 36) + 2 + "Open the app" 28 + bottom 44
        #expect(EdgeSidebar.height(EdgeSidebar.days([chat(1)], now: now, calendar: calendar), screen: 982) == 224)
        #expect(EdgeSidebar.height([], screen: 982) == 196)
        #expect(EdgeSidebar.height(EdgeSidebar.days((0..<20).map { _ in chat(1) }, now: now, calendar: calendar), screen: 982) == 504)
    }

    private func store() -> ChatStore {
        ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "sidebar-\(UUID()).json"),
                  asker: { _, _, _, _ in AsyncThrowingStream { $0.finish() } })
    }

    private func chat(_ question: String, _ answer: String) -> Chat {
        var chat = Chat()
        chat.messages = [Message(role: .user, text: question), Message(role: .assistant, text: answer)]
        return chat
    }

    @Test @MainActor func searchLooksThroughTitlesAndTextOfAllChats() {
        let store = store()
        store.debugAdd(chat("Plan my week", "Monday: slides."))
        for n in 0..<20 { store.debugAdd(chat("Filler \(n)", "Nothing.")) }
        var old = chat("Trip", "Take the early TRAIN.")
        old.updated = .distantPast
        old.archived = true
        store.debugAdd(old)
        let sidebar = EdgeSidebar(store: store, onPick: { _ in }, onOpenApp: {})
        #expect(sidebar.chats(matching: " ").count == 20) // without a search: your latest, no archived
        #expect(sidebar.chats(matching: "train").map(\.title) == ["Trip"]) // older than the latest 20, archived, in the answer
        #expect(sidebar.chats(matching: "week").map(\.title) == ["Plan my week"])
        #expect(sidebar.chats(matching: "zebra").isEmpty)
    }

    @Test @MainActor func aChatBroughtBackIsShownAtOnceAndANewAnswerTypesAgain() {
        let store = store()
        let chat = chat("Plan my week", "Monday: slides.")
        store.debugAdd(chat)
        let model = NotchModel(notch: CGSize(width: 180, height: 32), maxHeight: 390, store: store)
        model.broughtBack = chat.messages.last?.id
        model.chatID = chat.id
        #expect(model.answer == "Monday: slides.")
        #expect(model.answerIsOld)
        model.broughtBack = UUID() // as after a newer answer
        #expect(!model.answerIsOld)
    }
}
