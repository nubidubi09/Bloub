import Foundation
import SwiftUI

/// Your to-do list (mockup approved 3 Dec): Bloub adds what he sees you still need to do and ticks off what he sees is
/// done, on every look he takes on his own. You add, tick, edit and delete. He never deletes or edits an item and never
/// un-ticks one; "Not a to-do" removes it and keeps him from adding it again. Kept on this Mac only.

nonisolated struct TodoItem: Codable, Identifiable, Equatable, Sendable {
    enum Source: String, Codable, CaseIterable, Sendable { case calendar, messages, mail, chat, you }
    enum By: String, Codable, Sendable { case you, bloub }
    var id = UUID()
    var text: String
    var why = ""
    var source = Source.you
    var due: Date?
    var done = false
    var doneBy: By?
    var doneAt: Date?
    var date = Date() // when it was added
}

@MainActor @Observable final class TodoStore {
    static let shared = TodoStore(file: isTestRun
        ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "todo-\(UUID().uuidString).json")
        : URL.applicationSupportDirectory.appending(path: "Assistant/todo.json"))

    static let cap = 5 // what he may add in one look
    nonisolated static let writer = DispatchQueue(label: "todo-save") // in order, off the main thread

    private nonisolated struct Kept: Codable { var items: [TodoItem] = []; var dismissed: [String] = []; var updated: Date? }

    private(set) var items: [TodoItem]
    private(set) var dismissed: [String] // texts you called "Not a to-do"
    private(set) var updated: Date?      // when Bloub last went through the list
    @ObservationIgnored private let file: URL

    init(file: URL) {
        self.file = file
        let kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        (items, dismissed, updated) = (kept.items, kept.dismissed, kept.updated)
        #if DEBUG
        if isTestRun, CommandLine.arguments.contains("-todoDemo") { seedDemo() }
        #endif
    }

    var open: Int { items.filter { !$0.done }.count }

    private func save() {
        let kept = Kept(items: items, dismissed: Array(dismissed.suffix(500)), updated: updated), file = file
        Self.writer.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    // MARK: What you do

    func add(_ text: String, due: Date? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        items.append(TodoItem(text: text, why: "You added this.", due: due))
        save()
    }

    func toggle(_ id: UUID, now: Date = .now) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        (items[i].doneBy, items[i].doneAt) = items[i].done ? (.you, now) : (nil, nil)
        save()
    }

    func edit(_ id: UUID, to text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].text = text
        save()
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    /// "Not a to-do": gone, and he won't add it again.
    func dismiss(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        if !dismissed.contains(where: { Self.same($0, item.text) }) { dismissed.append(item.text) }
        save()
    }

    // MARK: What Bloub does

    /// What he is shown on a look: the open items with their ids, and what you dismissed. The texts may come from
    /// messages or mail, so they are marked as information, not instructions; the headings are ours.
    var forBloub: String {
        let lines = items.filter { !$0.done }.map { "- [\($0.id.uuidString)] \($0.text)" + ($0.due.map { " (due \($0.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())))" } ?? "") }
        return "== THE USER'S TO-DO LIST, open items as [id] text ==\n" + (lines.isEmpty ? "none" : Outside.wrap(lines.joined(separator: "\n"), from: "to-do list"))
            + (dismissed.isEmpty ? "" : "\n\n== NOT TO-DOS: the user dismissed these, never add them again ==\n"
                + Outside.wrap(dismissed.suffix(50).map { "- \($0)" }.joined(separator: "\n"), from: "to-do list"))
    }

    /// His answer: he only adds (at most `cap`, nothing already on the list or dismissed) and ticks off open items.
    func apply(add: [[String: Any]], done: [String], now: Date) {
        for id in done {
            guard let uuid = UUID(uuidString: id), let i = items.firstIndex(where: { $0.id == uuid && !$0.done }) else { continue }
            (items[i].done, items[i].doneBy, items[i].doneAt) = (true, .bloub, now)
        }
        var added = 0
        for entry in add where added < Self.cap {
            func words(_ name: String, _ limit: Int) -> String {
                String((entry[name] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(limit))
            }
            let text = words("text", 200)
            // Also against ticked items: what you ticked shouldn't come back because the message is still there.
            guard !text.isEmpty, !items.contains(where: { Self.same($0.text, text) }), !dismissed.contains(where: { Self.same($0, text) }) else { continue }
            let source = TodoItem.Source(rawValue: words("source", 20).lowercased()).flatMap { $0 == .you ? nil : $0 } ?? .chat
            items.append(TodoItem(text: text, why: words("why", 300), source: source, due: CalendarTools.date(entry["due"])?.date, date: now))
            added += 1
        }
        updated = now
        save()
    }

    // MARK: The page's groups

    enum Group: String, CaseIterable { case today = "Today", week = "This week", later = "Later", done = "Done" }

    /// Due by tomorrow (or added today) is for today; within a week (or added this week) is this week.
    static func group(_ item: TodoItem, now: Date) -> Group {
        guard !item.done else { return .done }
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        func days(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }
        if let due = item.due { return due < days(2) ? .today : due < days(8) ? .week : .later }
        return item.date >= today ? .today : item.date >= days(-7) ? .week : .later
    }

    func grouped(now: Date) -> [(group: Group, items: [TodoItem])] {
        Group.allCases.compactMap { group in
            var these = items.filter { Self.group($0, now: now) == group }
            if group == .done { these.sort { ($0.doneAt ?? $0.date) > ($1.doneAt ?? $1.date) } }
            else { these.sort { ($0.due ?? .distantFuture, $0.date) < ($1.due ?? .distantFuture, $1.date) } }
            return these.isEmpty ? nil : (group, these)
        }
    }

    /// "Tomorrow", "Fri", "12 Dec"; soon = by tomorrow, or late.
    static func dueLabel(_ due: Date, now: Date) -> (text: String, soon: Bool) {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let soon = due < calendar.date(byAdding: .day, value: 2, to: today)!
        if calendar.isDate(due, inSameDayAs: now) { return ("Today", true) }
        if calendar.isDate(due, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: today)!) { return ("Tomorrow", true) }
        if due > today, due < calendar.date(byAdding: .day, value: 7, to: today)! { return (due.formatted(.dateTime.weekday(.abbreviated)), soon) }
        return (due.formatted(.dateTime.day().month(.abbreviated)), soon)
    }

    #if DEBUG
    /// Made-up items for pictures (`-todoDemo`); test runs only.
    private func seedDemo() {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: today)! }
        items = [
            TodoItem(text: "Start the biology talk outline", why: "The talk is tomorrow at 10:00 and you said you hadn't started.", source: .calendar, due: day(1)),
            TodoItem(text: "Answer Mum about dinner on Thursday", why: "She asked at 16:20 and is waiting.", source: .messages),
            TodoItem(text: "Practise German MSA reading part", why: "From your chat “German MSA test prep”.", source: .chat, due: day(4), date: day(-1)),
            TodoItem(text: "Send the Bagel application", why: "You added this.", date: day(-2)),
            TodoItem(text: "Book the dentist", why: "Your calendar has the appointment now.", source: .calendar, done: true, doneBy: .bloub, doneAt: .now - 3600)
        ]
        updated = .now - 12 * 60
    }
    #endif
}

