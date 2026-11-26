import AppKit
import SwiftUI

/// The sidebar on the left edge (Ben, 26 Nov): touch the edge and a small handle shows; click it for your latest chats;
/// search them, or pick one and the notch shows it, ready for your reply. Locked, the list stays until you unlock it.
/// It lives on the screen with the notch.
final class EdgeSidebar {
    nonisolated static let width: CGFloat = 232, maxHeight: CGFloat = 504
    nonisolated static let handleSize = CGSize(width: 15, height: 104)
    nonisolated static let rowHeight: CGFloat = 36, dayHeight: CGFloat = 26, gap: CGFloat = 2
    nonisolated static let searchHeight: CGFloat = 36, footHeight: CGFloat = 28
    nonisolated static let top: CGFloat = 48, bottom: CGFloat = 44 // room for the shape's curves and the content's air
    private static let count = 20 // without a search

    private let store: ChatStore
    private let onPick: (UUID) -> Void
    private let onOpenApp: () -> Void
    private let model = Model() // lives as long as Bloub runs: after a restart the list starts unlocked
    private(set) var handle: NSPanel?
    private(set) var list: NSPanel?
    private var watch: Timer? // while the handle shows: has the pointer left the edge?

    init(store: ChatStore, onPick: @escaping (UUID) -> Void, onOpenApp: @escaping () -> Void) {
        self.store = store
        self.onPick = onPick
        self.onOpenApp = onOpenApp
        _ = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        _ = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.pointerMoved()
            return event
        }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        _ = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in // a click in another app
            #if DEBUG
            if SidebarDemo.selfTest { return }
            #endif
            MainActor.assumeIsolated { self?.closeList() }
        }
        _ = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53, let list, event.window === list, !model.locked else { return event } // Escape
                closeList()
                return nil
            }
            if let handle, event.window === handle {
                showList()
                return nil
            }
            if event.window !== list { closeList() } // the notch, the app window
            return event
        }
    }

    private var screen: CGRect { (NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main)?.frame ?? .zero }

    /// The pointer is against the left edge, away from the corners (the Apple menu, hot corners).
    nonisolated static func touches(_ point: CGPoint, screen: CGRect) -> Bool {
        abs(point.x - screen.minX) <= 1 && point.y > screen.minY + 40 && point.y < screen.maxY - 40
    }

    /// The pointer left the edge: the handle goes.
    nonisolated static func away(_ point: CGPoint, screen: CGRect) -> Bool {
        point.x > screen.minX + 60 || point.x < screen.minX - 1
    }

    private func pointerMoved() {
        guard handle == nil, list == nil, Self.touches(NSEvent.mouseLocation, screen: screen) else { return }
        showHandle()
    }

    func showHandle() {
        guard handle == nil, list == nil else { return }
        handle = panel(Self.handleSize, EdgeHandle { [weak self] in self?.showList() })
        handle?.orderFrontRegardless()
        watch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Self.away(NSEvent.mouseLocation, screen: self.screen) else { return }
                #if DEBUG
                if SidebarDemo.selfTest { return }
                #endif
                self.hideHandle()
            }
        }
    }

    private func hideHandle() {
        watch?.invalidate()
        watch = nil
        handle?.orderOut(nil)
        handle = nil
    }

    private func showList() {
        guard list == nil else { return }
        hideHandle()
        model.query = ""
        model.picked = nil
        let size = CGSize(width: Self.width, height: Self.height(Self.days(chats(matching: "")), screen: screen.height))
        list = panel(size, EdgeList(sidebar: self, model: model, height: size.height, pick: { [weak self] id in
            self?.model.picked = id
            self?.closeList()
            self?.onPick(id)
        }, openApp: { [weak self] in
            self?.closeList()
            self?.onOpenApp()
        }))
        list?.makeKeyAndOrderFront(nil) // so Escape and typing reach it; the app you use stays in front
    }

    /// Every way of closing goes through here, so the lock holds against all of them.
    private func closeList() {
        guard !model.locked else { return }
        list?.orderOut(nil)
        list = nil
    }

    /// Your latest chats, or all that have the words you search for in their title or text.
    func chats(matching query: String) -> [Chat] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? store.recentChats(Self.count) : store.search(query)
    }

    /// A window against the left edge, at its middle.
    private func panel(_ size: CGSize, _ view: some View) -> NSPanel {
        let screen = screen
        let panel = EdgePanel(contentRect: CGRect(x: screen.minX, y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: SlideFromEdge(width: size.width) { view }.environment(\.colorScheme, .dark))
        hosting.sizingOptions = [] // the window's size is set here, never by SwiftUI
        panel.contentView = hosting
        return panel
    }

    // MARK: What the list shows

    @Observable final class Model {
        var locked = false
        var query = ""
        var picked: UUID? // stays marked while the locked list is open
    }

    struct Day: Equatable { var date: Date; var heading: String; var chats: [Chat] }

    /// One group per day, newest first (as the chats come). The heading carries the time: "Today, 14:07" and
    /// "Yesterday, 18:20" (the newest chat of that day), older days their date.
    nonisolated static func days(_ chats: [Chat], now: Date = .now, calendar: Calendar = .current) -> [Day] {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        func heading(_ date: Date) -> String {
            let time = date.formatted(.dateTime.hour().minute())
            if calendar.isDate(date, inSameDayAs: now) { return "Today, \(time)" }
            if calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday, \(time)" }
            let short = Date.FormatStyle.dateTime.day().month(.abbreviated)
            return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? short : short.year())
        }
        var days: [Day] = []
        for chat in chats {
            let date = calendar.startOfDay(for: chat.updated)
            if days.last?.date == date { days[days.count - 1].chats.append(chat) }
            else { days.append(Day(date: date, heading: heading(chat.updated), chats: [chat])) }
        }
        return days
    }

    /// As tall as your latest chats need, at most 504 points; then the list scrolls. A search keeps this size.
    nonisolated static func height(_ days: [Day], screen: CGFloat) -> CGFloat {
        let items = days.map { [dayHeight] + Array(repeating: rowHeight, count: $0.chats.count) }.joined()
        let rows = items.isEmpty ? rowHeight : items.reduce(0, +) + gap * CGFloat(items.count - 1) // "No chats yet"
        return min(top + searchHeight + gap + rows + gap + footHeight + bottom, maxHeight, screen - 80)
    }
}

