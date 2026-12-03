import SwiftUI

/// What Bloub did on his own: the Activity page, its sidebar row, how you set it up, and the card in the notch.

private var pilot: Autopilot { .shared }

private func hint(_ text: String) -> some View {
    Text(text).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

/// "Activity" in the sidebar, with how many things you haven't seen or that wait for you.
struct ActivityRow: View {
    let overlays: Overlays

    var body: some View {
        let unseen = pilot.unseen
        Button { withAnimation(.easeOut(duration: 0.15)) { overlays.page = overlays.activity ? nil : .activity } } label: { // snappy, no bounce (Ben, 3 Dec)
            HStack {
                Label("Activity", ink: "list")
                Spacer()
                if unseen > 0 {
                    Text("\(unseen)").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Capsule().fill(bloubTint.opacity(0.3)))
                }
            }
        }
        .buttonStyle(GlassMenuRow())
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(overlays.activity ? 0.22 : 0)))
        .help("What Bloub did on his own")
        .accessibilityLabel(unseen > 0 ? "Activity, \(unseen) new" : "Activity")
    }
}

struct ActivityPage: View {
    let overlays: Overlays

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Activity").font(.system(size: 30, weight: .semibold))
                status
                if let problem = pilot.lastProblem { Text(problem).font(.system(size: 13.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                ForEach(pilot.items) { item in ActivityCard(item: item, overlays: overlays) }
                if pilot.items.isEmpty { hint(pilot.settings.on ? "Nothing yet. When something is worth doing, it shows up here." : "Nothing yet.") }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .onAppear { pilot.markSeen() }
        .onChange(of: pilot.items.count) { pilot.markSeen() }
    }

    private var status: some View {
        let on = pilot.settings.on
        let words = VStack(alignment: .leading, spacing: 3) {
            Text(!on ? "Bloub isn't working on his own." : pilot.busy ? "Bloub is looking around…" : "Bloub is watching.")
                .font(.system(size: 15, weight: .semibold))
            hint(on ? "Spent today: \(Budget.money(pilot.spentToday)) of \(Budget.money(pilot.settings.limit))" : "Switch it on in Settings → On his own.")
        }
        .frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity, alignment: .leading)
        let buttons = HStack(spacing: 8) {
            if on {
                Button("Look now") { Task { await pilot.wake(force: true) } }.buttonStyle(SolidButtonStyle()).disabled(pilot.busy)
            }
            Button("Settings") { overlays.settings = .autonomy }.buttonStyle(SolidButtonStyle(prominent: !on))
        }
        .fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { if pilot.busy { ProgressView().controlSize(.small) }; words; buttons }
            VStack(alignment: .leading, spacing: 10) { words; buttons }
        }
        .solidCard()
    }
}

/// One thing he did: why, his report, the files (with Undo), what waits for your click.
struct ActivityCard: View {
    let item: ActivityItem
    let overlays: Overlays
    @State private var showSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                switch item.state {
                case .working: ProgressView().controlSize(.small)
                case .done: InkIcon(item.needsYou ? "help" : "check", size: 15).foregroundStyle(item.needsYou ? AnyShapeStyle(bloubTint) : AnyShapeStyle(.green))
                case .failed: InkIcon("warning", size: 15).foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 17, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if !item.why.isEmpty && item.state != .done { hint(item.why) } // a finished report opens with it
                }
                Spacer(minLength: 8)
                Text(item.date.formatted(Calendar.current.isDateInToday(item.date) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated)))
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary).fixedSize()
            }
            if !item.report.isEmpty { AnswerView(text: item.report).font(.system(size: 15)).textSelection(.enabled) }
            if item.asking && item.state != .working { QuestionCard(question: item.question ?? "", item: item.id) }
            if let answer = item.answer, item.question != nil { hint("You answered: \(answer)") }
            if !item.steps.isEmpty {
                Button { withAnimation(.spring(duration: 0.25)) { showSteps.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("What he did · \(item.steps.count)")
                        InkIcon("chevron-right", size: 10).rotationEffect(.degrees(showSteps ? 90 : 0))
                    }
                    .font(.system(size: 13)).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showSteps { ForEach(item.steps.indices, id: \.self) { hint(ConnectorStore.visible(item.steps[$0])) } }
            }
            ForEach(item.changes.indices, id: \.self) { file(item.changes[$0]) }
            ForEach(item.proposals) { ProposalCard(proposal: $0, item: item.id) }
            if item.proposals.filter({ $0.state == .waiting }).count > 1 {
                Button("Approve all \(item.proposals.filter { $0.state == .waiting }.count)") { Task { await pilot.approveAll(in: item.id) } }
                    .buttonStyle(SolidButtonStyle(prominent: true))
            }
            if item.state != .working {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { links(item); Spacer(); cost(item) }
                    VStack(alignment: .leading, spacing: 6) { links(item); cost(item) }
                }
                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .solidCard()
    }

    @ViewBuilder private func links(_ item: ActivityItem) -> some View {
        Button("Talk about it") { SlashActions.shared.discuss(item) }.fixedSize()
        Button("Remove") { pilot.remove(item.id) }.fixedSize()
    }

    @ViewBuilder private func cost(_ item: ActivityItem) -> some View {
        if item.cost > 0 { Text("\((item.cost * 100).formatted(.number.precision(.fractionLength(1)))) cents").foregroundStyle(.tertiary).fixedSize() }
    }

    private func file(_ change: Change) -> some View {
        let undone = item.undone.contains(change.path)
        let name = HStack(spacing: 10) {
            InkIcon("file", size: 15).foregroundStyle(.secondary)
            Text("\(change.kind == .created ? "Wrote" : change.kind == .changed ? "Changed" : "Deleted") \(change.path)")
                .font(.system(size: 13.5)).lineLimit(2).truncationMode(.middle).help(change.path).strikethrough(undone)
        }
        let buttons = HStack(spacing: 10) {
            if change.kind != .deleted && !undone {
                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([pilot.world.home.appending(path: change.path)]) }.fixedSize()
            }
            if undone { Text("Undone").foregroundStyle(.secondary).fixedSize() } else { Button("Undo") { pilot.undo(change, in: item.id) }.fixedSize() }
        }
        return ViewThatFits(in: .horizontal) { // the buttons move under the name in a narrow window
            HStack(spacing: 10) { name.frame(minWidth: 0, idealWidth: 230, maxWidth: .infinity, alignment: .leading); buttons }
            VStack(alignment: .leading, spacing: 8) { name; buttons }
        }
        .buttonStyle(SolidButtonStyle())
        .font(.system(size: 13.5))
    }
}

