import AppKit
import SwiftTerm
import SwiftUI

/// Self-test: `-typed "/"` starts the typing boxes with this text, for a picture of the "/" menu.
let debugTyped: String = {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: "-typed"), i + 1 < args.count else { return "" }
    return args[i + 1]
}()

/// The big app window. It opens from the Dock icon or the notch's button, never by itself.
final class MainWindow: NSObject, NSWindowDelegate {
    private let store: ChatStore
    private let place = WindowPlace()
    private let overlays = Overlays()
    private let code = CodeSessions(file: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-sessions-\(UUID().uuidString).json")
                                                    : CodeSessions.defaultFile) // test runs never touch your sessions
    private let sidebarPreferences: SidebarPreferences
    private var window: NSWindow?
    private var clicks: Any?

    init(store: ChatStore) {
        self.store = store
        // Test runs share one throwaway file, emptied at each start (a new name per run left a file behind every time).
        let defaults = isTestRun ? UserDefaults(suiteName: "com.notchassistant.sidebar-test")! : .standard
        if isTestRun { defaults.removePersistentDomain(forName: "com.notchassistant.sidebar-test") }
        sidebarPreferences = SidebarPreferences(defaults: defaults)
    }

    /// Shows the window, with `chat` open if given, or with Settings open.
    func flush() { code.flush() } // the app is quitting: sessions waiting for their save go to disk now

    func show(chat: UUID? = nil, settings: Bool = false) {
        if let chat {
            store.selected = chat
            overlays.settings = nil
            overlays.memory = false
        }
        if settings {
            overlays.close() // no menu or dialog left floating over Settings
            overlays.memory = false
            if overlays.settings == nil { overlays.settings = .profile }
        }
        if window == nil { make() }
        #if DEBUG
        if CommandLine.arguments.contains("-quiet") { // pictures: the window opens behind yours, your typing stays where it is
            window?.orderBack(nil)
            if CommandLine.arguments.contains("-tall"), let window { window.setFrame(NSRect(x: window.frame.minX, y: 0, width: window.frame.width, height: 2000), display: true) } // the whole page
            return windowDidResize(Notification(name: NSWindow.didResizeNotification))
        }
        #endif
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        windowDidResize(Notification(name: NSWindow.didResizeNotification)) // also measures the title bar
    }

