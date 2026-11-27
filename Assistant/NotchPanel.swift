import AppKit
import CoreAudio
import SwiftUI
import os

let notchLog = Logger(subsystem: "com.notchassistant.Assistant", category: "notch")

/// A borderless window on the MacBook notch, always as big as the bar can get. Closed, it lets every click through
/// to the apps below and watches the mouse itself; open, it takes clicks. It never changes size: shrinking it while
/// SwiftUI was still laid out for the open bar sent AppKit into an endless layout loop and crashed the app.
final class NotchPanel: NSPanel {
    private let model: NotchModel
    private let listener = Listener()
    private var trail = PointerTrail()
    private let glow = ScreenGlow() // the glowing screen edge and the fading pointer trail while you talk
    private var follow: Timer?                 // watches the pointer while you talk
    private var shots: [Task<Data?, Never>] = [] // screenshots taken while you talk, in the order you pointed
    private let notchArea: CGRect // where hovering and clicking count while closed, in screen points

    private let onOpenApp: (UUID?) -> Void

    init(store: ChatStore, onOpenApp: @escaping (UUID?) -> Void) {
        self.onOpenApp = onOpenApp
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        let notch = Self.notchRect(screen: screen.frame, leftArea: screen.auxiliaryTopLeftArea,
                                   rightArea: screen.auxiliaryTopRightArea, topInset: screen.safeAreaInsets.top)
        model = NotchModel(notch: notch.size, maxHeight: (screen.frame.height * 0.4).rounded(), store: store)
        notchArea = CGRect(x: notch.minX - NotchModel.flare - NotchModel.hoverGrow / 2, y: notch.minY - NotchModel.hoverDrop,
                           width: notch.width + 2 * NotchModel.flare + NotchModel.hoverGrow, height: notch.height + NotchModel.hoverDrop)
        let width = NotchModel.barWidth + 2 * (NotchModel.flare + NotchModel.shadowRoom)
        let height = model.maxHeight + NotchModel.shadowRoom
        let frame = CGRect(x: notch.midX - width / 2, y: notch.maxY - height, width: width, height: height)
        model.mascotCenter = CGPoint(x: notch.midX - NotchModel.barWidth / 2 + model.home.x, y: notch.maxY - model.home.y)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true // closed: clicks go to the apps below
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: NotchView(model: model, onToggle: { [weak self] in self?.toggle() },
                                                        onOpenApp: { [weak self] in self?.openInApp() },
                                                        onSeeNews: { [weak self] in self?.collapse(); self?.onOpenActivity() }))
        hosting.sizingOptions = [] // the window's size is set here, never by SwiftUI
        contentView = hosting
        model.onAnswer = { [weak self] words, item in
            guard let self, !Autopilot.shared.overLimit else { return } // the card says so; your words stay
            model.text = ""
            collapse()
            Task { await Autopilot.shared.answer(words, to: item) }
        }
        orderFrontRegardless()
        installMouseWatchers()
        listener.keepsReady = true
        listener.prepare()
        notchLog.notice("notch window at \(NSStringFromRect(self.frame), privacy: .public)")
    }

    override var canBecomeKey: Bool { true } // so you can type into the bar

    func toggle() { model.isOpen ? collapse() : open() }

    /// The notch's button: closes the notch and opens this chat in the app window.
    private func openInApp() {
        let chat = model.chatID
        collapse()
        onOpenApp(chat)
    }

    private var openBeforePress = false

    /// Option and Command went down: the notch stretches and the microphone starts at once (Ben, 26 Nov). It does not
    /// take the keyboard yet, so a shortcut of another app that starts with these keys still reaches that app.
    func pressed() {
        openBeforePress = model.isOpen
        if Listener.alreadyAllowed { startListening() } // the first time macOS asks; that waits until you really hold
    }

    /// Still held: you are talking. Now the screen glows, your pointer is followed, and the keys come to Bloub.
    func held() {
        startListening()
        makeKeyAndOrderFront(nil)
        trail = PointerTrail()
        shots = []
        glow.show()
        follow = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
    }

    /// Let go at once: it was a tap. What the microphone took in is thrown away; a closed notch stays open for typing,
    /// an open one closes.
    func tapped() {
        guard model.listening else { toggle(); return }
        discardListening()
        if openBeforePress { collapse() } else { makeKeyAndOrderFront(nil) }
    }

    /// Another key followed: it was a different shortcut. Nothing is kept.
    func otherShortcut() {
        guard model.listening else { return }
        discardListening()
        if !openBeforePress { collapse() }
    }

    private func discardListening() {
        listener.discard()
        withAnimation(.spring(duration: 0.3)) { model.listening = false }
    }

    /// The notch becomes the stretched notch and listens.
    private func startListening() {
        guard !model.listening else { return }
        listener.flush() // words from a moment ago go off before this recording takes over
        withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
            model.listening = true
            model.micLevel = 0
        }
        if !model.isOpen { open(takingKeys: false) }
        let model = model
        Task { [listener] in
            if let problem = await listener.start(level: { model.micLevel = $0 }) {
                notchLog.error("listening failed: \(problem, privacy: .public)")
                self.glow.hide()
                self.follow?.invalidate()
                withAnimation(.spring(duration: 0.4)) {
                    model.listening = false
                    model.hint = problem
                }
            }
        }
    }

    /// While you talk: circling something and moving on takes a screenshot with your pointer's path on it (at most 5).
    private func followPointer() {
        guard let gesture = trail.add(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime) else { return }
        shoot(gesture)
    }

    private func shoot(_ gesture: [CGPoint] = []) {
        guard shots.count < 5, let place = Screen.underPointer() else { return }
        shots.append(Task { await Screen.shot(of: place, trail: gesture) })
    }

    /// You let go: what you said is sent like a typed question, with the screenshots. Nothing said: the notch closes.
    func stopListening() {
        guard model.listening else { return }
        follow?.invalidate()
        follow = nil
        glow.hide()
        if let gesture = trail.finish() { shoot(gesture) } // the thing you were still pointing at
        if shots.isEmpty { shoot() }                       // no gesture: Bloub still sees the screen once
        let pending = shots
        shots = []
        listener.stop { [weak self] said, heardSound in
            guard let self else { return }
            notchLog.notice("heard \(said.count) characters")
            withAnimation(.spring(duration: 0.4)) {
                self.model.listening = false
                self.model.sending = !said.isEmpty // no flash of the big card while the screenshots arrive
                if said.isEmpty { // stay open and say why
                    self.model.hint = heardSound ? "Bloub didn't catch that. Hold Option and Command and try again."
                                                 : "Bloub couldn't hear you."
                    self.model.micTrouble = !heardSound
                }
            }
            if !said.isEmpty {
                self.model.text = said
                Task {
                    var images: [Data] = []
                    for shot in pending { if let image = await shot.value { images.append(image) } }
                    self.model.send(images: images)
                }
            }
        }
    }

    #if DEBUG
    /// For pictures (`-notchShot listening|thinking`): no microphone, no real Claude.
    func debugShot(_ what: String) {
        if what == "news" || what == "ask" { // with -autonomyDemo: he brings you something, or asks you
            open(takingKeys: false)
            model.news = Autopilot.shared.items.first { what == "news" || $0.asking }
        } else if what == "question" { // with -connectorDemo -connectorAsk: a tool waits for your OK
            let id = model.store.newChat()
            model.store.ask("Put the meeting points into a new Notion page", in: id, fromNotch: true)
            if CommandLine.arguments.contains("-calendarAsk") { ConnectorsDemo.askEvents(.shared, chat: id) }
            open(takingKeys: false, chat: id) // a picture must not take your typing
            ConnectorsDemo.ask(.shared, chat: id)
        } else if what == "listening" {
            open(takingKeys: false)
            model.listening = true
            model.micLevel = 0.7
        } else {
            open(takingKeys: false)
            model.sending = true // the same stretched notch as while he thinks
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let view = self?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "notch.png"))
            }
            NSApp.terminate(nil)
        }
    }

    /// `-micTest`: records for a moment six times in a row, with taps between, and writes what arrived each time to
    /// `bloub-layout/mic.txt`. Nothing heard is kept or sent. Test mode: no real Claude.
    func micTest() {
        Task { @MainActor in
            let ears = listener // the notch's own, set up ahead as in real use
            try? await Task.sleep(for: .seconds(3))
            var seen: [String] = ["microphone in use before any hold: \(Self.micInUse())"]
            for (n, hold) in [1.5, 1.5, 0.1, 1.5, 0.4, 1.5, 1.5, 1.5].enumerated() {
                let began = ContinuousClock.now
                var chunks = 0
                Task { if let problem = await ears.start(level: { _ in }) { seen.append("\(n) problem: \(problem)") } }
                try? await Task.sleep(for: .seconds(hold))
                chunks = ears.chunks
                if hold < 0.2 { ears.discard() } else { ears.stop { _, _ in } }
                seen.append("\(n) held \(hold)s: \(chunks) chunks after \(ContinuousClock.now - began)")
                try? await Task.sleep(for: .milliseconds(n == 3 ? 150 : 1200)) // one quick second press
            }
            let typing = Listener() // the app's typing box has its own, beside the notch's
            Task { _ = await typing.start(level: { _ in }) }
            try? await Task.sleep(for: .seconds(1.8))
            seen.append("typing box held 1.8s: \(typing.chunks) chunks")
            typing.stop { _, _ in }
            try? await Task.sleep(for: .seconds(3))
            seen.append("microphone in use afterwards: \(Self.micInUse())")
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? seen.joined(separator: "\n").write(to: folder.appending(path: "mic.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// Whether anything on this Mac takes sound in right now: what lights the orange dot.
    private static func micInUse() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    /// For the sidebar's self-test: the chat the open notch shows, and a picture of it.
    var debugShown: String { model.isOpen ? model.question ?? "empty" : "closed" }
    var debugView: NSView? { contentView }

    func debugSend(_ text: String) { // lets a test send a question without typing
        model.text = text
        model.send()
    }
    #endif

    /// Bloub brings you something he did on his own: the notch opens on it, unless you are using it.
    func announce(_ item: ActivityItem) {
        guard !model.isOpen else { return }
        open(takingKeys: false)
        model.news = item
    }

    var onOpenActivity: () -> Void = {}

    /// From the left-edge sidebar: the notch opens on that chat's last question and answer, ready for your reply.
    func show(chat: UUID) {
        open(chat: chat)
        model.store.setUnread(chat, false)
    }

    private func open(takingKeys: Bool = true, chat: UUID? = nil) {
        ignoresMouseEvents = false
        if takingKeys { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
        model.greetBig = model.closedAt.map { Date.now.timeIntervalSince($0) > 600 } ?? true // away 10 min: big hello
        let chat = chat ?? (model.request == nil ? nil : model.chatID) // a question of the notch's chat still waits: back to it
        model.news = nil
        model.broughtBack = model.store.chat(chat)?.messages.last?.id
        model.chatID = chat // nil: each opening starts fresh; earlier chats wait in the app and the sidebar
        withAnimation(.spring(duration: 0.5, bounce: 0.22)) {
            model.hovering = false
            model.isOpen = true
        }
    }

    func collapse() {
        guard model.isOpen else { return }
        ignoresMouseEvents = true
        withAnimation(.spring(duration: 0.35, bounce: 0)) {
            model.isOpen = false
        } completion: { [weak self] in
            guard let self, !self.model.isOpen else { return }
            model.closedAt = .now
            orderOut(nil) // hands the keyboard back to the app you were using
            orderFrontRegardless()
        }
    }

    /// Closed: a click on the notch opens it, and the notch grows a little (with a soft tick on Force Touch trackpads)
    /// while the pointer is over it. Open: a click anywhere outside the bar closes it.
    private func installMouseWatchers() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        _ = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            #if DEBUG
            if SidebarDemo.selfTest { return }
            #endif
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.model.isOpen {
                    self.collapse()
                } else if event.type == .leftMouseDown, self.notchArea.contains(NSEvent.mouseLocation) {
                    notchLog.notice("notch clicked")
                    self.open()
                }
            }
        }
        _ = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, model.isOpen else { return event }
            if event.window !== self || !barRect.contains(event.locationInWindow) { // somewhere else, or our empty part
                collapse()
                return event.window === self ? nil : event
            }
            return event
        }
        _ = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
    }

    /// The visible bar, in window points (origin bottom left).
    private var barRect: CGRect {
        let size = model.barSize
        return CGRect(x: (frame.width - size.width) / 2, y: frame.height - size.height, width: size.width, height: size.height)
    }

    private func updateHover() {
        let over = !model.isOpen && notchArea.contains(NSEvent.mouseLocation)
        guard over != model.hovering else { return }
        if over { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(.spring(duration: 0.3, bounce: over ? 0.4 : 0)) { model.hovering = over }
    }

    // Without this, macOS pushes borderless windows down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The notch is the gap between the menu bar areas left and right of the camera.
    nonisolated static func notchRect(screen: CGRect, leftArea: CGRect?, rightArea: CGRect?, topInset: CGFloat) -> CGRect {
        guard let leftArea, let rightArea, topInset > 0 else {
            return CGRect(x: screen.midX - 100, y: screen.maxY - 32, width: 200, height: 32) // screen without a notch
        }
        let width = screen.width - leftArea.width - rightArea.width
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - topInset, width: width, height: topInset)
    }
}