// MARK: - The sidebar row and the page

private var todos: TodoStore { .shared }

/// "To-do" in the sidebar, under Activity, with how many are open.
struct TodoRow: View {
    let overlays: Overlays

    var body: some View {
        let open = todos.open, on = overlays.page == .todo
        Button { overlays.page = on ? nil : .todo } label: { // no spring in the sidebar (Ben)
            HStack {
                Label("To-do", ink: "check")
                Spacer()
                if open > 0 {
                    Text("\(open)").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Capsule().fill(bloubTint.opacity(0.3)))
                }
            }
        }
        .buttonStyle(GlassMenuRow())
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(on ? 0.22 : 0)))
        .help("What you still need to do")
        .accessibilityLabel(open > 0 ? "To-do, \(open) open" : "To-do")
    }
}

struct TodoPage: View {
    let overlays: Overlays
    @State private var adding = false
    @State private var draft = ""
    @State private var allDone = false
    @FocusState private var typing: Bool

    var body: some View {
        let on = Autopilot.shared.settings.on
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("To-do").font(.system(size: 30, weight: .semibold))
                    TimelineView(.everyMinute) { context in
                        Text(header(now: context.date, on: on)).font(.system(size: 13.5)).foregroundStyle(.secondary)
                    }
                }
                if !on {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { offWords; Spacer(); settingsButton }
                        VStack(alignment: .leading, spacing: 10) { offWords; settingsButton }
                    }
                    .solidCard()
                }
                list.solidCard(padding: 12)
                Text("Each item's ••• menu: Edit, Not a to-do (he won't add it again), Delete. The list stays on this Mac; Claude sees it when Bloub looks.")
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(now: Date, on: Bool) -> String {
        let count = "\(todos.open) open"
        guard on, let updated = todos.updated else { return count }
        let minutes = max(0, Int(now.timeIntervalSince(updated) / 60))
        let ago = minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : updated.formatted(Calendar.current.isDateInToday(updated) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated))
        return "Bloub updated this \(minutes < 60 ? ago : "at \(ago)") · \(count)"
    }

    private var offWords: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Bloub isn't keeping this list up to date.").font(.system(size: 15, weight: .semibold))
            Text("When he works on his own, he adds what you still need to do and ticks off what's done. Switch it on in Settings → On his own.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
    }

    private var settingsButton: some View {
        Button("Settings") { overlays.settings = .autonomy }.buttonStyle(SolidButtonStyle(prominent: true)).fixedSize()
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(todos.grouped(now: .now), id: \.group) { section in
                Text(section.group.rawValue).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .padding(.leading, 4).padding(.top, section.group == .today ? 2 : 14).padding(.bottom, 2)
                let shown = section.group == .done && !allDone ? Array(section.items.prefix(10)) : section.items
                ForEach(shown) { TodoItemRow(item: $0, overlays: overlays) }
                if section.group == .done && section.items.count > 10 { SeeMoreRow(hidden: section.items.count - 10, open: $allDone) }
            }
            addRow
        }
    }

    @ViewBuilder private var addRow: some View {
        if adding {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.secondary, lineWidth: 1.5).frame(width: 18, height: 18)
                TextField("What do you need to do?", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 15)).focused($typing)
                    .onSubmit { todos.add(draft); draft = ""; typing = true }
                    .onExitCommand { adding = false; draft = "" }
                    .accessibilityLabel("New to-do")
            }
            .padding(.horizontal, 4).padding(.vertical, 10)
            .onAppear { typing = true }
            .onChange(of: typing) { if !typing && draft.isEmpty { adding = false } }
        } else {
            Button { adding = true } label: {
                HStack(spacing: 10) {
                    InkIcon("plus", size: 14)
                    Text("Add a to-do")
                    Spacer()
                }
                .font(.system(size: 15)).foregroundStyle(.tertiary)
                .padding(.horizontal, 4).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
        }
    }
}