    private func make() {
        #if DEBUG
        if CommandLine.arguments.contains("-menuCode") { code.openCode = true } // before the window first draws
        #endif
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Bloub"
        w.titleVisibility = .hidden // like Claude: no title, our own row of buttons next to the traffic lights
        w.toolbar = NSToolbar(identifier: "main") // an empty toolbar gives the taller title bar with centred traffic lights
        w.toolbarStyle = .unified
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.minSize = WindowPlace.smallest
        let hosting = NSHostingView(rootView: MainView(store: store, place: place, overlays: overlays,
                                                       code: code, sidebarPreferences: sidebarPreferences))
        hosting.sceneBridgingOptions = [] // SwiftUI adds nothing to the title bar; the row is ours
        w.contentView = hosting
        w.center()
        if !isTestRun { w.setFrameAutosaveName("MainWindow") } // test windows never change your saved window size
        w.delegate = self
        window = w
        place.window = w
        // Right-clicks open our glass menu instead of Apple's. And a click outside an open menu or dialog closes it here,
        // before any view gets it: the clear SwiftUI layer underneath did not close it every time for Ben (25 Nov).
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let window = self.window, let content = window.contentView else { return event }
            guard event.window === window else { self.overlays.closeMenu(); return event } // the notch, another window
            let point = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
            let panel = WindowProbe.frame("overlay") // asked at the click, so it is never out of date
            #if DEBUG
            Self.noteClick(point, panel: panel, open: self.overlays.menu != nil || self.overlays.dialog != nil)
            #endif
            if self.overlays.clickOutside(at: point, panel: panel) { return nil }
            if event.type == .rightMouseDown, self.overlays.rightClick(at: point) { return nil }
            return event
        }
    }

    #if DEBUG
    /// One line per click (`bloub-menu.log` in the temporary folder), so a menu that won't go away can be looked up:
    /// "closed" with a drawn panel means the app closed it and the screen did not.
    private static func noteClick(_ point: CGPoint, panel: CGRect?, open: Bool) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-menu.log")
        let line = Data("\(Date.now.ISO8601Format()) click \(Int(point.x)),\(Int(point.y)) \(open ? "open" : "closed") drawn \(panel.map { "\($0.integral)" } ?? "no")\n".utf8)
        if let file = try? FileHandle(forWritingTo: url) { defer { try? file.close() }; _ = try? file.seekToEnd(); try? file.write(contentsOf: line) }
        else { try? line.write(to: url) }
    }
    #endif

    // Bloub's eyes follow the mouse from the middle of the window.
    func windowDidMove(_ notification: Notification) {
        guard let frame = window?.frame else { return }
        place.center = CGPoint(x: frame.midX, y: frame.midY)
        place.frame = frame
    }

    func windowDidResize(_ notification: Notification) {
        windowDidMove(notification)
        // Where the traffic lights are, from the window's top left, so the row lines up with them exactly.
        if let w = window { place.band = w.frame.height - w.contentLayoutRect.height }
        // Only in a window: full screen hides the traffic lights and reports nonsense for them (1844 pt down).
        if let w = window, !place.fullScreen, !w.styleMask.contains(.fullScreen), let zoom = w.standardWindowButton(.zoomButton) {
            let r = zoom.convert(zoom.bounds, to: nil)
            place.lightsEnd = r.maxX
            place.lightsMiddle = w.frame.height - r.midY
        }
    }

    #if DEBUG
    /// Self-test: goes full screen if asked, then saves a picture of the window and its measurements in the temp
    /// folder `bloub-layout`, and quits.
    func checkLayout(fullScreen: Bool, name: String? = nil) {
        guard let w = window else { return }
        if fullScreen { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { w.toggleFullScreen(nil) } }
        if CommandLine.arguments.contains("-narrow") { // the smallest the window gets
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { w.setFrame(NSRect(origin: w.frame.origin, size: w.minSize), display: true) }
        }
        var wait = name == "codenew" ? 3.2 : name == "browser" ? 3.4 : fullScreen ? 4
            : CommandLine.arguments.contains("-richAnswer") ? 6 : 1.5 // codenew: Bloub has peeked up; rich: typed out; browser: he looks
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-shotAt"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            wait = seconds // a picture caught at this moment, for example halfway through typing
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [place] in
            let name = name ?? (fullScreen ? "full" : "window")
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let frame = w.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                frame.cacheDisplay(in: frame.bounds, to: rep) // the whole window with its title bar
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
            }
            if let popover = NSApp.windows.first(where: { $0 !== w && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }),
               let view = popover.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name)-popover.png"))
            }
            let facts: [String: Any] = ["fullScreen": w.styleMask.contains(.fullScreen), "window": w.contentView?.bounds.height ?? 0,
                                        "searchTop": WindowProbe.top(name: name == "memory" ? "memory-search" : "search") ?? -1,
                                        "layout": place.layoutHeight, "row": place.rowHeight, "band": place.band,
                                        "lightsMiddle": place.lightsMiddle]
            try? JSONSerialization.data(withJSONObject: facts).write(to: folder.appending(path: "\(name).json"))
            Task { // and what is really on the screen: the full-screen toolbar is a separate window on top
                if let screen = w.screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                   let image = await Screen.everything(on: (id, screen.frame)) {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: folder.appending(path: "\(name)-screen.png"))
                }
                NSApp.terminate(nil)
            }
        }
    }
    #endif

    /// Opens the Activity page (the notch's "See it", a banner).
    func showActivity() {
        overlays.page = .activity
        show()
    }

    /// Every Code session, for Bloub on his own.
    var sessionDocs: [HistoryDoc] { code.allDocs() }
    func whenSessionsFinish(_ then: @escaping () -> Void) { code.finished = then }

    #if DEBUG
    /// Code mode self-test: a stand-in Claude in a temporary folder (ask first) writes a note, which the test allows,
    /// then asks to change a file and waits: the picture shows a done change with Undo and an Allow / Don't card.
    func demoCode() {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-code-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("Helo, world!\n".utf8).write(to: folder.appending(path: "hello.txt"))
        let script = ScriptedClaude([
            [["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "common typos hello world"]],
             ["type": "server_tool_use", "id": "s2", "name": "web_fetch", "input": ["url": "https://en.wikipedia.org/wiki/Hello_world"]],
             ["type": "text", "text": "I'll leave you a note, then fix the typo in hello.txt."],
             ["type": "tool_use", "id": "t1", "name": "write_file", "input": ["path": "notes.md", "content": "# Notes\n"]]],
            [["type": "tool_use", "id": "t2", "name": "edit_file", "input": ["path": "hello.txt", "old_text": "Helo", "new_text": "Hello"]]],
            [["type": "text", "text": "Done."]],
        ])
        let task = CodeTask(workspace: Workspace(root: folder), mode: .ask, model: .opus, key: "test", caller: script.call)
        code.openCode = true
        code.terminalOpen = true
        code.adopt(task)
        if CommandLine.arguments.contains("-connectorAsk") { ConnectorsDemo.ask(task.connectors, chat: task.id) } // a tool question in Code
        if CommandLine.arguments.contains("-hoverDots") { overlays.hovered = .session(task.id) } // the row as it looks pointed at
        task.send("Fix the typo in hello.txt and leave me a note.")
        if CommandLine.arguments.contains("-planCard") { // his checklist, for its picture
            task.showPlan([.init(text: "Read hello.txt", state: .done), .init(text: "Fix the typo", state: .working), .init(text: "Leave a note", state: .pending)])
        }
        let args = CommandLine.arguments
        if args.contains("-shellDemo") { // types into your shell like a keyboard: colours, then a full-screen program
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let command = args.contains("-shellTop") ? "top\r" : "printf '\\e[31mred \\e[32mgreen \\e[34mblue\\e[0m\\n'; ls -la; cd /tmp; pwd\r"
                task.terminal.shell.view.send(txt: command)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { // the shell's own picture and text, apart from the window's
                let view = task.terminal.shell.view
                let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "shell-view.png"))
                }
                view.selectAll(nil)
                try? (view.getSelection() ?? "").write(to: folder.appending(path: "shell-view.txt"), atomically: true, encoding: .utf8)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { // allow the first change; leave the second asking
            if let first = task.entries.first(where: { if case .action = $0.kind { true } else { false } }) { task.answer(first.id, yes: true) }
        }
    }

    /// Commands self-test (P5): Bloub runs two commands (one fails), you allow both; the chat shows "Ran 2 commands (1 failed)".
    func demoCommands() {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-commands-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let long = CommandLine.arguments.contains("-askLong") // a long command, left asking: for the picture of the question
        let first = long ? "npm test -- --reporter=dot && node scripts/build.js --target release --minify --sourcemap && "
            + "rm -rf ./dist/cache && cp -R assets dist/assets && echo finished-the-whole-thing" : "ls"
        let script = ScriptedClaude([
            [["type": "text", "text": "I'll check the folder and run the build."],
             ["type": "tool_use", "id": "t1", "name": "run_command", "input": ["command": first]],
             ["type": "tool_use", "id": "t2", "name": "run_command", "input": ["command": "swift build"]]],
            [["type": "text", "text": "The folder is empty and there is nothing to build yet. Want me to start with a Package.swift?"]],
        ])
        let task = CodeTask(workspace: Workspace(root: folder), mode: .ask, model: .opus, key: "test", caller: script.call)
        code.openCode = true
        code.adopt(task)
        task.send("Build this project.")
        if long { return }
        Task { // allows each command as it asks, the way you would
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                for entry in task.entries { if case .action(let a) = entry.kind, a.state == .asking { task.answer(entry.id, yes: true) } }
            }
        }
    }

    /// Browser self-test (P4b): a stand-in Claude opens the page he "built" and looks at it; the terminal is open too,
    /// so both tabs show. He looks again just before the picture, so it shows the "looking" line; the page itself is
    /// also saved on its own (browser-page.jpg), in case the window picture can't draw the web view.
    /// For P4c's pictures (`-layoutBrowser -pageActions`): Bloub opens a page, looks, clicks a plain link, then wants to type into
    /// the search box and waits for your OK. Test mode: no real Claude.
    func demoPageActions() {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-page-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><title>Docs</title>
        <style>body{margin:0;padding:18px 22px;background:#fff;color:#1b1b1b;font:14px -apple-system,sans-serif}nav{display:flex;gap:16px;margin-bottom:26px}
        nav a{color:#4a55d6}h1{font-size:24px;margin:0 0 12px}form{display:flex;gap:8px}input{padding:7px 10px;border:1px solid #c9c9d0;border-radius:8px;width:220px}
        button{padding:7px 14px;border-radius:8px;border:0;background:#1d1d1f;color:#fff}</style></head>
        <body><nav><a href="#work">Work</a><a href="#about">About</a><a href="#contact">Contact</a></nav>
        <h1>Search the docs</h1><form><input type="text" placeholder="Search" aria-label="Search"><button type="submit">Search</button></form></body></html>
        """
        try? Data(page.utf8).write(to: folder.appending(path: "index.html"))
        let script = ScriptedClaude([
            [["type": "text", "text": "I'll open the docs and search them."], ["type": "tool_use", "id": "a", "name": "open_in_browser", "input": ["target": "index.html"]]],
            [["type": "tool_use", "id": "b", "name": "look_at_browser", "input": [:]]],
            [["type": "tool_use", "id": "c", "name": "click", "input": ["element": "2"]]],
            [["type": "tool_use", "id": "d", "name": "look_at_browser", "input": [:]]],
            [["type": "tool_use", "id": "e", "name": "type_text", "input": ["element": "4", "text": "token refresh", "press_enter": "yes"]]],
            [["type": "text", "text": "Done."]],
        ])
        let task = CodeTask(workspace: Workspace(root: folder), mode: .auto, model: .sonnet, key: "test", caller: script.call)
        code.openCode = true
        code.adopt(task)
        task.send("Find the page about token refresh in the docs")
    }

    /// For pictures of the menu (`-menuDemo`, with `-layoutChat` or `-layoutCode`): a few items, one nested, one archived, and
    /// the menu open on one of them. Only ever on test data.
    func demoMenu() {
        guard isTestRun else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [self] in
            if CommandLine.arguments.contains("-menuCode") { // the closing test in Code mode
                let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-menu-code")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let task = CodeTask(workspace: Workspace(root: folder), mode: .auto, model: .sonnet, key: "test",
                                    caller: ScriptedClaude([[["type": "text", "text": "Done."]]]).call)
                code.adopt(task)
                task.send("Look around")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in closeByClicking(.session(task.id), row: nil) }
                return
            }
            if code.openCode, let first = code.current {
                if let fork = code.fork(first) { code.archive(code.fork(fork) ?? fork, true) }
                overlays.open(.session(first.id), at: CGPoint(x: 232, y: 330))
                return
            }
            store.deleteAll()
            let ids = ["Old shopping list", "Website uploads", "Trip planning", "Icon colours", "AI app icon designs"].map { title -> UUID in
                let id = store.newChat()
                store.ask(title, in: id)
                return id
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                store.fork(ids[4])
                store.nest(ids[3], under: ids[4])
                store.archive(ids[0], true)
                store.togglePin(ids[2])
                overlays.open(.chat(ids[1]), at: CGPoint(x: 232, y: 300))
                if CommandLine.arguments.contains("-menuKeys") { pressMenuKeys(on: ids[1]) }
                if CommandLine.arguments.contains("-menuClicks") { overlays.close(); clickRows(ids) }
                if CommandLine.arguments.contains("-menuClose") { overlays.close(); closeByClicking(.chat(ids[1]), row: ids[1]) }
            }
        }
    }

    /// Self-test of the menu's letters (`-menuDemo -menuKeys`): real key presses with the menu open. Writes what happened to
    /// `bloub-layout/menu.json`, then quits.
    private func pressMenuKeys(on id: UUID) {
        Task { @MainActor in
            func pause() async { try? await Task.sleep(for: .milliseconds(700)) }
            guard let window else { NSApp.terminate(nil); return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await pause()
            var seen: [String: String] = [:]
            func press(_ letter: String) async {
                overlays.open(.chat(id), at: CGPoint(x: 232, y: 300))
                await pause()
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter,
                                                    isARepeat: false, keyCode: 0) { NSApp.postEvent(event, atStart: false) }
                }
                await pause()
                let chat = store.chat(id)
                seen[letter] = "pinned \(chat?.pinned == true), unread \(chat?.unread == true), archived \(chat?.archived == true), chats \(store.chats.count), dialog \(overlays.dialog != nil)"
                overlays.close()
            }
            for letter in ["p", "u", "f", "r", "d", "a"] { await press(letter) }
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: seen, options: [.sortedKeys, .prettyPrinted]).write(to: folder.appending(path: "menu.json"))
            NSApp.terminate(nil)
        }
    }

    /// Self-test with real mouse clicks (`-menuDemo -menuClicks`): fork from the menu (opened with the "…" button), then click
    /// other rows. Writes what changed after each click to `bloub-layout/clicks.json`, then quits.
    private func clickRows(_ ids: [UUID]) {
        Task { @MainActor in
            func pause() async { try? await Task.sleep(for: .milliseconds(800)) }
            guard let window, let content = window.contentView else { NSApp.terminate(nil); return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await pause()
            var seen: [String] = []
            func click(_ point: CGPoint) async { // top-left points, as the sidebar reports them
                let place = CGPoint(x: point.x, y: content.bounds.height - point.y)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
                await pause()
            }
            func note(_ step: String) {
                let selected = store.selected.flatMap { store.chat($0)?.title } ?? "none"
                seen.append("\(step): chats \(store.chats.count), pinned \(store.chats.filter(\.pinned).map(\.title).sorted()), selected \(selected), menu \(overlays.menu != nil)")
            }
            func row(_ id: UUID) async { if let f = RowFrames.all[id] { await click(CGPoint(x: f.minX + 60, y: f.midY)) } else { seen.append("row not found") } }
            func state() -> String { "\(store.chats.count)/\(store.chats.filter(\.pinned).count)/\(store.chats.filter(\.archived).count)/\(store.chats.filter(\.unread).count)" }
            func rightClick(_ id: UUID) async {
                guard let f = RowFrames.all[id] else { return }
                overlays.hovered = .chat(id); await pause()
                let place = CGPoint(x: f.minX + 90, y: content.bounds.height - f.midY)
                for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
                await pause()
            }
            seen.append("start (chats/pinned/archived/unread) \(state())")
            await rightClick(ids[1])
            seen.append("right-click opens the menu: \(overlays.menu != nil)")
            if let at = overlays.menu?.at { await click(CGPoint(x: at.x + 60, y: at.y + 6 + 16 + 3 * 33)) }
            seen.append("Fork chosen: \(state()) menu \(overlays.menu != nil)")
            for id in store.chats.map(\.id) {
                guard let f = RowFrames.all[id], store.chat(id) != nil else { continue }
                for (place, x) in [("left edge", f.minX + 2), ("inside", f.minX + 40), ("middle", f.midX), ("near dots", f.maxX - 36)] {
                    let before = state()
                    await click(CGPoint(x: x, y: f.midY))
                    if state() != before || overlays.menu != nil { seen.append("CHANGED by \(place) of \(store.chat(id)?.title ?? "?"): \(before) -> \(state()) menu \(overlays.menu != nil)"); overlays.close(); await pause() }
                }
            }
            // where the menu was, after it closed
            await rightClick(ids[3])
            let at = overlays.menu?.at ?? .zero
            overlays.close(); await pause()
            for row in 0..<4 { let before = state(); await click(CGPoint(x: at.x + 40, y: at.y + 22 + CGFloat(row) * 33)); if state() != before { seen.append("CHANGED where menu item \(row) was: \(before) -> \(state())") } }
            // a closed delete question must not leave a button behind: click all over the middle of the window afterwards
            overlays.ask(.deleteChat(ids[2])); await pause()
            overlays.close(); await pause()
            let count = store.chats.count
            for dy in [-20.0, 10, 40, 60] { for dx in [-110.0, -50, 20, 60, 110] { await click(CGPoint(x: content.bounds.midX + dx, y: content.bounds.midY + dy)) } }
            seen.append("after a cancelled delete, clicking the middle: chats \(count) -> \(store.chats.count)")
            seen.append("end \(state())")
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? seen.joined(separator: "\n").write(to: folder.appending(path: "clicks.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// Self-test (`-menuDemo -menuClose`, add `-menuCode` for Code mode): clicks outside an open menu and dialog must close
    /// them, clicks on them must not. Writes one line per try to `bloub-layout/close.txt` and a picture of the open menu
    /// (`close.png`), then quits. Needs no focus: the window's own click watcher is what is tested.
    private func closeByClicking(_ target: Overlays.Target, row: UUID?) {
        Task { @MainActor in
            func pause() async { try? await Task.sleep(for: .milliseconds(700)) }
            guard let window, let content = window.contentView else { NSApp.terminate(nil); return }
            let size = content.bounds.size, at = CGPoint(x: 262, y: 320)
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var seen: [String] = []
            func event(_ type: NSEvent.EventType, _ point: CGPoint) { // top-left points
                if let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
            }
            func click(_ point: CGPoint, right: Bool = false) async {
                event(right ? .rightMouseDown : .leftMouseDown, point)
                event(right ? .rightMouseUp : .leftMouseUp, point)
                await pause()
            }
            func expect(_ name: String, open: Bool) {
                let isOpen = overlays.menu != nil || overlays.dialog != nil
                let shown = WindowProbe.frame("overlay") != nil // the state alone once said "closed" while you still saw it
                seen.append("\(isOpen == open && shown == open ? "ok   " : "WRONG") \(name): \(isOpen ? "open" : "closed"), \(shown ? "on screen" : "not on screen")")
            }
            if let row, let frame = RowFrames.all[row] {
                overlays.hovered = target; await pause()
                await click(CGPoint(x: frame.maxX - 12, y: frame.midY))
                expect("the dots open it", open: true)
                await click(CGPoint(x: frame.maxX - 12, y: frame.midY))
                expect("the same dots again", open: false)
            }
            let main = size.width * 0.65
            if CommandLine.arguments.contains("-menuFork") { // Ben, 25 Nov: after a fork the menu has to close again
                func ids() -> [UUID] { code.openCode ? code.all.map(\.id) : store.chats.map(\.id) }
                let before = Set(ids())
                overlays.close(); await pause()
                overlays.open(target, at: at); await pause()
                if let menu = WindowProbe.frame("overlay") { await click(CGPoint(x: menu.minX + 60, y: menu.minY + 6 + 16 + 3 * 33)) }
                let fork = ids().first { !before.contains($0) }
                seen.append("\(fork == nil ? "WRONG" : "ok   ") Fork chosen by click")
                expect("the menu after choosing Fork", open: false)
                for (name, id) in [("the fork", fork), ("the fork again", fork), ("the original", before.first)] {
                    guard let id, let frame = RowFrames.all[id] else { seen.append("WRONG no row for \(name)"); continue }
                    let item: Overlays.Target = code.openCode ? .session(id) : .chat(id)
                    overlays.hovered = item; await pause()
                    await click(CGPoint(x: frame.maxX - 20, y: frame.midY))
                    seen.append("menu on \(name) measured: \(WindowProbe.frame("overlay").map { "\($0.integral)" } ?? "NOT MEASURED")")
                    expect("dots on \(name) open it", open: true)
                    await click(CGPoint(x: main, y: size.height / 2))
                    expect("click outside, after a fork, \(name)", open: false)
                    overlays.close(); await pause()
                }
            }
            for (name, point) in [("sidebar rows", CGPoint(x: 90, y: 300)), ("empty sidebar", CGPoint(x: 90, y: size.height - 130)),
                                  ("middle of the main area", CGPoint(x: main, y: size.height / 2)), ("bottom of the main area", CGPoint(x: main, y: size.height - 60)),
                                  ("top bar, main area", CGPoint(x: main, y: 24)), ("top bar, sidebar", CGPoint(x: 230, y: 24)),
                                  ("right edge", CGPoint(x: size.width - 6, y: size.height / 2)), ("top right corner", CGPoint(x: size.width - 20, y: 20))] {
                overlays.close(); await pause()
                overlays.open(target, at: at); await pause()
                await click(point)
                expect("click \(name)", open: false)
            }
            overlays.close(); await pause()
            overlays.open(target, at: at); await pause()
            if let view = content.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "close.png"))
            }
            let menu = WindowProbe.frame("overlay") ?? .zero
            seen.append("menu measured at \(Int(menu.minX)),\(Int(menu.minY)) size \(Int(menu.width))x\(Int(menu.height))")
            for (name, point) in [("its top edge", CGPoint(x: menu.midX, y: menu.minY + 2)), ("its left edge", CGPoint(x: menu.minX + 2, y: menu.midY)),
                                  ("its bottom edge", CGPoint(x: menu.midX, y: menu.maxY - 2))] {
                await click(point)
                expect("click on the menu, \(name)", open: true)
            }
            overlays.hovered = nil // the pointer is not on a row
            await click(CGPoint(x: main, y: size.height / 2), right: true)
            expect("right-click in the main area", open: false)
            if case .chat(let id) = target { overlays.ask(.deleteChat(id)) } else if case .session(let id) = target { overlays.ask(.deleteSession(id)) }
            await pause()
            let dialog = WindowProbe.frame("overlay") ?? .zero
            seen.append("question measured at \(Int(dialog.minX)),\(Int(dialog.minY)) size \(Int(dialog.width))x\(Int(dialog.height))")
            await click(CGPoint(x: dialog.minX + 4, y: dialog.midY))
            expect("click on the delete question", open: true)
            await click(CGPoint(x: 90, y: size.height / 2))
            expect("click outside the delete question", open: false)
            overlays.open(.profile, at: .zero); await pause()
            let profile = WindowProbe.frame("overlay") ?? .zero
            seen.append("profile menu measured at \(Int(profile.minX)),\(Int(profile.minY)) size \(Int(profile.width))x\(Int(profile.height))")
            await click(CGPoint(x: profile.midX, y: profile.minY + 2))
            expect("click on the profile menu", open: true)
            await click(CGPoint(x: main, y: size.height / 2))
            expect("click outside the profile menu", open: false)
            try? seen.joined(separator: "\n").write(to: folder.appending(path: "close.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// Self-test of the typing box (`-enterDemo`, `-enterDemo chat` for the box under a chat): real key presses. It writes what
    /// the box holds and how many chats have messages to `bloub-layout/enter.json`, then quits. Test mode: no real Claude.
    func demoEnter() {
        show()
        if CommandLine.arguments.contains("chat") { store.ask("Hello", in: store.newChat()) } // the box under a chat
        Task { @MainActor in
            func pause() async { try? await Task.sleep(for: .milliseconds(500)) }
            try? await Task.sleep(for: .seconds(2))
            guard let window else { NSApp.terminate(nil); return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await pause()
            var seen: [String: String] = [:]
            var editor: NSTextView? { window.firstResponder as? NSTextView }
            func press(_ flags: NSEvent.ModifierFlags) async {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                                    isARepeat: false, keyCode: 36) { NSApp.postEvent(event, atStart: false) } // through the event queue, like a real key
                }
                await pause()
            }
            func note(_ key: String) { seen[key] = (editor?.string ?? "(no box)").replacingOccurrences(of: "\n", with: "|") + " [messages \(store.chats.flatMap(\.messages).count)]" }
            editor?.insertText("a", replacementRange: editor?.selectedRange() ?? NSRange()); await pause()
            note("1 typed")
            await press(.shift); note("2 shift")
            editor?.insertText("b", replacementRange: editor?.selectedRange() ?? NSRange()); await pause()
            await press(.option); note("3 option")
            await press(.command); note("4 command")
            await press(.control); note("5 control")
            await press([.shift, .command]); note("6 shift+command")
            await press([]); note("7 return")
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: seen, options: [.sortedKeys, .prettyPrinted]).write(to: folder.appending(path: "enter.json"))
            NSApp.terminate(nil)
        }
    }

    /// For the subagent's pictures (`-layoutBrowser -subagentDemo [-subagentAllow]`): Bloub asks to start one; with Allow it
    /// writes a file and reports back. Test mode: no real Claude.
    func demoSubagent() {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-subagent-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = ScriptedClaude([
            [["type": "text", "text": "The release notes are a separate job, so I'd hand them to a subagent."],
             ["type": "tool_use", "id": "a", "name": "start_subagent", "input": ["name": "Write the release notes",
                "task": "Read the changed files in this folder and write release-notes.md: one short line per change, newest first."]]],
            [["type": "tool_use", "id": "b", "name": "write_file", "input": ["path": "release-notes.md", "content": "- Login signs you out when the token expires\n"]]],
            [["type": "text", "text": "I wrote release-notes.md with one line per change."]],
            [["type": "text", "text": "Done: the notes are in release-notes.md."]],
        ])
        let queued = CommandLine.arguments.contains("-queueDemo") // it stays working (its write asks), with messages waiting
        let task = CodeTask(workspace: Workspace(root: folder), mode: queued ? .ask : .auto, model: .opus, key: "test", caller: script.call)
        code.openCode = true
        code.adopt(task)
        task.send("Finish the login fix and write the release notes")
        if queued {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                task.queue("Also mention the logout fix"); task.queue("Keep it short"); task.sendNow(0)
            }
        }
        if CommandLine.arguments.contains("-subagentAllow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let ask = task.entries.last(where: { if case .action(let a) = $0.kind { a.state == .asking } else { false } }) { task.answer(ask.id, yes: true) }
            }
        }
    }

    /// For sub-session pictures (`-layoutBrowser -subSessionDemo propose|inside|report|box`). Test mode: no real Claude.
    func demoSubSession(_ shown: String) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-sub-demo-\(UUID().uuidString)/login-app")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = ScriptedClaude([
            [["type": "text", "text": "The fix is in. The tests are a separate piece of work, so I'd give them their own session."],
             ["type": "tool_use", "id": "p", "name": "propose_sub_session", "input": ["name": "Add login tests",
                "brief": "The login fix is in session.swift: an expired token now signs you out. Write tests for that and run them. Change nothing else."]]],
            [["type": "text", "text": "The tests are running in their own session."]],
        ])
        let second = ScriptedClaude(shown == "report" ? [[["type": "text", "text": "Added two tests for the expired token; both pass."]]]
            : [[["type": "text", "text": "I'll write the test next to the other auth tests."],
                ["type": "tool_use", "id": "w", "name": "write_file", "input": ["path": "SessionTests.swift", "content": "// two tests\n"]]]])
        let other = CommandLine.arguments.contains("-providersDemo") // the picture of a session with another provider
        let task = CodeTask(workspace: Workspace(root: folder), mode: .ask, model: other ? AIModel(.gemini, "your-gemini-model") : .sonnet, key: "test", caller: { body, key, thinking in
            try await (String(decoding: body, as: UTF8.self).contains("Fix the login") ? first : second).call(body, key, thinking)
        })
        code.openCode = true
        code.adopt(task)
        task.send("Fix the login, and make sure it stays fixed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [self] in
            guard let card = task.entries.first(where: { if case .proposal = $0.kind { true } else { false } }) else { return }
            if shown == "box" { overlays.ask(.subSession(task.id)); return }
            guard shown != "propose" else { return }
            code.startProposed(card.id, in: task)
            if shown == "inside" { code.current = code.all.first { $0.origin == task.id } }
        }
    }

    func demoBrowser() {
        if CommandLine.arguments.contains("-pageActions") { demoPageActions(); return }
        if let i = CommandLine.arguments.firstIndex(of: "-subSessionDemo"), i + 1 < CommandLine.arguments.count {
            demoSubSession(CommandLine.arguments[i + 1]); return
        }
        if CommandLine.arguments.contains("-subagentDemo") { demoSubagent(); return }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-browser-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><title>Ben R.</title><link rel="stylesheet" href="styles.css"></head>
        <body><nav><b>Ben R.</b><span>Work</span><span>About</span><span>Contact</span></nav>
        <h1>I build small things<br>that feel big.</h1><p>Student, maker, notch-app builder.</p>
        <section><div><i></i><b>Bloub</b></div><div><i></i><b>Voronda</b></div><div><i></i><b>HALO</b></div></section></body></html>
        """
        let styles = """
        body{margin:0;padding:18px 22px;background:#fdfcf8;color:#1b1b1b;font-family:Georgia,serif}
        nav{display:flex;gap:16px;font:12px -apple-system,sans-serif;margin-bottom:34px}nav b{margin-right:auto}
        h1{font-size:30px;line-height:1.15;margin:0 0 8px}p{font:13px -apple-system,sans-serif;color:#555;margin:0 0 22px}
        section{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;font:12px -apple-system,sans-serif}
        section div{display:flex;flex-direction:column;gap:6px}i{display:block;height:70px;border-radius:8px;background:linear-gradient(135deg,#c9d4f5,#e9d8f2)}
        """
        try? Data(page.utf8).write(to: folder.appending(path: "index.html"))
        try? Data(styles.utf8).write(to: folder.appending(path: "styles.css"))
        let script = ScriptedClaude([
            [["type": "thinking", "thinking": "Ben wants to see the page, so I'll open index.html in the browser rather than describe it.", "signature": "s"],
             ["type": "text", "text": "I'll open the page so you can see it."],
             ["type": "tool_use", "id": "t1", "name": "open_in_browser", "input": ["target": "index.html"]]],
            [["type": "tool_use", "id": "t2", "name": "look_at_browser", "input": [:]]],
            [["type": "thinking", "thinking": "The page loads: header, three project cards. The contact form has no e-mail address yet, so I should mention it.", "signature": "s"],
             ["type": "text", "text": "Here it is, open on the right. The header and your three projects are done; the contact form still needs your e-mail address."]],
        ], pause: CommandLine.arguments.contains("-thinkingLive") ? .seconds(60) : .zero)
        let task = CodeTask(workspace: Workspace(root: folder), mode: .auto, model: .opus, key: "test", caller: script.call)
        code.openCode = true
        code.terminalOpen = true
        code.adopt(task)
        task.send("Build me a simple portfolio page and show it to me.")
        if CommandLine.arguments.contains("-browserFull") { // the browser over everything but the sidebar, for its picture
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [code] in code.browserFull = true }
        }
        if CommandLine.arguments.contains("-typeAddress") { // types a project file into the address bar, then Return
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                func field(in view: NSView) -> NSTextField? {
                    if let f = view as? NSTextField, f.placeholderString == "Address, project file or search"
                        || f.placeholderAttributedString?.string == "Address, project file or search" { return f }
                    return view.subviews.lazy.compactMap(field).first
                }
                guard let window = self?.window, let content = window.contentView, let address = field(in: content) else { return }
                window.makeFirstResponder(address)
                address.currentEditor()?.selectAll(nil)
                if CommandLine.arguments.contains("-clearAddress") { // empties it and clicks away, without Return
                    address.currentEditor()?.deleteBackward(nil)
                    window.makeFirstResponder(nil)
                    return
                }
                address.currentEditor()?.insertText("styles.css")
                address.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.9) {
            Task {
                let (_, picture) = await task.browser.look()
                let out = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout/browser-page.jpg")
                try? picture?.write(to: out)
            }
        }
    }

    /// Memory self-test: sample pages in the test brain, Memory open over the app.
    func demoMemory() {
        Brain.shared.save(MemoryPage(slug: "dog", title: "Ben's dog", summary: "Ben has a dog called Max",
                                     text: "Ben's dog is called Max. He is two years old.", folder: "People"))
        let chat = store.newChat()
        var answers = MemoryPage(slug: "answers", title: "How Ben likes answers", summary: "Short, plain, no jargon",
                                 text: "Ben likes short answers in plain words. See [[Ben's dog]].", folder: "Preferences")
        answers.sources = [MemorySource(kind: .chat, id: chat.uuidString, title: "Dogs and walks", at: .now.addingTimeInterval(-20 * 86400)),
                           MemorySource(kind: .session, id: UUID().uuidString, title: "walk-app: fix login", at: .now.addingTimeInterval(-6 * 86400))]
        Brain.shared.save(answers)
        let project = Brain.project(root: URL(fileURLWithPath: "/Users/demo/walk-app"))
        var build = MemoryPage(slug: "build", title: "How to build and test", summary: "swift test, then open Xcode",
                               text: "Run swift test from the folder root. The app target is built in Xcode.", folder: "Project")
        build.sources = [MemorySource(kind: .session, id: UUID().uuidString, title: "walk-app: add tests", at: .now.addingTimeInterval(-2 * 86400))]
        project.save(build)
        project.save(MemoryPage(slug: "layout", title: "Folder layout", summary: "Sources/ and Tests/", text: "Code in Sources/, tests in Tests/.", folder: "Project"))
        if CommandLine.arguments.contains("-memoryProject") { overlays.select("build", project: "/Users/demo/walk-app") }
        overlays.memory = true
        show()
        if CommandLine.arguments.contains("-askDelete") { overlays.ask(.deleteMemory("dog", project: nil)) } // the confirmation, for its picture
    }

    /// Sidebar self-test: show Chat with its sidebar moved to the right, using isolated test preferences.
    func demoSidebar() {
        sidebarPreferences.position = .right
    }

    func demoCustomize() {
        code.openCode = true
        overlays.customize = true
        show()
        scrollForPicture()
    }

    private func scrollForPicture() { // pictures further down a page: -scroll 700
        let args = CommandLine.arguments
        if isTestRun, let i = args.firstIndex(of: "-scroll"), args.indices.contains(i + 1), let y = Double(args[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
                guard let content = self?.window?.contentView,
                      let page = scrolls(content).max(by: { $0.frame.width < $1.frame.width }) else { return } // the page, not the sidebar
                let end = max(0, (page.documentView?.frame.height ?? 0) - page.contentView.bounds.height)
                page.contentView.scroll(to: NSPoint(x: 0, y: min(y, end)))
                page.reflectScrolledClipView(page.contentView)
            }
        }
    }

    func demoActivity() {
        showActivity()
        if CommandLine.arguments.contains("-todoDemo") { // the To-do page with made-up items, for its picture
            var settings = Autopilot.shared.settings
            settings.on = true
            Autopilot.shared.debugSeed([], settings: settings)
            overlays.page = .todo
        }
        scrollForPicture()
    }

    func demoSettings(_ page: SettingsPage) {
        overlays.settings = page
        show()
        if isTestRun, CommandLine.arguments.contains("-askAllowAll"), let first = ConnectorStore.shared.all.first { overlays.ask(.allowAll(first.id)) } // its confirmation
        scrollForPicture()
    }

    func demoSidebarSettings() {
        overlays.settings = .sidebar
        show()
    }

    /// Crash self-test (Ben, 24 Nov: moving the sidebar crashed): flips the side four times the way the Side switch
    /// does, with its spring, then quits. A crash ends the run with an error instead of exit 0.
    func demoFlipSidebar() {
        if CommandLine.arguments.contains("-onChat") { show() } else { demoSidebarSettings() }
        for (i, side) in [SidebarPosition.right, .left, .right, .left].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 0.9) { [sidebarPreferences] in
                withAnimation(.spring(duration: 0.4, bounce: 0.25)) { sidebarPreferences.position = side }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { NSApp.terminate(nil) }
    }

    /// Crash self-test: drags the sidebar's edge wider and narrower in small steps, on the left and then on the right.
    func demoDragSidebar() {
        show()
        func split(_ view: NSView?) -> NSSplitView? {
            guard let view else { return nil }
            if let found = view as? NSSplitView { return found }
            return view.subviews.lazy.compactMap { split($0) }.first
        }
        var t = 1.0
        let sides: [SidebarPosition] = CommandLine.arguments.contains("-leftOnly") ? [.left]
            : CommandLine.arguments.contains("-rightOnly") ? [.right] : [.left, .right]
        for side in sides {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [sidebarPreferences] in sidebarPreferences.position = side }
            t += 0.5
            for x in Array(stride(from: 290.0, through: 400, by: 6)) + Array(stride(from: 400.0, through: 290, by: -6)) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                    guard let view = split(self?.window?.contentView) else { return }
                    let at = side == .left ? x : view.bounds.width - x // the divider sits on the sidebar's inner edge
                    view.setPosition(at, ofDividerAt: 0)
                }
                t += 0.03
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 1) { NSApp.terminate(nil) }
    }

    /// Code self-test of the new-session screen: a folder chosen, nothing started.
    func demoNewSession() {
        code.openCode = true
        code.folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "Bloub-Test")
    }
    #endif

    // Full screen hides the traffic lights, so the row moves to the left edge.
    // Full screen has no toolbar at all: a hidden one slid in at the top edge and pushed everything down.
    func windowWillEnterFullScreen(_ notification: Notification) {
        place.fullScreen = true
        window?.toolbar = nil
    }

    // In full screen macOS draws the toolbar as its own window on top, which covered our row. Hidden until you move
    // the pointer to the top edge (as Safari does), the row takes its place.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = [])
        -> NSApplication.PresentationOptions {
        proposedOptions.union(.autoHideToolbar)
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        place.fullScreen = false
        window?.toolbar = NSToolbar(identifier: "main")
    }

    // Answers that arrive while the window is not in front count as unread.
    func windowDidBecomeKey(_ notification: Notification) { store.appFocused = true }
    func windowDidResignKey(_ notification: Notification) {
        store.appFocused = false
        overlays.closeMenu() // a click on the desktop or in another app also puts the menu away
    }
}