/// Can take the keyboard (for Escape) without bringing the app forward, and stays on the very edge.
private final class EdgePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Slides out of the screen's edge as it appears.
private struct SlideFromEdge<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    @State private var out = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .offset(x: out || reduceMotion ? 0 : -width)
            .onAppear { withAnimation(.spring(duration: 0.28, bounce: 0.15)) { out = true } }
    }
}

/// A black shape that grows out of the screen's left edge, bending into it above and below (as the notch does at the top).
struct EdgeShape: Shape {
    let flare: CGFloat
    let radius: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare, y: r.minY + flare), control: CGPoint(x: r.minX, y: r.minY + flare))
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + flare + radius), control: CGPoint(x: r.maxX, y: r.minY + flare))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - flare - radius))
        p.addQuadCurve(to: CGPoint(x: r.maxX - radius, y: r.maxY - flare), control: CGPoint(x: r.maxX, y: r.maxY - flare))
        p.addLine(to: CGPoint(x: r.minX + flare, y: r.maxY - flare))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY - flare))
        p.closeSubpath()
        return p
    }
}

private struct EdgeHandle: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            EdgeShape(flare: 8, radius: 8)
                .fill(.black)
                .overlay(alignment: .leading) {
                    VStack(spacing: 8) {
                        ForEach(0..<5, id: \.self) { _ in Circle().fill(Color(white: 0.45)).frame(width: 5, height: 5) }
                    }
                    .padding(.leading, 3)
                }
                .frame(width: EdgeSidebar.handleSize.width, height: EdgeSidebar.handleSize.height)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show recent chats")
    }
}

/// The list's outline, with long smooth curves (Ben's screenshot, 26 Nov): it flows out of the screen's edge, rounds
/// both right corners and flows back in. `closed: false` leaves out the screen's edge, for the rim.
struct SmoothEdgeShape: Shape {
    var closed = true

