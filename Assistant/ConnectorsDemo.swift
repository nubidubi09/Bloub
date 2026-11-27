#if DEBUG
import Foundation

/// Test mode only, for pictures and for trying the screens by hand: `-connectorDemo` puts made-up connectors in the
/// test store (never your real one); with `-connectorAsk` an answer waits at a tool question.
/// `-autonomyDemo`: what the Activity page and the notch look like after a morning, for pictures.
enum AutopilotDemo {
    static func seed(_ pilot: Autopilot) {
        let event = CalendarEntry(id: "r", title: "Band rehearsal", start: .now + 3 * 86_400, end: .now + 3 * 86_400 + 7200, allDay: false, calendar: "Home", guests: ["Mr. Koch"])
        var talk = ActivityItem(key: "talk", title: "Outline for tomorrow's biology talk", why: "Your talk is tomorrow and you said the outline isn't started.")
        talk.state = .done
        talk.report = "I noticed your **photosynthesis** talk is tomorrow and the outline wasn't started. I wrote a one-page one:\n\n- Light reactions, then the Calvin cycle\n- 5 minutes, with timings\n\nI still need to know which part you want to spend the most time on."
        talk.question = "Which part of your photosynthesis talk should get the most time?"
        talk.steps = ["Read your calendar", "Read Documents/School/biology-notes.md", "Wrote Documents/Bloub/biology-outline.md"]
        talk.changes = [Change(path: "Documents/Bloub/biology-outline.md", kind: .created, copy: nil)]
        talk.cost = 0.041
        var dinner = ActivityItem(key: "dinner", title: "Dinner clashes with rehearsal", why: "Mum moved Grandma's dinner onto your rehearsal.")
        dinner.state = .done
        dinner.report = "I noticed Mum moved Grandma's dinner onto your rehearsal. I prepared a reply and the calendar change. I still need your OK."
        dinner.proposals = [Proposal(kind: .message(to: "+43 660 0000000", text: "I'll come to Grandma's dinner. I'm telling Mr. Koch I'll miss rehearsal.")),
                            Proposal(kind: .deleteEvent(event))]
        dinner.cost = 0.028
        var settings = AutonomySettings()
        (settings.on, settings.messages) = (true, true)
        pilot.debugSeed([dinner, talk], settings: settings)
    }
}

/// A stand-in calendar for test runs: made-up events, and what you "add" stays here.
final class DemoCalendar: CalendarSource {
    var allowed = true
    var added: [EventDraft] = []
    func requestAccess() async -> Bool { allowed }
    var found: [CalendarEntry]? // tests set their own
    func events(from: Date, to: Date) -> [CalendarEntry] {
        found?.filter { $0.end > from && $0.start < to }
            ?? [CalendarEntry(title: "Talk rehearsal", start: from.addingTimeInterval(16 * 3600), end: from.addingTimeInterval(17 * 3600), allDay: false, calendar: "Home")]
    }
    var writable: [CalendarChoice] { [CalendarChoice(id: "home", name: "Home"), CalendarChoice(id: "school", name: "School")] }
    var usual: CalendarChoice? { writable[0] }
    func add(_ drafts: [EventDraft]) throws { added += drafts }
    var deleted: [String] = []
    func delete(_ id: String) throws { deleted.append(id) }
}

enum ConnectorsDemo {
    static func seed(_ store: ConnectorStore) {
        guard isTestRun else { return }
        func tools(_ list: [(String, String, String)]) -> [MCPTool] {
            list.compactMap { MCPTool(["name": $0.0, "title": $0.1, "description": $0.2]) }
        }
        func listed(_ name: String) -> URL { Service.all.first { $0.name == name }!.url }
        var notion = Connector(name: "Notion", kind: .web(listed("Notion")))
        notion.tools = tools([("search", "Search", "Find pages in your workspace"), ("fetch", "Read a page", "Open one page or database"),
                              ("create", "Create pages", "Add new pages"), ("trash", "Move pages to trash", "Delete pages")])
        for (tool, rule) in zip(notion.tools, [ToolRule.allow, .allow, .ask, .block]) {
            notion.choices[tool.name] = Connector.Choice(rule: rule, fingerprint: tool.fingerprint)
        }
        var linear = Connector(name: "Linear", kind: .web(listed("Linear")))
        linear.tools = tools([("list_issues", "List issues", "Find issues and their status")])
        func addCalendar() {
            var mine = Connector(name: "Mac Calendar", kind: .calendar)
            mine.tools = CalendarTools.list
            store.add(mine)
            store.debugListed([mine.id])
        }
        let calendar = CommandLine.arguments.contains("-calendarDemo"), first = CommandLine.arguments.contains("-toolsOpen")
        if calendar && first { addCalendar() } // so "-toolsOpen" shows its tools
        store.add(notion)
        store.add(linear)
        store.add(Connector(name: "notes-server", kind: .local(command: "example-notes-server", arguments: ["--folder", "/Users/you/My Notes"])),
                  environment: ["API_KEY": "demo"])
        store.debugListed([notion.id, linear.id]) // nothing is asked over the network
        if let id = store.all.last?.id, CommandLine.arguments.contains("-connectorsRunning") { store.approve(id) }
        if calendar && !first { addCalendar() } // newest, so Customize shows it among your connections
    }

    /// A made-up plan waiting for its one click, for pictures.
    static func askEvents(_ store: ConnectorStore, chat: UUID) {
        guard let mine = store.all.first(where: { $0.kind == .calendar }) else { return }
        let input = #"{"events":[{"title":"Study: slides","start":"2026-12-01T16:00","end":"2026-12-01T17:00"},{"title":"Study: rehearse","start":"2026-12-02T17:30","end":"2026-12-02T18:15","location":"Library"},{"title":"Study: final run","start":"2026-12-03T16:00","end":"2026-12-03T16:45"}]}"#
        guard let drafts = try? CalendarTools.drafts(Data(input.utf8), in: store.calendar) else { return }
        Task { _ = await store.ask(.init(chat: chat, connector: mine.id, service: mine.name, tool: "Add events", input: "", events: drafts)) }
    }

    static func ask(_ store: ConnectorStore, chat: UUID) {
        guard let notion = store.all.first(where: { $0.name == "Notion" }) else { return }
        let input = #"{"title":"Meeting points, Thu","content":"- Timeline for the slides\n- Who rehearses when\n- Open question: room"}"#
        Task { _ = await store.ask(.init(chat: chat, connector: notion.id, service: notion.name, tool: "Create pages", input: ConnectorStore.shown(Data(input.utf8)))) }
    }
}
#endif