/// Where the window is on screen, for Bloub's eyes.
@Observable final class WindowPlace {
    var center = CGPoint.zero
    var frame = CGRect.zero // the window on screen, for floating Bloub's eyes
    var lightsEnd: CGFloat = 70     // the traffic lights' right edge and their middle from the top, measured
    var lightsMiddle: CGFloat = 26
    var band: CGFloat = 52          // the title bar's height: everything above the content
    var layoutHeight: CGFloat = 0   // how tall the window's content actually laid out, for the self-test
    /// Centred on the traffic lights in a window; in full screen there are none, so a compact row like Claude's.
    var rowHeight: CGFloat { fullScreen ? 40 : lightsMiddle * 2 }
    var fullScreen = false
    @ObservationIgnored weak var window: NSWindow? // Code mode widens it when a column opens
    static let smallest = NSSize(width: 640, height: 420)
}

/// The chats you opened, like a browser's history: back and forward step through it. nil is a new, empty chat.
struct History {
    private(set) var stack: [UUID?] = [nil]
    private(set) var index = 0

    /// Opening a chat drops anything you could still go forward to, as in a browser.
    mutating func visit(_ id: UUID?) {
        guard id != stack[index] else { return }
        stack.removeSubrange((index + 1)...)
        stack.append(id)
        index += 1
    }

