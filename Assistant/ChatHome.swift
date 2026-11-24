import SwiftUI

/// A new chat, like Claude's home (Ben, 24 Nov, mockup approved): floating Bloub beside a greeting, a bigger typing
/// box in the middle with the model under it, and your latest chats below. After the first message it is the normal
/// chat with the typing row at the bottom.
struct ChatHome: View {
    let store: ChatStore
    @Binding var text: String
    let send: () -> Void
    var files: TypingFiles? = nil
    private let settings = SettingsStore.shared

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            HStack(spacing: 0) {
                Color.clear.frame(width: 50, height: 1) // floating Bloub's spot, left of the greeting
                Text(greeting)
                    .font(.system(size: 34, weight: .semibold))
                    .tracking(-0.5)
                    .lineLimit(1)
                    .background(alignment: .leading) { // his home: 22 pt left of this marker, level with the words
                        Color.clear.frame(width: 1, height: 26).background(WindowProbe(name: "home")).offset(x: -8)
                    }
                Color.clear.frame(width: 50, height: 1) // keeps the greeting centred
            }
            .padding(.bottom, 26)
            TypingBox(text: $text, busy: store.isBusy(store.selected), send: send, files: files)
            HStack(spacing: 12) {
                ChipMenu(title: settings.model.name, options: AIModel.allCases.map { ($0, $0.name) }) { settings.model = $0 }
                Text(settings.model == .sonnet ? "High" : "Medium").foregroundStyle(.secondary) // the effort each model answers with
                Spacer()
            }
            .font(.system(size: 14))
            .padding(.horizontal, 16)
            .padding(.top, 10)
            let recent = store.recentChats(3)
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent chats").font(.system(size: 14)).foregroundStyle(.secondary).padding(.horizontal, 4)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(recent) { chat in RecentChatCard(chat: chat) { store.selected = chat.id } }
                        ForEach(recent.count..<3, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
                .padding(.top, 46)
            }
            Spacer(minLength: 24)
            Spacer(minLength: 24) // two below, one above: the box sits a little above the middle, like Claude's
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Morning, afternoon or evening, with your name when Bloub knows it.
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let part = hour < 5 ? "Hi" : hour < 12 ? "Morning" : hour < 18 ? "Afternoon" : "Evening"
        let name = settings.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? part : "\(part), \(name)"
    }
}

/// The big typing box of the home screen: the same glass as the typing row, taller, the send arrow bottom right.
struct TypingBox: View {
    @Binding var text: String
    var busy = false
    let send: () -> Void
    var files: TypingFiles? = nil
    @FocusState private var typing: Bool
    @State private var slash = SlashController()
    @State private var dictation = Dictation()

    var body: some View {
        let chip = SkillStore.shared.chip(in: text)
        let typed = Binding(get: { chip?.typed ?? text }, set: { new in text = chip.map { "/\($0.skill.name) " + new } ?? new })
        let empty = (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (files?.attachments.isEmpty ?? true)) || busy
        VStack(alignment: .leading, spacing: 10) {
            if let files, !files.attachments.isEmpty || files.refused != nil {
                AttachTray(attachments: files.attachments, folder: files.folder, refused: files.refused, remove: files.remove)
            }
            if let chip { SkillChip(name: chip.skill.name) { text = "" } }
            TextField("Ask Bloub anything", text: typed, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .lineLimit(2...10)
                .focused($typing)
                .slashKeys(slash, text: $text, inCode: false)
                .onSubmit { if !slash.pickSelected(text: &text, inCode: false), !empty { send() } }
            HStack {
                if let files { AttachButton(action: files.attach) }
                Spacer()
                MicButton(dictation: dictation, text: $text)
                SendButton(empty: empty, action: send)
            }
        }
        .background(WindowProbe(name: "input")) // floating Bloub watches you type here
        .onChange(of: text) { FloatingBloub.lastTyped = .now }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(minHeight: 112, alignment: .top)
        .haloGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), cornerRadius: 20, glow: typing)
        .slashMenu(slash, text: $text, inCode: false)
        .animation(.spring(duration: 0.3), value: typing)
        .onAppear { typing = true }
    }
}

/// One of your latest chats: a bit of Bloub's last answer, then its title and when it changed. A click opens it.
private struct RecentChatCard: View {
    let chat: Chat
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Text(snippet)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                    .padding(12)
                Divider()
                VStack(alignment: .leading, spacing: 2) { // the title gets the whole width; when, under it
                    Text(chat.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Text(when).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.primary.opacity(hovering ? 0.07 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .onHover { hovering = $0 }
        .animation(.spring(duration: 0.2), value: hovering)
        .help("Open “\(chat.title)”")
        .accessibilityLabel("Open chat \(chat.title)")
    }

    /// Bloub's last answer, or your question if he hasn't answered.
    private var snippet: String {
        let last = chat.messages.last { $0.role == .assistant && $0.notice != true } ?? chat.messages.first
        return (last?.text ?? "").replacingOccurrences(of: "\n", with: " ")
    }

    /// "2 hr ago" for today and yesterday, then the date.
    private var when: String {
        Date.now.timeIntervalSince(chat.updated) < 2 * 86_400
            ? chat.updated.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
            : chat.updated.formatted(.dateTime.month(.abbreviated).day())
    }
}