/// What he needs from you to finish. Answering lets him carry on with the same job.
struct QuestionCard: View {
    let question: String
    let item: UUID
    @State private var reply = ""

    private var ready: Bool { !pilot.overLimit && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        guard ready else { return }
        let words = reply
        Task { await pilot.answer(words, to: item) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ConnectorStore.visible(question)).font(.system(size: 15, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            TextField("Type your answer…", text: $reply, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...5)
                .padding(.horizontal, 14).padding(.vertical, 10).solidField()
                .onSubmit(send)
                .accessibilityLabel("Your answer")
            if pilot.overLimit { hint("I've reached my limit for now, so answer me later.") }
            HStack(spacing: 8) {
                Spacer()
                Button("Skip") { pilot.skipQuestion(item) }.buttonStyle(SolidButtonStyle()).fixedSize()
                Button("Answer", action: send).buttonStyle(SolidButtonStyle(prominent: true)).fixedSize().disabled(!ready)
            }
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(bloubTint.opacity(0.5)))
    }
}

/// Something permanent he prepared. Everything that would happen is shown; no keyboard shortcut approves it.
struct ProposalCard: View {
    let proposal: Proposal
    let item: UUID
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ConnectorStore.visible(proposal.title)).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(proposal.details).font(.system(size: 13.5)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .frame(height: min(height, 180))
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.06)))
            if height > 180 { hint("Scroll to see everything.") }
            switch proposal.state {
            case .waiting:
                ViewThatFits(in: .horizontal) { // one above the other in a narrow window
                    HStack(spacing: 8) { answers }
                    VStack(alignment: .trailing, spacing: 8) { answers }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            case .running: HStack(spacing: 8) { ProgressView().controlSize(.small); hint("Doing it…") }
            case .done: outcome("check", "Done", .green)
            case .declined: outcome("close", "Not done", .secondary)
            case .failed: outcome("warning", "Didn't work", .orange)
            }
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }

    @ViewBuilder private var answers: some View {
        Button("Don’t") { pilot.decline(proposal.id, in: item) }.buttonStyle(SolidButtonStyle()).fixedSize()
        Button("Approve") { Task { await pilot.approve(proposal.id, in: item) } }.buttonStyle(SolidButtonStyle(prominent: true)).fixedSize()
    }

    private func outcome(_ icon: String, _ word: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(word, ink: icon, size: 13).font(.system(size: 13.5, weight: .medium)).foregroundStyle(color)
            if !proposal.result.isEmpty { Text(ConnectorStore.visible(proposal.result)).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled) }
        }
    }
}

// MARK: Settings → On his own

struct AutonomySettingsPage: View {
    let overlays: Overlays

    private func set<Value>(_ path: WritableKeyPath<AutonomySettings, Value>) -> Binding<Value> {
        Binding(get: { pilot.settings[keyPath: path] }, set: { value in
            var new = pilot.settings
            new[keyPath: path] = value
            if new.on && !pilot.settings.on && !isTestRun { Banners.shared.ask() }
            pilot.change(new)
        })
    }