    /// One step back (-1) or forward (+1), skipping chats that no longer exist. Nil if there is nowhere to go.
    mutating func step(_ by: Int, exists: (UUID) -> Bool) -> UUID?? {
        var i = index + by
        while stack.indices.contains(i) {
            if let id = stack[i], !exists(id) { i += by; continue }
            index = i
            return .some(stack[i])
        }
        return nil
    }

    func can(_ by: Int, exists: (UUID) -> Bool) -> Bool {
        var copy = self
        return copy.step(by, exists: exists) != nil
    }
}

enum AppMode: String, CaseIterable { case chat = "Chat", code = "Code" }

/// Like Claude: Chat or Code at the top left, your chats below, your profile at the bottom; the open chat on the right.
struct MainView: View {
    @Bindable var store: ChatStore
    let place: WindowPlace
    let overlays: Overlays
    let code: CodeSessions
    @Bindable var sidebarPreferences: SidebarPreferences
    @State private var mode = AppMode.chat
    @State private var columns: NavigationSplitViewVisibility = CommandLine.arguments.contains("-hideSidebar") ? .detailOnly : .all // self-test: header room
    @State private var sidebarWidth: CGFloat = 250
    @State private var history = History()
    /// Narrowest sidebar: the title row (traffic lights, three buttons, Chat/Code) and "New chat" still fit.
    static let sidebarMin: CGFloat = 290