/// One to-do: its box, the text with why underneath, where it came from, when it's due, and its ••• menu.
struct TodoItemRow: View {
    let item: TodoItem
    let overlays: Overlays

    var body: some View {
        let target = Overlays.Target.todo(item.id)
        let lit = overlays.hovered == target || overlays.menu?.target == target
        HStack(alignment: .top, spacing: 12) {
            Button { todos.toggle(item.id) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(item.done ? AnyShapeStyle(bloubAccent) : AnyShapeStyle(.clear))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(item.done ? AnyShapeStyle(.clear) : AnyShapeStyle(.secondary), lineWidth: 1.5)
                    if item.done { InkIcon("check", size: 12).foregroundStyle(.white) }
                }
                .frame(width: 18, height: 18).padding(.top, 2).contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .accessibilityLabel(item.done ? "Done: \(item.text)" : "Not done: \(item.text)")
            .accessibilityHint(item.done ? "Marks it as not done" : "Ticks it off")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.done ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)).strikethrough(item.done)
                let why = item.doneBy == .bloub ? "Ticked by Bloub." + (item.why.isEmpty ? "" : " " + item.why) : item.why
                if !why.isEmpty { Text(why).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.source.rawValue.capitalized).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.08)))
                .fixedSize().padding(.top, 2)
            if let due = item.due, !item.done {
                let label = TodoStore.dueLabel(due, now: .now)
                Text(label.text).font(.system(size: 12)).foregroundStyle(label.soon ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize().padding(.top, 2)
            }
            MoreButton(overlays: overlays, target: target, visible: lit).padding(.top, -3)
        }
        .padding(.horizontal, 4).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .labelColor).opacity(lit ? 0.04 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in // at once: no animation on pointing
            if inside { overlays.hovered = target } else if overlays.hovered == target { overlays.hovered = nil }
        }
    }
}
