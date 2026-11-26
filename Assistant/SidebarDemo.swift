#if DEBUG
import AppKit

/// Test mode only. `-sidebarChats`: sample chats, to try the left-edge sidebar by hand. `-sidebarShot`: shows the
/// handle, clicks it, presses Escape, locks the list, picks a chat, unlocks, searches and picks again; writes what
/// happened to `bloub-layout/sidebar.txt` with pictures, and quits. Clicks and keys are made inside the app; your
/// pointer is not moved.
enum SidebarDemo {
    /// While the self-test runs, what you do with your pointer elsewhere doesn't close what it opened.
    nonisolated static let selfTest = CommandLine.arguments.contains("-sidebarShot")

    static func seed(_ store: ChatStore) {
        store.deleteAll()
        let samples: [(hoursAgo: Double, question: String, answer: String)] = [
            (0.1, "What is on my screen?", "A slide about your timeline, with three dates and one picture."),
            (0.2, "Plan my week", "## This week\nMonday: finish the slides.\n\n- **Wednesday** morning: rehearse them once with a friend."),
            (0.3, "Disable the button while he answers", "Pass a busy flag to the button and use `.disabled`."),
            (24, "Website uploads", "The upload failed because the file was too large."),
            (25, "Trip planning", "Take the early train; it is cheaper."),
            (72, "AI app icon designs", "I would keep the cloud and drop the gradient."),
            (96, "Reply to the landlord", "Ask for the date in writing."), // enough chats to fill the list's full height
            (120, "Birthday ideas", "A picnic, if the weather holds."),
        ]
        for sample in samples {
            var chat = Chat()
            let date = Date.now - sample.hoursAgo * 3600
            chat.messages = [Message(role: .user, text: sample.question, date: date), Message(role: .assistant, text: sample.answer, date: date)]
            chat.updated = date
            store.debugAdd(chat)
        }
    }

    static func shoot(_ sidebar: EdgeSidebar, _ notch: NotchPanel) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "bloub-layout")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func picture(_ view: NSView?, _ name: String) {
            guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
        }
        func click(_ window: NSWindow?, at point: CGPoint) {
            guard let window else { return }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        func key(_ window: NSWindow?, _ characters: String, _ code: UInt16) {
            guard let window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        /// A point in the list, measured from its top left as in the mockup.
        func clickList(_ x: CGFloat, _ fromTop: CGFloat) {
            click(sidebar.list, at: CGPoint(x: x, y: (sidebar.list?.frame.height ?? 0) - fromTop))
        }
        let searchMiddle = EdgeSidebar.top + 16
        let firstRow = EdgeSidebar.top + EdgeSidebar.searchHeight + EdgeSidebar.dayHeight + EdgeSidebar.gap * 2 + EdgeSidebar.rowHeight / 2
        let secondRow = firstRow + EdgeSidebar.rowHeight + EdgeSidebar.gap
        let lock = EdgeSidebar.width - 30
        Task { @MainActor in
            var seen: [String] = []
            @MainActor func wait(_ seconds: Double = 1) async { try? await Task.sleep(for: .seconds(seconds)) }
            @MainActor func note(_ step: String) { seen.append("\(step): list \(sidebar.list == nil ? "closed" : "open"), notch \(notch.debugShown)") }
            @MainActor func open() async {
                sidebar.showHandle()
                await wait(0.5)
                click(sidebar.handle, at: CGPoint(x: 7, y: 52))
                await wait()
            }
            await wait()
            sidebar.showHandle()
            await wait()
            seen.append("handle \(sidebar.handle.map { "\($0.frame)" } ?? "none")")
            picture(sidebar.handle?.contentView, "sidebar-handle")
            click(sidebar.handle, at: CGPoint(x: 7, y: 52))
            await wait()
            seen.append("list \(sidebar.list.map { "\($0.frame)" } ?? "none"), handle \(sidebar.handle == nil ? "gone" : "still there")")
            picture(sidebar.list?.contentView, "sidebar-list")
            key(sidebar.list, "\u{1b}", 53)
            await wait()
            note("1 Escape")
            await open()
            clickList(lock, searchMiddle)
            await wait(0.5)
            clickList(70, secondRow)
            await wait(2)
            note("2 locked, picked the second chat")
            picture(sidebar.list?.contentView, "sidebar-locked")
            picture(notch.debugView, "sidebar-notch")
            key(sidebar.list, "\u{1b}", 53)
            await wait(0.5)
            note("3 Escape while locked")
            click(notch.debugView?.window, at: CGPoint(x: 5, y: 5)) // elsewhere in Bloub
            await wait()
            note("4 click elsewhere while locked")
            clickList(lock, searchMiddle) // unlock
            await wait(0.5)
            clickList(70, searchMiddle)
            await wait(0.5)
            for (letter, code) in [("w", 13), ("e", 14), ("e", 14), ("k", 40)] { key(sidebar.list, letter, UInt16(code)) }
            await wait()
            note("5 unlocked, typed week")
            picture(sidebar.list?.contentView, "sidebar-search")
            clickList(70, firstRow)
            await wait(2)
            note("6 picked the result")
            await open()
            picture(sidebar.list?.contentView, "sidebar-reopened")
            click(notch.debugView?.window, at: CGPoint(x: 5, y: 5))
            await wait()
            note("7 opened again, click elsewhere")
            try? seen.joined(separator: "\n").write(to: folder.appending(path: "sidebar.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
