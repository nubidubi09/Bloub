import AppKit
import SwiftUI

/// The big app window. It opens from the Dock icon or the notch's button, never by itself.
final class MainWindow: NSObject, NSWindowDelegate {
    private let store: ChatStore
    private let place = WindowPlace()
    private var window: NSWindow?

    init(store: ChatStore) {
        self.store = store
    }

    /// Shows the window, with `chat` open if given.
    func show(chat: UUID? = nil) {
        if let chat { store.selected = chat }
        if window == nil { make() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        windowDidMove(Notification(name: NSWindow.didMoveNotification))
    }

    private func make() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Assistant"
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 640, height: 420)
        w.contentView = NSHostingView(rootView: MainView(store: store, place: place))
        w.center()
        w.setFrameAutosaveName("MainWindow")
        w.delegate = self
        window = w
    }

    // Bloub's eyes follow the mouse from the middle of the window.
    func windowDidMove(_ notification: Notification) {
        guard let frame = window?.frame else { return }
        place.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    func windowDidResize(_ notification: Notification) { windowDidMove(notification) }
}

/// Where the window is on screen, for Bloub's eyes.
@Observable final class WindowPlace {
    var center = CGPoint.zero
}

enum AppMode: String, CaseIterable { case chat = "Chat", code = "Code" }

/// Like Claude: Chat or Code at the top left, your chats below, your profile at the bottom; the open chat on the right.
struct MainView: View {
    @Bindable var store: ChatStore
    let place: WindowPlace
    @State private var mode = AppMode.chat

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 8) {
                GlassModeSwitch(mode: $mode)
                Button {
                    withAnimation(.spring(duration: 0.4)) {
                        mode = .chat
                        store.selected = nil
                    }
                } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(HaloButtonStyle())
                .padding(.vertical, 4)
                .keyboardShortcut("n")
                List(selection: $store.selected) {
                    Section("Recent") {
                        ForEach(store.recent.filter { !$0.messages.isEmpty }) { chat in
                            Text(chat.title)
                                .lineLimit(1)
                                .tag(chat.id)
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, -12)
                ProfileRow()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 340)
        } detail: {
            ZStack {
                GlowBackdrop()
                switch mode {
                case .chat: ChatView(store: store, place: place)
                case .code: CodeComing(place: place)
                }
            }
        }
        .onChange(of: store.selected) { if store.selected != nil { mode = .chat } }
    }
}

/// You, at the bottom of the sidebar. Your name comes from this Mac until A3 adds your own profile.
struct ProfileRow: View {
    private let name = NSFullUserName()

    var body: some View {
        HStack(spacing: 10) {
            Text(String(name.prefix(1)))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.background)
                .frame(width: 28, height: 28)
                .background(.primary, in: Circle())
            Text(name)
                .lineLimit(1)
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The open chat: your messages in bubbles, the answers as text, Bloub while he thinks, the typing row below.
struct ChatView: View {
    @Bindable var store: ChatStore
    let place: WindowPlace
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let chat = store.selectedChat, !chat.messages.isEmpty {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach(chat.messages) { message in
                                MessageRow(message: message, fresh: message.id == store.freshAnswer)
                                    .id(message.id)
                                    .transition(.modifier(active: Settle(progress: 0, anchor: .bottom, rise: 16),
                                                          identity: Settle(progress: 1, anchor: .bottom, rise: 16)))
                            }
                            if store.isThinking(chat.id) {
                                HStack(spacing: 10) {
                                    Bloub(center: place.center, caret: nil, typedAt: .distantPast, entrance: .thinking,
                                          maxTravel: 0, maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                                        .frame(width: 32, height: 32)
                                    ThinkingDots(ink: .primary)
                                }
                                .id("thinking")
                            }
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: chat.messages.count) {
                        withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(chat.messages.last?.id, anchor: .bottom) }
                    }
                }
            } else {
                EmptyChat(place: place)
            }
            input
        }
        .onAppear { typing = true }
        .onChange(of: store.selected) { typing = true }
    }

    private var input: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask Bloub", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(1...8)
                .focused($typing)
                .onSubmit(send)
                .padding(.vertical, 6)
            Button(action: send) { // glows once there is something to send
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(empty ? Color.secondary : .white)
                    .frame(width: 30, height: 30)
                    .background {
                        Circle().fill(empty ? AnyShapeStyle(.quaternary)
                                            : AnyShapeStyle(LinearGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1)],
                                                                           startPoint: .topLeading, endPoint: .bottomTrailing)))
                    }
                    .overlay(Circle().strokeBorder(.white.opacity(empty ? 0 : 0.5), lineWidth: 1))
                    .shadow(color: Color(red: 0.5, green: 0.5, blue: 1).opacity(empty ? 0 : 0.5), radius: 8)
            }
            .buttonStyle(.plain)
            .disabled(empty)
            .help("Send")
            .accessibilityLabel("Send")
            .animation(.spring(duration: 0.3), value: empty)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .haloGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), glow: typing)
        .animation(.spring(duration: 0.3), value: typing)
            .frame(maxWidth: 720)
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .padding(.top, 8)
    }

    private func send() {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let id = store.selected ?? store.newChat()
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            store.selected = id
            store.ask(question, in: id)
            text = ""
        }
    }
}

struct MessageRow: View {
    let message: Message
    let fresh: Bool // the answer that just arrived appears letter by letter; older ones are simply there

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(message.text)
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        case .assistant:
            Group {
                if fresh { AnswerText(text: message.text) } else { Text(message.text) }
            }
            .font(.system(size: 15))
            .lineSpacing(3)
            .textSelection(.enabled)
        }
    }
}

/// A new chat: Bloub, glad you are here.
struct EmptyChat: View {
    let place: WindowPlace

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Bloub(center: place.center, caret: nil, typedAt: .distantPast, entrance: .greet(big: false),
                  maxTravel: 0, maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                .frame(width: 130, height: 130)
            Text("What can I do?")
                .font(.system(size: 26, weight: .semibold))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Code mode is built in A5. Until then this says plainly what it will do.
struct CodeComing: View {
    let place: WindowPlace

    var body: some View {
        VStack(spacing: 14) {
            Bloub(center: place.center, caret: nil, typedAt: .distantPast, entrance: .greet(big: false),
                  maxTravel: 0, maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                .frame(width: 90, height: 90)
            Text("Code mode is coming")
                .font(.system(size: 22, weight: .semibold))
            Text("It will work in a folder you choose, plan the task with you, and ask before it changes anything for good.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