@Observable final class NotchModel {
    static let flare: CGFloat = 14       // how far the bent-in shoulders reach out at the top
    static let barWidth: CGFloat = 440
    static let rowHeight: CGFloat = 48   // the typing row
    static let shadowRoom: CGFloat = 24
    static let inset: CGFloat = 20
    static let mascotBox: CGFloat = 40   // Bloub's drawing box; the cloud fills about 84% of its width
    static let hoverGrow: CGFloat = 16   // how much wider the closed notch gets under the pointer
    static let hoverDrop: CGFloat = 5    // and how much taller
    static let pillSide: CGFloat = 50    // talking and thinking: the notch reaches this far past the camera on each side
    static let pillFlare: CGFloat = 6    // then its corners are the real notch's (as DynamicNotchKit draws them)
    static let pillRadius: CGFloat = 14

    let notch: CGSize
    let maxHeight: CGFloat // the open bar never gets taller than 40% of the screen
    var isOpen = false
    var hovering = false
    var barSize = CGSize.zero // the visible bar, measured by the view
    var listening = false     // you hold Option and Command and talk
    var micLevel = 0.0        // how loud you are while talking, 0 to 1
    var sending = false       // between your words and his thinking (the screenshot): the notch stays stretched
    var hint: String?         // shown in the typing row instead of "Ask Bloub", for example when talking can't start
    var micTrouble = false    // the microphone heard nothing: offer to choose another one
    var text = ""
    let store: ChatStore
    var chatID: UUID? // the chat this opening of the notch belongs to; nil until you ask something
    var news: ActivityItem? // what Bloub brought you on his own
    var onAnswer: (String, UUID) -> Void = { _, _ in } // your answer to the question he brought
    var broughtBack: UUID? // the newest message of a chat picked in the sidebar: it is there at once, not typed out
    var lastTyped = Date.distantPast
    var closedAt: Date?
    var greetBig = true
    var mascotCenter = CGPoint.zero // in screen points, for the eyes to aim from

