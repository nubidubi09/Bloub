import AppKit
import SwiftUI

/// The big app window. It opens from the Dock icon or the notch's button, never by itself.
final class MainWindow: NSObject, NSWindowDelegate {
    private let store: ChatStore
    private let place = WindowPlace()
    private let overlays = Overlays()
    private var window: NSWindow?
    private var rightClicks: Any?

    init(store: ChatStore) {
        self.store = store
    }

    /// Shows the window, with `chat` open if given, or with Settings open.
    func show(chat: UUID? = nil, settings: Bool = false) {
        if let chat {
            store.selected = chat
            overlays.settings = nil
        }
        if settings {
            overlays.close() // no menu or dialog left floating over Settings
            if overlays.settings == nil { overlays.settings = .profile }
        }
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
        w.contentView = NSHostingView(rootView: MainView(store: store, place: place, overlays: overlays))
        w.center()
        w.setFrameAutosaveName("MainWindow")
        w.delegate = self
        window = w
        // Right-clicks open our glass menu instead of Apple's.
        rightClicks = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window, let content = window.contentView else { return event }
            let point = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
            return self.overlays.rightClick(at: point) ? nil : event
        }
    }

    // Bloub's eyes follow the mouse from the middle of the window.
    func windowDidMove(_ notification: Notification) {
        guard let frame = window?.frame else { return }
        place.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    func windowDidResize(_ notification: Notification) { windowDidMove(notification) }

    // Answers that arrive while the window is not in front count as unread.
    func windowDidBecomeKey(_ notification: Notification) { store.appFocused = true }
    func windowDidResignKey(_ notification: Notification) { store.appFocused = false }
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
    let overlays: Overlays
    @State private var mode = AppMode.chat

    var body: some View {
        ZStack {
            split
            OverlayLayer(store: store, overlays: overlays)
        }
    }

    private var split: some View {
        NavigationSplitView {
            Group { // Settings' pages take the place of your chats, like Claude
                if overlays.settings != nil {
                    SettingsSidebar(overlays: overlays)
                } else {
                    Sidebar(store: store, overlays: overlays, mode: $mode)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 340)
        } detail: {
            ZStack {
                Backdrop()
                if let page = overlays.settings {
                    SettingsView(settings: .shared, chats: store, page: page)
                } else {
                    switch mode {
                    case .chat: ChatView(store: store, place: place)
                    case .code: CodeComing(place: place)
                    }
                }
            }
        }
        .onChange(of: store.selected) { if store.selected != nil { mode = .chat } }
    }
}

/// You, at the bottom of the sidebar: your picture or Bloub, and your name. A click opens your menu above it.
struct ProfileRow: View {
    let overlays: Overlays
    private let settings = SettingsStore.shared
    @State private var hovering = false

    var body: some View {
        Button { overlays.open(.profile, at: .zero) } label: {
            HStack(spacing: 10) {
                Avatar(settings: settings)
                Text(settings.name)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(duration: 0.2), value: hovering)
        .help("Your menu")
        .accessibilityLabel("\(settings.name), menu")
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
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isThinking(store.selected)
        return HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask Bloub", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(1...8)
                .focused($typing)
                .onSubmit(send)
                .padding(.vertical, 6)
            if store.contextUsed(store.selected) > 0 {
                ContextRing(used: store.contextUsed(store.selected))
                    .padding(.bottom, 7)
            }
            Button(action: send) { // glows once there is something to send
                Image(systemName: "arrow.up") // the one bright main button, solid like VoiceOS's Update
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(empty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.background))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(empty ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.primary)))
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
        .haloGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), cornerRadius: 22, glow: typing)
        .animation(.spring(duration: 0.3), value: typing)
            .frame(maxWidth: 720)
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .padding(.top, 8)
    }

    private func send() {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !store.isThinking(store.selected) else { return } // one question at a time
        let id = store.selected ?? store.newChat()
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            store.selected = id
            store.ask(question, in: id)
            text = ""
        }
    }
}

struct MessageRow: View {
    /// "0.4 cents" below a cent, "$0.12" above.
    static func price(_ dollars: Double) -> String {
        dollars < 0.01 ? String(format: "%.1f cents", dollars * 100) : String(format: "$%.2f", dollars)
    }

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
        case .assistant where message.notice == true: // an error or a refusal: quieter, with what to do next
            Label(message.text, systemImage: "exclamationmark.bubble")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if fresh { AnswerText(text: message.text) } else { Text(message.text) }
                }
                .font(.system(size: 15))
                .lineSpacing(3)
                .textSelection(.enabled)
                if let cost = message.cost {
                    Text(Self.price(cost))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .help("\(message.inputTokens ?? 0) tokens read, \(message.outputTokens ?? 0) written")
                }
            }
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

/// How full Claude's memory of this chat is, as a small ring next to the typing row.
struct ContextRing: View {
    let used: Double // 0 to 1

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.02, min(1, used)))
                .stroke(LinearGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1)],
                                       startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
        .help(String(format: "%.1f%% of Bloub's memory for this chat is used", used * 100))
        .accessibilityLabel(String(format: "Memory %.0f percent used", used * 100))
    }
}