    func path(in r: CGRect) -> Path {
        let flare: CGFloat = 34, corner: CGFloat = 42, pull: CGFloat = 14
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let top = r.minY + flare, bottom = r.maxY - flare
        var p = Path()
        p.move(to: at(r.minX, r.minY))
        p.addCurve(to: at(r.minX + flare, top), control1: at(r.minX, r.minY + 19), control2: at(r.minX + 15, top))
        p.addLine(to: at(r.maxX - corner, top))
        p.addCurve(to: at(r.maxX, top + corner), control1: at(r.maxX - pull, top), control2: at(r.maxX, top + pull))
        p.addLine(to: at(r.maxX, bottom - corner))
        p.addCurve(to: at(r.maxX - corner, bottom), control1: at(r.maxX, bottom - pull), control2: at(r.maxX - pull, bottom))
        p.addLine(to: at(r.minX + flare, bottom))
        p.addCurve(to: at(r.minX, r.maxY), control1: at(r.minX + 15, bottom), control2: at(r.minX, r.maxY - 19))
        if closed { p.closeSubpath() }
        return p
    }
}

private struct EdgeList: View {
    let sidebar: EdgeSidebar
    @Bindable var model: EdgeSidebar.Model
    let height: CGFloat
    let pick: (UUID) -> Void
    let openApp: () -> Void
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let grey = Color(white: 0.54)

    var body: some View {
        let days = EdgeSidebar.days(sidebar.chats(matching: model.query))
        VStack(spacing: EdgeSidebar.gap) {
            HStack(spacing: 8) {
                search
                lock
            }
            .padding(.horizontal, 4)
            .frame(height: EdgeSidebar.searchHeight, alignment: .top)
            ScrollView {
                VStack(alignment: .leading, spacing: EdgeSidebar.gap) {
                    if days.isEmpty {
                        Text(model.query.isEmpty ? "No chats yet" : "No chats found")
                            .foregroundStyle(Self.grey)
                            .padding(.horizontal, 10)
                            .frame(height: EdgeSidebar.rowHeight)
                    }
                    ForEach(days, id: \.date) { day in
                        Text(day.heading)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Self.grey)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 3)
                            .frame(height: EdgeSidebar.dayHeight, alignment: .bottomLeading)
                        ForEach(day.chats) { chat in
                            EdgeRow(height: EdgeSidebar.rowHeight, marked: model.picked == chat.id, action: { pick(chat.id) }) {
                                BloubIcon().frame(width: 20, height: 20)
                                Text(chat.title).lineLimit(1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            EdgeRow(height: EdgeSidebar.footHeight, action: openApp) {
                Text("Open the app").font(.system(size: 12)).foregroundStyle(Color(white: 0.73))
            }
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.1)).frame(height: 1) }
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .padding(.top, EdgeSidebar.top)
        .padding(.bottom, EdgeSidebar.bottom)
        .padding(.horizontal, 10)
        .frame(width: EdgeSidebar.width, height: height)
        .background(SmoothEdgeShape().fill(Color(red: 0.02, green: 0.016, blue: 0.04).opacity(reduceTransparency ? 1 : 0.94)))
        .overlay(SmoothEdgeShape(closed: false).stroke(.white.opacity(0.16), lineWidth: 1).padding(.trailing, 0.5))
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Self.grey)
            TextField("Search chats", text: $model.query, prompt: Text("Search").foregroundStyle(Self.grey))
                .labelsHidden()
                .textFieldStyle(.plain)
                .focused($searching)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Capsule(style: .circular).fill(.white.opacity(0.07)))
        .overlay(Capsule(style: .circular).strokeBorder(.white.opacity(0.1), lineWidth: 1)) // the other style drew a stray line at the ends
        .contentShape(Capsule())
        .onTapGesture { searching = true }
    }

    private var lock: some View {
        Button { model.locked.toggle() } label: {
            Image(systemName: model.locked ? "lock" : "lock.open")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(model.locked ? .black : .white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(model.locked ? Color(white: 0.93) : .white.opacity(0.09)))
                .shadow(color: .white.opacity(model.locked ? 0.35 : 0), radius: 5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(model.locked ? "Unlock" : "Keep the list open")
        .accessibilityLabel("Keep the list open")
        .accessibilityValue(model.locked ? "On" : "Off")
    }
}

/// A still Bloub for a row: his cloud and his resting eyes.
private struct BloubIcon: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 100, y: size.height / 100)
            ctx.fill(BloubEngine.cloud, with: .color(.white))
            for e in BloubEngine.moods[.idle]?.eyes ?? [] { // x, y, width, height
                ctx.fill(Path(roundedRect: CGRect(x: e[0] - e[2] / 2, y: e[1] - e[3] / 2, width: e[2], height: e[3]), cornerRadius: min(e[2], e[3]) / 2),
                         with: .color(.black))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct EdgeRow<Content: View>: View {
    let height: CGFloat
    var marked = false
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hovering || marked ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