    init(notch: CGSize, maxHeight: CGFloat, store: ChatStore) {
        self.notch = notch
        self.maxHeight = maxHeight
        self.store = store
    }

    // The notch shows the last question and answer of its chat, from the shared store.
    var question: String? { store.chat(chatID)?.messages.last { $0.role == .user }?.text }
    var answer: String? {
        guard let last = store.chat(chatID)?.messages.last, last.role == .assistant else { return nil }
        return last.text
    }
    var thinking: Bool { store.isThinking(chatID) }
    /// A connector's tool waiting for your OK in this chat.
    var request: ConnectorStore.Request? { store.connectors.requests.first { $0.chat == chatID } }
    /// The answer shown was there before this opening.
    var answerIsOld: Bool { broughtBack != nil && store.chat(chatID)?.messages.last?.id == broughtBack }
    /// The answer just arrived: Bloub reacts to it instead of greeting.
    var answeredRecently: Bool {
        guard let last = store.chat(chatID)?.messages.last, last.role == .assistant else { return false }
        return Date.now.timeIntervalSince(last.date) < 1.5
    }

    var bandHeight: CGFloat { notch.height + 6 } // the black strip at the top, where Bloub sits

    /// Bloub's home spot in the bar (points from its top left). He looks from here.
    var home: CGPoint { CGPoint(x: Self.inset - 3 + 0.53 * Self.mascotBox, y: (bandHeight - Self.mascotBox) / 2 + 0.45 * Self.mascotBox) }