    var body: some View {
        ZStack {
            split
                .overlay(alignment: .topLeading) { titleRow } // an overlay takes no room, so it can't push the layout
                .overlay(alignment: .topTrailing) {
                    if sidebarPreferences.position == .right { rightModePicker }
                }
            if overlays.settings == nil && !overlays.memory && overlays.page == nil { FloatingBloub(place: place) } // over everything but the menus
            OverlayLayer(store: store, code: code, overlays: overlays)
        }
        .onChange(of: store.selected) { history.visit(store.selected) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { place.layoutHeight = $0 }
        .onAppear {
            if code.openCode { mode = .code } // the Code self-tests start in Code mode
            Budget.shared.chats = store
            let slash = SlashActions.shared
            slash.openSettings = { page in withAnimation(.spring(duration: 0.35)) { overlays.memory = false; overlays.settings = page } }
            slash.openMemory = { withAnimation(.spring(duration: 0.35)) { overlays.settings = nil; overlays.memory = true } }
            slash.setModel = { model in
                SettingsStore.shared.model = model
                if let task = code.current, task.modelChoices.contains(model) { task.model = model }
            }
            slash.models = { inCode in (inCode ? code.current?.modelChoices : nil) ?? AIModel.all }
            slash.setMode = { SettingsStore.shared.approval = $0; code.current?.mode = $0 }
            slash.toggleBrowser = { if code.current != nil { code.toggle(.browser) } }
            slash.toggleTerminal = { if code.current != nil { code.toggle(.terminal) } }
            slash.addSkill = { overlays.ask(.addSkill, text: "") }
            slash.openConnectors = { withAnimation(.spring(duration: 0.35)) { overlays.customizeTab = .connectors; overlays.customize = true } }
            slash.discuss = { item in withAnimation(.spring(duration: 0.35)) { overlays.page = nil; let id = store.discuss(item); mode = .chat; store.selected = id } }
            overlays.sourceExists = { source in // a fact's source: does that chat or session still exist?
                guard let id = UUID(uuidString: source.id) else { return false }
                return source.kind == .chat ? store.chat(id) != nil : code.all.contains { $0.id == id }
            }
            overlays.openSource = { source in
                guard let id = UUID(uuidString: source.id) else { return }
                withAnimation(.spring(duration: 0.35)) {
                    overlays.memory = false
                    overlays.customize = false
                    if source.kind == .chat { mode = .chat; store.selected = id }
                    else if let task = code.all.first(where: { $0.id == id }) { mode = .code; code.current = task }
                }
            }
            HistoryLink.open = { overlays.openSource($0) } // "Open" on something Bloub looked back at
            code.chatDocs = { store.historyDocs() }
            slash.reviewLink = { link in // shows the review where you are: this session in Code, else this chat (a new one if none)
                withAnimation(.spring(duration: 0.35)) { overlays.settings = nil; overlays.memory = false; overlays.customize = false }
                if mode == .code, let task = code.current { task.reviewSkill(link) }
                else { let id = store.selected ?? store.newChat(); mode = .chat; store.selected = id; store.reviewSkill(link, in: id) }
            }
            Budget.shared.openSettings = { withAnimation(.spring(duration: 0.35)) { overlays.memory = false; overlays.settings = .ai } }
        }
    }

    /// Like Claude's: next to the traffic lights the sidebar button, back and forward; Chat and Code at the sidebar's edge.
    private var titleRow: some View {
        let leading: CGFloat = place.fullScreen ? 12 : place.lightsEnd + 14
        let exists = { (id: UUID) in store.chat(id) != nil }
        return HStack(spacing: 2) {
            Button { withAnimation(.spring(duration: 0.35)) { columns = columns == .detailOnly ? .all : .detailOnly } } label: {
                InkIcon(sidebarPreferences.position == .right ? "sidebar-right" : "sidebar", size: 19)
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .help(columns == .detailOnly ? "Show sidebar (⌃⌘S)" : "Hide sidebar (⌃⌘S)")
            .accessibilityLabel(columns == .detailOnly ? "Show sidebar" : "Hide sidebar")
            Button { go(-1) } label: { InkIcon("chevron-left", size: 17) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!history.can(-1, exists: exists))
                .help("Back")
                .accessibilityLabel("Back")
            Button { go(1) } label: { InkIcon("chevron-right", size: 17) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!history.can(1, exists: exists))
                .help("Forward")
                .accessibilityLabel("Forward")
            if sidebarPreferences.position == .left {
                Spacer(minLength: 12)
                ModeIcons(mode: modeBinding)
            }
        }
        .buttonStyle(TitleIconStyle())
        .frame(width: sidebarPreferences.position == .left
               ? max(170, (columns == .detailOnly ? Self.sidebarMin : sidebarWidth) - leading - 10)
               : 120,
               height: place.rowHeight)
        .padding(.leading, leading)
        .padding(.top, place.fullScreen ? Self.fullScreenTop : 0)
        .animation(.spring(duration: 0.35), value: place.fullScreen)
        .ignoresSafeArea()
    }

    private var modeBinding: Binding<AppMode> {
        Binding(get: { mode }, set: { new in
            withAnimation(.spring(duration: 0.35)) {
                overlays.settings = nil
                overlays.memory = false
                overlays.customize = false
                mode = new
            }
        })
    }

    private var rightModePicker: some View {
        ModeIcons(mode: modeBinding)
            .environment(\.layoutDirection, .leftToRight)
            .buttonStyle(TitleIconStyle())
            .frame(width: max(170, (columns == .detailOnly ? Self.sidebarMin : sidebarWidth) - 12),
                   height: place.rowHeight, alignment: .trailing)
            .padding(.trailing, 12)
            .padding(.top, place.fullScreen ? Self.fullScreenTop : 0)
            .ignoresSafeArea()
    }

    /// In full screen the toolbar hides and each column starts at the very top, so each one leaves room for the row
    /// itself. (Room added around the split view from outside is ignored by its columns.)
    private var rowRoom: CGFloat { place.fullScreen ? place.rowHeight + Self.fullScreenTop : 0 }
    /// With the sidebar hidden, the title row's buttons sit over the top of Code's session header: it leaves them room.
    private var headerRoom: (leading: CGFloat, trailing: CGFloat) {
        guard columns == .detailOnly else { return (0, 0) }
        return sidebarPreferences.position == .left ? (Self.sidebarMin - 10, 0) : (0, 100) // the row's end; Chat/Code on the right
    }

    /// In full screen nothing sits above the row, so it keeps a little room from the screen's top edge (Ben, 24 Nov).
    static let fullScreenTop: CGFloat = 6

    private func go(_ by: Int) {
        guard let id = history.step(by, exists: { store.chat($0) != nil }) else { return }
        withAnimation(.spring(duration: 0.35)) {
            overlays.settings = nil
            overlays.memory = false
            overlays.customize = false
            mode = .chat
            store.selected = id
        }
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Group { // Settings' pages and Memory take the place of your chats, like Claude
                if overlays.memory {
                    MemorySidebar(brain: .shared, overlays: overlays)
                } else if overlays.settings != nil {
                    SettingsSidebar(overlays: overlays)
                } else if mode == .code { // Code has sessions, Chat has chats: never both
                    SessionSidebar(sessions: code, overlays: overlays, preferences: sidebarPreferences)
                } else {
                    Sidebar(store: store, overlays: overlays, mode: $mode, preferences: sidebarPreferences)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(.top, rowRoom)
            .background { if place.fullScreen { SidebarFill() } } // the sidebar's grey behind the row too, not the blue backdrop
            .frame(minWidth: Self.sidebarMin) // the column's own minimum alone didn't stop dragging it narrower
            .navigationSplitViewColumnWidth(min: Self.sidebarMin, ideal: 300, max: 400)
            // Written after the layout pass, and only on a real change: written during it, the title row's new width
            // started another pass while you dragged the sidebar's edge, until AppKit stopped the app (crash, 24 Nov).
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width in
                DispatchQueue.main.async { if abs(sidebarWidth - width) >= 1 { sidebarWidth = width } }
            }
            .toolbar(removing: .sidebarToggle) // ours is in the title row
        } detail: {
            ZStack {
                Backdrop()
                Group {
                    if overlays.activity {
                        ActivityPage(overlays: overlays)
                    } else if overlays.page == .todo {
                        TodoPage(overlays: overlays)
                    } else if overlays.customize {
                        CustomizeView(overlays: overlays)
                    } else if overlays.memory {
                        MemoryPageView(brain: .shared, overlays: overlays)
                    } else if let page = overlays.settings {
                        SettingsView(settings: .shared, chats: store,
                                     sidebarPreferences: sidebarPreferences, page: page, overlays: overlays)
                    } else {
                        switch mode {
                        case .chat: ChatView(store: store)
                        case .code: CodeView(sessions: code, place: place, top: rowRoom, headerRoom: headerRoom)
                        }
                    }
                }
                .padding(.top, mode == .code && overlays.settings == nil && !overlays.memory && overlays.page == nil ? 0 : rowRoom)
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .environment(\.layoutDirection, sidebarPreferences.position == .right ? .rightToLeft : .leftToRight)
        // A new split view for each side: mirroring a live one while it laid itself out crashed the app (24 Nov).
        .id(sidebarPreferences.position)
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
                InkIcon("chevron-up", size: 14)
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
    @State private var text = debugTyped
    @State private var pending: [Attachment] = [] // files waiting to go with your next question
    @State private var refused: String?          // why the last file couldn't be attached
    @State private var dropping = false
    @State private var viewport: CGFloat = 0     // the message area's height, for the room under the newest message
    private let settings = SettingsStore.shared

    var body: some View {
        Group {
            if store.selectedChat?.messages.isEmpty ?? true { // a new chat: the home screen, typing box in the middle
                ChatHome(store: store, text: $text, send: send, files: files)
            } else {
                conversation
            }
        }
        .acceptsAttachments(dropping: $dropping, urls: addFiles, image: addImage)
        .background(PasteCatcher(image: addImage))
        .onAppear { if text.isEmpty { text = store.draft(store.selected) } }
        .onChange(of: text) { store.setDraft(store.selected, text) } // your unsent words stay with this chat
        .onChange(of: store.selected) { text = store.draft(store.selected); pending = []; refused = nil }
        #if DEBUG
        .onAppear { if !Self.debugFiles.isEmpty { addFiles(Self.debugFiles); Self.debugFiles = [] } }
        #endif
    }

    #if DEBUG
    static var debugFiles: [URL] = [] // the -attachDemo self-test puts files in the typing row
    #endif

    /// The + and the files waiting to go, for the typing row and the home box.
    private var files: TypingFiles {
        TypingFiles(attachments: pending, folder: store.attachmentsFolder, refused: refused,
                    attach: { addFiles(AttachButton.choose()) },
                    remove: { file in
                        store.discard(file)
                        withAnimation(.spring(duration: 0.3)) { pending.removeAll { $0.id == file.id } }
                        refused = nil
                    })
    }

    private func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let result = store.prepare(urls, adding: pending, in: store.selected)
        withAnimation(.spring(duration: 0.3)) { pending = result.attachments }
        refused = result.refused
    }

    private func addImage(_ image: NSImage) {
        let result = store.prepare(image, adding: pending, in: store.selected)
        withAnimation(.spring(duration: 0.3)) { pending = result.attachments }
        refused = result.refused
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            if let chat = store.selectedChat, !chat.messages.isEmpty {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            let home = store.isThinking(chat.id) ? nil : chat.messages.last { $0.role == .assistant }?.id
                            ForEach(chat.messages) { message in
                                let busy = store.isBusy(chat.id)
                                let last = message.id == chat.messages.last?.id
                                let lastQuestion = message.id == chat.messages.last { $0.role == .user }?.id
                                MessageRow(message: message, fresh: message.id == store.freshAnswer && !store.typedOut.contains(message.id),
                                           home: message.id == home,
                                           latest: (last || lastQuestion) && !busy,
                                           regenerate: last && message.role == .assistant && !busy ? { store.regenerate(chat.id) } : nil,
                                           edit: lastQuestion && !busy ? {
                                               if let back = store.takeBack(chat.id) { text = back.question; pending = back.attachments }
                                           } : nil,
                                           folder: store.attachmentsFolder, skills: chat.skills ?? [],
                                           onTyped: { store.markTyped(message.id) },
                                           answer: { store.answerQuestion(chat.id, message: message.id, with: $0) },
                                           resolve: { store.resolveReview(chat.id, message: message.id, $0) })
                                    .id(message.id)
                                    .transition(.modifier(active: Settle(progress: 0, anchor: .bottom, rise: 16),
                                                          identity: Settle(progress: 1, anchor: .bottom, rise: 16)))
                            }
                            let questions = store.connectors.requests.filter { $0.chat == chat.id } // tools waiting for your OK
                            if store.isThinking(chat.id) {
                                if let steps = store.liveSteps[chat.id], !steps.isEmpty { // what he's doing on the web, as it happens
                                    WebSteps(steps: steps, live: true).padding(.leading, MessageRow.gutter)
                                }
                                if questions.isEmpty {
                                    ThinkingDots(ink: .primary) // floating Bloub sits beside the dots while he thinks
                                        .background(WindowProbe(name: "home"))
                                        .padding(.leading, MessageRow.gutter)
                                        .id("thinking")
                                }
                            }
                            ForEach(questions) { request in
                                ToolRequestCard(request: request, store: store.connectors)
                                    .background { if store.isThinking(chat.id) { WindowProbe(name: "home") } } // he waits beside it
                                    .padding(.leading, MessageRow.gutter)
                                    .id(request.id)
                            }
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                        .padding(.bottom, viewport * 0.7) // room under the newest message: your question can sit at the top (Ben, 24 Nov)
                        .frame(maxWidth: .infinity)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
                    .onChange(of: chat.messages.count) {
                        // Your question goes to the top, the answer writes itself below it, like Claude's.
                        guard let last = chat.messages.last, last.role == .user else { return }
                        withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(last.id, anchor: .top) }
                    }
                    .onChange(of: store.connectors.requests.first { $0.chat == chat.id }?.id, initial: true) { _, id in // the question comes into view
                        guard let id else { return }
                        Task {
                            try? await Task.sleep(for: .milliseconds(250)) // once its row is there, also when you open the chat
                            withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(id, anchor: .bottom) }
                        }
                    }
                }
            }
            input
        }
    }

