import EventKit
import Foundation

/// Your Mac's calendar as a connector (autonomy step 1, mockup approved 27 Nov): Bloub reads all your calendars and
/// prepares new events, and one click of yours adds them. Nothing here sends invitations.

/// An event as Bloub reads it.
nonisolated struct CalendarEntry: Codable, Equatable, Sendable {
    var id = ""
    var title: String, start: Date, end: Date, allDay: Bool
    var calendar: String
    var place = "", notes = "", guests: [String] = []
}

/// A calendar a new event can go into.
nonisolated struct CalendarChoice: Codable, Equatable, Sendable { var id: String, name: String }

/// A new event waiting for your approval: exactly what will be added.
nonisolated struct EventDraft: Codable, Equatable, Sendable {
    var title: String, start: Date, end: Date, allDay: Bool
    var calendar: CalendarChoice
    var place = "", notes = ""
}

/// Where the events are. Test runs use a stand-in and never see yours.
protocol CalendarSource: AnyObject {
    var allowed: Bool { get }
    func requestAccess() async -> Bool
    func events(from: Date, to: Date) -> [CalendarEntry]
    var writable: [CalendarChoice] { get }
    var usual: CalendarChoice? { get }       // where your new events normally go
    func add(_ drafts: [EventDraft]) throws  // all of them, or none
    func delete(_ id: String) throws         // one event, after your click
}

final class MacCalendar: CalendarSource {
    private let store = EKEventStore()

    var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// macOS shows its own box the first time.
    func requestAccess() async -> Bool {
        let yes = (try? await store.requestFullAccessToEvents()) ?? false
        if yes { store.reset() } // what it read before your yes was empty
        return yes
    }

    func events(from: Date, to: Date) -> [CalendarEntry] {
        guard allowed else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarEntry(id: event.eventIdentifier ?? "", title: event.title ?? "", start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                              calendar: event.calendar?.title ?? "", place: event.location ?? "", notes: event.notes ?? "",
                              guests: (event.attendees ?? []).compactMap(\.name))
            }
    }

    private var changeable: [EKCalendar] { store.calendars(for: .event).filter(\.allowsContentModifications) }

    /// Two accounts often both have a "Calendar": then the account's name says which.
    private func choice(_ calendar: EKCalendar) -> CalendarChoice {
        let twice = changeable.filter { $0.title == calendar.title }.count > 1
        return CalendarChoice(id: calendar.calendarIdentifier, name: twice ? "\(calendar.title) (\(calendar.source?.title ?? "?"))" : calendar.title)
    }

    var writable: [CalendarChoice] { changeable.map(choice) }
    var usual: CalendarChoice? { store.defaultCalendarForNewEvents.map(choice) }

    func delete(_ id: String) throws {
        guard let event = store.event(withIdentifier: id), event.calendar.allowsContentModifications else {
            throw MCPError.failed("That event is gone, or its calendar can't be changed.")
        }
        try store.remove(event, span: .thisEvent, commit: true)
    }

    func add(_ drafts: [EventDraft]) throws {
        do {
            for draft in drafts {
                guard let calendar = changeable.first(where: { $0.calendarIdentifier == draft.calendar.id }) else {
                    throw MCPError.failed("The calendar “\(draft.calendar.name)” can't be changed.")
                }
                let event = EKEvent(eventStore: store)
                (event.title, event.startDate, event.endDate, event.isAllDay, event.calendar) = (draft.title, draft.start, draft.end, draft.allDay, calendar)
                if !draft.place.isEmpty { event.location = draft.place }
                if !draft.notes.isEmpty { event.notes = draft.notes }
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
        } catch {
            store.reset() // none of them
            throw error
        }
    }
}

/// The two calendar tools as the model sees them, and what their words mean.
enum CalendarTools {
    nonisolated static let read = "read_events", add = "add_events"
    static let most = 20 // new events in one go

    static let list: [MCPTool] = [
        MCPTool(["name": read, "title": "Read events",
                 "description": "Titles, times, places, notes and guests of any calendar. Give the first and last day or time; "
                    + "without them: today and the six days after.",
                 "inputSchema": ["type": "object", "properties": [
                    "from": ["type": "string", "description": "2026-12-01 or 2026-12-01T16:00 (the user's time)"],
                    "to": ["type": "string", "description": "the same; a day counts to its end"]]]]),
        MCPTool(["name": add, "title": "Add events",
                 "description": "Prepare one or more new events (at most \(most)). The user sees them all and adds them with one click. "
                    + "Never sends invitations; can't change or delete events. Put all events of one plan into one call.",
                 "inputSchema": ["type": "object", "required": ["events"], "properties": ["events": ["type": "array", "items": [
                    "type": "object", "required": ["title", "start"], "properties": [
                        "title": ["type": "string"],
                        "start": ["type": "string", "description": "2026-12-01T16:00 (the user's time), or 2026-12-01 for a whole day"],
                        "end": ["type": "string", "description": "the same kind as start; without it one hour, or that one day"],
                        "calendar": ["type": "string", "description": "a calendar's name; without it the usual one"],
                        "location": ["type": "string"], "notes": ["type": "string"]]]]]]]),
    ].compactMap { $0 }

    /// What Settings says under each tool (the longer text above is for the model).
    static func short(_ tool: String) -> String {
        tool == add ? "Always shows you the events first" : "Titles, times, places, notes and guests of any calendar"
    }

    /// Said with the tools, so "next week" means something. Not part of a tool's own words: your "Allow" would end daily.
    static func today(_ now: Date = .now) -> String {
        " Today is \(text(now, "EEEE yyyy-MM-dd")), time zone \(TimeZone.current.identifier)."
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }
    private static func text(_ date: Date, _ format: String) -> String { formatter(format).string(from: date) }