    /// How far right Bloub may zoom inside the bar.
    var maxRight: CGFloat { Self.barWidth - 12 - (Self.inset - 3) - Self.mascotBox }

    /// Sideways positions where the camera would hide Bloub, unless he is below it.
    var hidden: ClosedRange<CGFloat> {
        let half = 0.42 * Self.mascotBox
        return ((Self.barWidth - notch.width) / 2 - home.x - half)...((Self.barWidth + notch.width) / 2 - home.x + half)
    }

    /// How far Bloub can wander right and still stay left of the camera, which would hide him.
    var maxTravel: CGFloat { max(0, (Self.barWidth - notch.width) / 2 - 6 - Self.mascotBox - (Self.inset - 3)) }

    /// Sends your question with what Bloub sees: the screenshots taken while you talked, or one of the screen now.
    func send(images: [Data]? = nil) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let news, news.asking, self.question == nil { // this answers him, it doesn't start a chat
            if !question.isEmpty { onAnswer(question, news.id) }
            return
        }
        guard !question.isEmpty, !store.isBusy(chatID) else { sending = false; return } // one question at a time, or the answers get mixed up
        let id = chatID ?? store.newChat()
        let place = Screen.underPointer()
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            chatID = id
            text = ""
            hint = nil
            micTrouble = false
            sending = true
        }
        Task {
            var shots = images ?? []
            if images == nil, let place, let shot = await Screen.shot(of: place) { shots = [shot] }
            withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
                store.ask(question, in: id, fromNotch: true, images: shots)
                sending = false
            }
        }
    }
}