    private var input: some View {
        VStack(spacing: 0) {
            TypingRow(text: $text, prompt: "Ask Bloub", busy: store.isBusy(store.selected), here: store.selectedChat?.skills ?? [], send: send,
                      stop: { if let id = store.selected { store.stop(id) } }, files: files,
                      queue: { if let id = store.selected { store.queue($0, in: id) } },
                      queued: store.selected.flatMap { store.queued[$0] } ?? [],
                      unqueue: { if let id = store.selected { store.unqueue($0, in: id) } },
                      sendNow: { if let id = store.selected { store.sendNow($0, in: id) } },
                      plug: store.plug(store.selected))
            HStack(spacing: 12) { // under the typing row, like Code mode: your plan's usage, then model, effort, how full the memory is
                PlanUsageLine()
                Spacer()
                ModelMenu(model: settings.model) { settings.model = $0 }
                if settings.model.isClaude { Text(settings.model == .sonnet ? "High" : "Medium").foregroundStyle(.secondary) } // the effort each Claude model answers with
                UsageRing(budget: .shared, memory: store.contextUsed(store.selected))
            }
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .frame(maxWidth: 720)
            .padding(.horizontal, 40)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
    }

    private func send() {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty || !pending.isEmpty, !store.isBusy(store.selected) else { return } // one question at a time
        let id = store.selected ?? store.newChat()
        let attachments = pending
        if store.selected == nil { store.keepHomeSwitches(in: id) }
        store.setDraft(store.selected, "") // sent: the draft of where you were (the home screen, or this chat) is gone
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            store.selected = id
            store.ask(question.isEmpty ? "Have a look at this." : question, in: id, attachments: attachments)
            text = ""
            pending = []
            refused = nil
        }
    }
}