    /// "2026-12-01T16:00" (your time), the same with seconds or a time zone, or "2026-12-01" for a whole day.
    static func date(_ value: Any?) -> (date: Date, allDay: Bool)? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.count == 10 { return formatter("yyyy-MM-dd").date(from: text).map { ($0, true) } }
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            if let date = formatter(format).date(from: text) { return (date, false) }
        }
        return nil
    }

    /// What "Read events" answers: one line an event.
    static func events(_ input: Data, from source: any CalendarSource, now: Date = .now, ids: Bool = false) throws -> String {
        let asked = MCP.object(input) ?? [:], calendar = Calendar.current
        if asked["from"] != nil, date(asked["from"]) == nil { throw MCPError.failed("Write “from” as 2026-12-01 or 2026-12-01T16:00.") }
        if asked["to"] != nil, date(asked["to"]) == nil { throw MCPError.failed("Write “to” as 2026-12-01 or 2026-12-01T16:00.") }
        let from = date(asked["from"])?.date ?? calendar.startOfDay(for: now)
        let wanted = date(asked["to"]).map { $0.allDay ? calendar.date(byAdding: .day, value: 1, to: $0.date)! : $0.date }
            ?? calendar.date(byAdding: .day, value: 7, to: from)!
        guard wanted > from else { throw MCPError.failed("“to” must come after “from”.") }
        let to = min(wanted, calendar.date(byAdding: .day, value: 92, to: from)!)
        let found = source.events(from: from, to: to)
        let lines = found.prefix(100).map { line($0, ids: ids) }
        return "Events from \(text(from, "yyyy-MM-dd HH:mm")) to \(text(to, "yyyy-MM-dd HH:mm")) (\(TimeZone.current.identifier)):\n"
            + (lines.isEmpty ? "none" : lines.joined(separator: "\n"))
            + (found.count > 100 ? "\n… and \(found.count - 100) more: ask for a shorter time." : "")
            + (wanted > to ? "\nOnly 92 days are read at a time." : "")
    }

    /// "Tue 2026-12-01 10:00–11:00 | Title | calendar: Home | …"
    static func line(_ event: CalendarEntry, ids: Bool) -> String {
        let calendar = Calendar.current
        func plain(_ words: String, _ limit: Int) -> String { String(words.replacingOccurrences(of: "\n", with: " ").prefix(limit)) }
        let when = event.allDay ? "\(text(event.start, "EEE yyyy-MM-dd"))\(calendar.isDate(event.start, inSameDayAs: event.end) ? "" : " to \(text(event.end, "EEE yyyy-MM-dd"))") all day"
            : "\(text(event.start, "EEE yyyy-MM-dd HH:mm"))–\(text(event.end, calendar.isDate(event.start, inSameDayAs: event.end) ? "HH:mm" : "EEE yyyy-MM-dd HH:mm"))"
        return [when, plain(event.title, 200), "calendar: \(event.calendar)",
                event.place.isEmpty ? nil : "place: \(plain(event.place, 200))",
                event.guests.isEmpty ? nil : "guests: \(plain(event.guests.joined(separator: ", "), 300))",
                event.notes.isEmpty ? nil : "notes: \(plain(event.notes, 300))",
                ids ? "id: \(event.id)" : nil].compactMap { $0 }.joined(separator: " | ")
    }

    /// The events asked for, checked and filled in. Throws, saying what is wrong, before you are asked anything.
    static func drafts(_ input: Data, in source: any CalendarSource) throws -> [EventDraft] {
        guard let items = MCP.object(input)?["events"] as? [[String: Any]], !items.isEmpty else { throw MCPError.failed("Give the events to add.") }
        guard items.count <= most else { throw MCPError.failed("At most \(most) events at a time.") }
        let choices = source.writable, usual = source.usual
        return try items.map { item in
            func words(_ key: String, _ limit: Int) -> String { String((item[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)) }
            let title = words("title", 200)
            guard !title.isEmpty else { throw MCPError.failed("Every event needs a title.") }
            guard let start = date(item["start"]) else { throw MCPError.failed("“\(title)”: write the start as 2026-12-01T16:00, or 2026-12-01 for a whole day.") }
            let end = item["end"] == nil ? (start.allDay ? start : (start.date.addingTimeInterval(3600), false)) : date(item["end"])
            guard let end, end.allDay == start.allDay, start.allDay ? end.date >= start.date : end.date > start.date else {
                throw MCPError.failed("“\(title)”: the end must be written like the start and come after it.")
            }
            let name = words("calendar", 200)
            let named = choices.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
            guard let calendar = name.isEmpty ? usual ?? choices.first : named.first(where: { $0 == usual }) ?? named.first else {
                throw MCPError.failed(choices.isEmpty ? "No calendar here can be changed." : "There is no calendar “\(name)”. There are: \(choices.map(\.name).joined(separator: ", ")).")
            }
            return EventDraft(title: title, start: start.date, end: end.date, allDay: start.allDay, calendar: calendar,
                              place: words("location", 200), notes: words("notes", 2000))
        }
    }

    /// "Tue 1 Dec · 16:00 – 17:00", as the card shows it.
    static func when(_ draft: EventDraft, now: Date = .now) -> String {
        let calendar = Calendar.current
        func day(_ date: Date) -> String {
            let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
        }
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        let sameDay = calendar.isDate(draft.start, inSameDayAs: draft.end)
        if draft.allDay { return (sameDay ? day(draft.start) : "\(day(draft.start)) – \(day(draft.end))") + " · all day" }
        return sameDay ? "\(day(draft.start)) · \(time(draft.start)) – \(time(draft.end))" : "\(day(draft.start)) \(time(draft.start)) – \(day(draft.end)) \(time(draft.end))"
    }
}