    private func time(_ path: WritableKeyPath<AutonomySettings, Int>) -> Binding<Date> {
        let minutes = set(path), start = Calendar.current.startOfDay(for: .now)
        return Binding(get: { start + Double(minutes.wrappedValue * 60) }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }

    private func toggle(_ title: String, _ words: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 15, weight: .semibold)); hint(words) }
                .frame(maxWidth: .infinity, alignment: .leading) // every switch sits in the same column
        }
        .toggleStyle(.switch)
    }

    var body: some View {
        let settings = pilot.settings
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                toggle("Let Bloub work on his own",
                       "He looks every 15 minutes and after changes, while your Mac is awake and Bloub runs. What he looks at is sent to Claude with your key.",
                       set(\.on))
                Divider()
                Text("How freely he acts").font(.system(size: 14, weight: .semibold))
                GlassPicker(selection: Binding(get: { settings.isTurbo }, set: { turbo in set(\.turbo).wrappedValue = turbo ? true : nil }),
                            options: [(false, "Auto"), (true, "Turbo")], danger: true).frame(maxWidth: 260)
                hint(settings.isTurbo
                     ? "Turbo: he changes files, sends messages and mail, changes your calendar and uses every connector without asking. Dangerous."
                     : "Auto: a separate safety check looks at each change he wants to make; anything risky waits for your click. Sending always waits.")
                Divider()
                Text("Daily limit for what he starts himself").font(.system(size: 14, weight: .semibold))
                Segmented(options: [0.5, 1, 2, 5], selection: set(\.limit)) { Budget.money($0) }.fixedSize()
                hint("Spent today: \(Budget.money(pilot.spentToday)). Your monthly limit counts too.")
            }
            .solidCard()
            VStack(alignment: .leading, spacing: 10) {
                Text("What should he tell you about, and how often?").font(.system(size: 14, weight: .semibold))
                TextField("For example: school deadlines and clashes; nothing about newsletters; at most three times a day", text: set(\.watch), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...6)
                    .padding(.horizontal, 14).padding(.vertical, 10).solidField()
                    .accessibilityLabel("What he should tell you about")
                HStack { toggle("Morning brief", "Today, clashes and open things.", set(\.brief))
                    DatePicker("Morning brief at", selection: time(\.briefAt), displayedComponents: .hourAndMinute).labelsHidden().disabled(!settings.brief) }
                HStack { toggle("Evening report", "What got done, what is open, tomorrow.", set(\.report))
                    DatePicker("Evening report at", selection: time(\.reportAt), displayedComponents: .hourAndMinute).labelsHidden().disabled(!settings.report) }
            }
            .solidCard()
            VStack(alignment: .leading, spacing: 10) {
                Text("What he may read").font(.system(size: 14, weight: .semibold))
                hint("Your chats, Code sessions and memory, and files in your home folder (never keys, hidden files or the system’s folders). Connector tools set to “Allow”.")
                HStack {
                    hint(pilot.world.connectors.hasCalendar ? "Mac Calendar: connected." : "Mac Calendar: not connected.")
                    Spacer()
                    if !pilot.world.connectors.hasCalendar { Button("Connect") { pilot.world.connectors.addCalendar() }.buttonStyle(SolidButtonStyle()) }
                }
                Divider()
                toggle("Messages", "Reads your iMessages, including what others wrote. Needs Full Disk Access.", set(\.messages))
                if settings.messages && !pilot.world.messages.readable {
                    HStack {
                        Text(MacMessages.noAccess).font(.system(size: 13)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
                            .buttonStyle(SolidButtonStyle()).fixedSize()
                    }
                }
                toggle("Mail", "Reads the Mail app’s inbox while it is open. macOS asks you the first time.", set(\.mail))
            }
            .solidCard()
            Button("See what he did") { overlays.page = .activity }.buttonStyle(SolidButtonStyle())
        }
    }
}

// MARK: The notch

/// Bloub brings you something: the notch opens on it. "See it" opens the Activity page.
struct NewsCard: View {
    let item: ActivityItem
    @Bindable var model: NotchModel
    var typing: FocusState<Bool>.Binding
    let see: () -> Void
    let later: () -> Void

    var body: some View {
        let waiting = item.proposals.filter { $0.state == .waiting }.count
        VStack(alignment: .leading, spacing: 10) {
            if item.asking { // his question, with the field to answer it right here
                Text(ConnectorStore.visible(item.question ?? "")).font(.system(size: 14, weight: .semibold)).lineLimit(8).fixedSize(horizontal: false, vertical: true)
                TextField(model.hint ?? "Type your answer…", text: $model.text)
                    .textFieldStyle(.plain).font(.system(size: 15)).focused(typing)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onSubmit { model.send() }
                    .accessibilityLabel("Your answer")
                if pilot.overLimit { Text("I've reached my limit for now, so answer me later.").font(.system(size: 12.5)).foregroundStyle(.secondary) }
            } else {
                Text(item.title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(ConnectorStore.visible(item.report.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "")))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(5).fixedSize(horizontal: false, vertical: true)
            }
            if waiting > 0 {
                Text(waiting == 1 ? "1 thing waits for your OK." : "\(waiting) things wait for your OK.").font(.system(size: 12.5, weight: .medium))
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Later", action: later).buttonStyle(NotchButtonStyle())
                if !item.asking || waiting > 0 { Button("See it", action: see).buttonStyle(NotchButtonStyle()) }
                if item.asking { Button("Answer") { model.send() }.buttonStyle(NotchButtonStyle()) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        .accessibilityElement(children: .contain)
    }
}