struct MessageRow: View {
    /// "0.4 cents" below a cent, "$0.12" above.
    static func price(_ dollars: Double) -> String {
        dollars < 0.01 ? String(format: "%.1f cents", dollars * 100) : String(format: "$%.2f", dollars)
    }

    let message: Message
    let fresh: Bool // the answer that just arrived types itself out; older ones are simply there
    var home = false // floating Bloub sits beside this answer
    var latest = false // your last question or Bloub's last answer: its buttons always show, older ones when pointed at
    var regenerate: (() -> Void)? = nil // only on the last answer, when Bloub isn't busy
    var edit: (() -> Void)? = nil       // only on your last question, when Bloub isn't busy
    var folder: URL? = nil              // where attached files are kept, to show them above your question
    var skills: [Skill] = []            // skills installed only for this chat: lit up when you used one
    var onTyped: (() -> Void)? = nil                     // the answer finished typing itself out
    var answer: ((String) -> Void)? = nil                // your click on a question Bloub asked
    var resolve: ((ChatStore.SkillChoice) -> Void)? = nil // your answer about a skill he found
    @State private var hovering = false
    @State private var typed = false // the answer has finished typing itself out
    /// Room left of Bloub's answers, where he sits.
    static let gutter: CGFloat = 44

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                if let attachments = message.attachments, !attachments.isEmpty, let folder { // your files, above your question
                    HStack(alignment: .bottom, spacing: 8) {
                        Spacer(minLength: 80)
                        ForEach(attachments) { AttachmentChip(attachment: $0, folder: folder, big: true) }
                    }
                    .padding(.bottom, 4)
                }
                HStack {
                    Spacer(minLength: 80)
                    SentText(text: message.text, here: skills)
                        .font(.system(size: 17))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                HStack(spacing: 2) {
                    if let edit {
                        Button(action: edit) { Label("Edit", ink: "edit", size: 14) }
                            .buttonStyle(MessageActionStyle())
                            .help("Change this question and ask again")
                    }
                    CopyButton(text: message.text, iconOnly: true)
                }
                .opacity(latest || hovering ? 1 : 0)
            }
            .onHover { hovering = $0 }
        case .assistant where message.review != nil: // a skill from GitHub: what the app found, and the question
            SkillReviewView(review: message.review!) { resolve?($0) }
                .padding(.leading, Self.gutter)
        case .assistant where message.ask != nil: // his question, under his words, with quick answers
            QuestionBox(text: message.ask!.text, options: message.ask!.options, answer: message.ask!.answer) { answer?($0) }
                .padding(.leading, Self.gutter)
        case .assistant where message.notice == true: // an error or a refusal: quieter, with what to do next
            VStack(alignment: .leading, spacing: 6) {
                Label(message.text, ink: "warning", size: 19)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                if message.limit == true {
                    Button { Budget.shared.openSettings?() } label: { Label("Change limit", ink: "sliders", size: 14) }
                        .buttonStyle(MessageActionStyle())
                        .padding(.leading, -8)
                } else if let regenerate {
                    Button(action: regenerate) { Label("Try again", ink: "regenerate", size: 14) }
                        .buttonStyle(MessageActionStyle())
                        .padding(.leading, -8)
                }
            }
            .background { if home { WindowProbe(name: "home") } }
            .padding(.leading, Self.gutter)
        case .assistant:
            let settled = !fresh || (typed && message.cost != nil) // sources and buttons wait until the last letter is out
            VStack(alignment: .leading, spacing: 6) {
                if let steps = message.steps, !steps.isEmpty { WebSteps(steps: steps).padding(.bottom, 4) }
                AnswerView(text: message.text, typing: fresh, typed: $typed)
                    .font(.system(size: 17))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                if let sources = message.sources, !sources.isEmpty {
                    SourcesLine(sources: sources).padding(.top, 2).opacity(settled ? 1 : 0).allowsHitTesting(settled)
                }
                if let suggestion = message.suggestion {
                    SkillSuggestionView(id: suggestion).padding(.top, 4).opacity(settled ? 1 : 0).allowsHitTesting(settled)
                }
                HStack(spacing: 2) {
                    if message.stopped == true {
                        Text("Stopped").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 8)
                    }
                    Group {
                        CopyButton(text: message.text)
                        if let regenerate {
                            Button(action: regenerate) { Label("Regenerate", ink: "regenerate", size: 14) }
                                .buttonStyle(MessageActionStyle())
                                .help("Ask again for a new answer")
                        }
                        if let cost = message.cost {
                            Text(Self.price(cost) + (message.searches.map { " · \($0) \($0 == 1 ? "search" : "searches")" } ?? ""))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 8)
                                .help("\(message.inputTokens ?? 0) tokens read, \(message.outputTokens ?? 0) written")
                        }
                    }
                    .opacity(latest || hovering ? 1 : 0)
                }
                .padding(.leading, -8) // the buttons' words line up with the answer
                .opacity(settled ? 1 : 0)
                .allowsHitTesting(settled)
            }
            .animation(.easeOut(duration: 0.25), value: settled)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: typed) { if typed { onTyped?() } }
            .background { if home { WindowProbe(name: "home") } }
            .padding(.leading, Self.gutter)
        }
    }
}

/// How full Claude's memory of this chat is, as a small ring next to the typing row.
struct ContextRing: View {
    let used: Double // 0 to 1
    static let gradient = LinearGradient(colors: [Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1)],
                                         startPoint: .top, endPoint: .bottom)

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.02, min(1, used)))
                .stroke(Self.gradient, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
        .help(String(format: "%.1f%% of Bloub's memory for this chat is used", used * 100))
        .accessibilityLabel(String(format: "Memory %.0f percent used", used * 100))
    }
}

/// Chat or Code as two icons, like Claude's: the chosen one sits on a soft solid tile that slides over.
struct ModeIcons: View {
    @Binding var mode: AppMode
    @Namespace private var tile

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppMode.allCases, id: \.self) { option in
                Button { mode = option } label: {
                    InkIcon(option == .chat ? "chat" : "code", size: 18)
                        .frame(width: 32, height: 26)
                        .background {
                            if mode == option {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.12)) // grey like Claude's, not blue (Ben, 24 Nov)
                                    .matchedGeometryEffect(id: "tile", in: tile)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(mode == option ? .primary : .secondary)
                .keyboardShortcut(option == .chat ? "1" : "2", modifiers: .command)
                .help(option == .chat ? "Chat (⌘1)" : "Code (⌘2)")
                .accessibilityLabel(option.rawValue)
                .accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.05)))
    }
}

/// The title row's icon buttons: quiet until you point at them; greyed out when there is nowhere to go.
struct TitleIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Icon(configuration: configuration) }

    private struct Icon: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(enabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.14 : hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.spring(duration: 0.2), value: hovering)
        }
    }
}

/// An invisible marker: AppKit itself says where it is in the window (SwiftUI's own coordinates inside the split
/// view's columns came back wrong: 289 pt for a field at the top). The self-test reads "search"; floating Bloub reads
/// "home" (beside his latest answer) and "input" (the typing row).
struct WindowProbe: NSViewRepresentable {
    var name = "search"
    private static let markers = NSMapTable<NSString, NSView>.strongToWeakObjects()

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Self.markers.setObject(view, forKey: name as NSString)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { // an old marker on its way out must not take the name back
        if Self.markers.object(forKey: name as NSString) == nil { Self.markers.setObject(view, forKey: name as NSString) }
    }

    /// Where the marker is, in window points from the top left; nil when it isn't on screen.
    static func frame(_ name: String) -> CGRect? {
        guard let marker = markers.object(forKey: name as NSString), let content = marker.window?.contentView else { return nil }
        let r = marker.convert(marker.bounds, to: content)
        return CGRect(x: r.minX, y: content.isFlipped ? r.minY : content.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    static func top(name: String = "search") -> CGFloat? { frame(name)?.minY }
}
