import SwiftUI

/// Connectors on screen (mockups approved 26 and 27 Nov): you get them in Customize, Settings says what Bloub may do
/// with each tool, the + in the typing box switches them per chat or session, and a tool that needs your OK asks there
/// and in the notch.

private var connectorStore: ConnectorStore { .shared }

/// Sign-in pages open in your own browser.
private nonisolated let openInBrowser: @Sendable (URL) async -> Void = { url in
    _ = await MainActor.run { NSWorkspace.shared.open(url) }
}

/// A connector's mark: a listed service's logo (or first letter) in its colour on a small white tile; your own servers
/// get an ink icon.
struct ConnectorIcon: View {
    var service: Service?
    var local = false
    var calendar = false
    var size: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Group {
            if calendar {
                Text("31").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(.red)
                    .frame(width: size, height: size)
                    .background(shape.fill(.white))
                    .overlay(shape.strokeBorder(.black.opacity(0.08)))
            } else if let service {
                let tint = Color(red: Double(service.tint >> 16) / 255, green: Double(service.tint >> 8 & 0xff) / 255, blue: Double(service.tint & 0xff) / 255)
                Group {
                    if let logo = service.logo {
                        Image("logo-\(logo)").resizable().scaledToFit().padding(size * 0.18)
                    } else {
                        Text(service.name.prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .bold))
                    }
                }
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(shape.fill(.white))
                .overlay(shape.strokeBorder(.black.opacity(0.08)))
            } else {
                InkIcon(local ? "terminal" : "web", size: size * 0.55)
                    .frame(width: size, height: size)
                    .background(shape.fill(.primary.opacity(0.08)))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension ConnectorIcon {
    init(_ connector: Connector, size: CGFloat = 40) {
        switch connector.kind {
        case .local: self.init(service: nil, local: true, size: size)
        case .calendar: self.init(service: nil, calendar: true, size: size)
        case .web: self.init(service: connector.service, size: size)
        }
    }
}

private extension View {
    func outlined() -> some View {
        padding(14).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }
}

private func note(_ text: String) -> some View {
    Text(text).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

// MARK: Customize → Connectors

/// One page (Ben, 27 Nov, after Claude's): your connections; your own server beside the most used services; then every
/// group, fading out after the first until "See more". A search replaces it all with what matches.
struct ConnectorsPage: View {
    let overlays: Overlays
    @State private var query = isTestRun ? Self.argument("-connectorSearch") : ""
    @State private var allMine = false
    @State private var more = isTestRun && CommandLine.arguments.contains("-seeMore") // for pictures
    /// The Google card, and where on the page it was asked for.
    @State private var setup = isTestRun && CommandLine.arguments.contains("-googleSetup")
        ? Service.all.first(where: \.needsAppID).map { Setup(service: $0, place: "most") } : nil
    @State private var changing: UUID? // the connector whose app ID you are replacing
    @State private var address = ""
    @State private var program = CommandLine.arguments.contains("-connectorPaste") ? "npx -y @example/server" : ""
    @State private var problem: String?
    @State private var width: CGFloat = 0

    private struct Setup: Equatable {
        let service: Service, place: String
        static func == (a: Setup, b: Setup) -> Bool { a.service.id == b.service.id && a.place == b.place }
    }

    private static func argument(_ name: String) -> String {
        let all = CommandLine.arguments
        return all.firstIndex(of: name).flatMap { all.indices.contains($0 + 1) ? all[$0 + 1] : nil } ?? ""
    }

    private var wide: Bool { width > 580 } // two columns already in a normal window

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SearchField(text: $query, prompt: "Search \(Service.all.count) connectors")
            if !blank(query) {
                let found = Service.found(query), mac = "Mac Calendar events".localizedStandardContains(query.trimmingCharacters(in: .whitespaces))
                if mac { calendarOffer }
                ForEach(found) { group($0) }
                if found.isEmpty && !mac { note("Nothing matches \u{201C}\(query)\u{201D}. Clear the search to add a server by its address.") }
            } else {
                connections
                let columns = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 30))
                columns { // yours to add on the left, the most used on the right
                    VStack(spacing: 0) {
                        own
                        if wide { CloudBloub().frame(minHeight: 170, maxHeight: .infinity) } // in the room beside the longer list
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    mostUsed.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true) // both columns as tall as the longer one
                categories
            }
            note("A connector lets Bloub use another service’s tools in Chat, Code and the notch. He asks before each use until you change that in Settings → Connectors. Not every service has been tried; some may refuse Bloub.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { await connectorStore.ready(connectorStore.unlisted()) }
    }

    private func heading(_ title: String, link: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let link {
                Button(action: action) {
                    HStack(spacing: 6) { Text(link); InkIcon("chevron-right", size: 11) }
                        .font(.system(size: 14)).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Yours

    /// The ones that need you first, then the newest; three until "Show all".
    private var connections: some View {
        let needy = { (c: Connector) in connectorStore.needsRun(c) || connectorStore.connecting.contains(c.id) || connectorStore.problems[c.id] != nil }
        let newest = Array(connectorStore.all.reversed())
        let mine = newest.filter(needy) + newest.filter { !needy($0) }
        let shown = allMine ? mine : Array(mine.prefix(max(3, newest.filter(needy).count)))
        return VStack(alignment: .leading, spacing: 0) {
            heading("Your connections", link: mine.count > 3 ? (allMine ? "Show less" : "Show all") : nil) { withAnimation(.spring(duration: 0.3)) { allMine.toggle() } }
                .padding(.bottom, 4)
            if mine.isEmpty { note("Nothing is connected yet. Add one below.").padding(.vertical, 8) }
            ForEach(shown) { connector in
                if connectorStore.needsRun(connector) {
                    ProgramApproval(connector: connector).padding(.vertical, 6)
                } else {
                    connection(connector)
                }
                if changing == connector.id, let service = connector.service {
                    GoogleSetup(service: service, cancel: { changing = nil }) { app in
                        connectorStore.save(appID: app)
                        changing = nil
                        connectorStore.signOut(connector.id)
                        connectorStore.connect(connector.id, browse: openInBrowser)
                    }
                    .padding(.vertical, 6)
                }
                if connector.id != shown.last?.id { Divider().padding(.leading, 54) }
            }
        }
    }

    private func connection(_ connector: Connector) -> some View {
        let busy = connectorStore.connecting.contains(connector.id), problem = connectorStore.problems[connector.id]
        let waiting = connectorStore.awaitsSignIn(connector), tools = connector.tools.count
        let place = switch connector.kind {
        case .web(let url): url.host() ?? "Web server"
        case .local: "Program on this Mac"
        case .calendar: "All your calendars"
        }
        let badge = !connector.enabled ? "Off" : connectorStore.isSignedIn(connector.id) ? "Signed in"
            : connector.commandLine != nil || connector.kind == .calendar ? "On this Mac" : nil
        return HStack(spacing: 14) {
            ConnectorIcon(connector)
            VStack(alignment: .leading, spacing: 3) {
                let name = Text(connector.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                ViewThatFits(in: .horizontal) { // a narrow row drops the badge before it squeezes the name
                    HStack(spacing: 8) {
                        name.fixedSize()
                        if let badge {
                            Text(badge).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
                                .padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(.primary.opacity(0.08)))
                        }
                    }
                    name
                }
                if busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        note(connector.kind == .calendar ? "Waiting for your answer to macOS…"
                             : connector.commandLine == nil ? "Connecting… sign in in your browser if a page opens." : "Starting the program…")
                    }
                } else if let problem {
                    Text(problem).font(.system(size: 13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(["Connector", tools > 0 ? "\(tools) \(tools == 1 ? "tool" : "tools")" : nil, place].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(connector.commandLine ?? "")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !busy && (problem != nil || tools == 0 || waiting) {
                Button(problem == nil ? "Connect" : "Try again") {
                    if !connector.enabled { connectorStore.setEnabled(connector.id, true) } // a plugin's connector comes in off: your click turns it on
                    connectorStore.connect(connector.id, browse: openInBrowser)
                }
                    .buttonStyle(SolidButtonStyle()).fixedSize()
            }
            ConnectionMenu(connector: connector, busy: busy,
                           permissions: { overlays.settings = .connectors },
                           appID: { changing = connector.id })
        }
        .padding(.vertical, 12)
    }

    // MARK: Adding

    private var own: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Add your own")
            Text("A web server").font(.system(size: 14, weight: .semibold)).padding(.top, 4)
            HStack(spacing: 8) {
                GlassField(title: "https://… server address", text: $address).onSubmit(addAddress)
                Button("Add", action: addAddress).buttonStyle(SolidButtonStyle()).disabled(blank(address)).fixedSize()
            }
            Text("A program on this Mac").font(.system(size: 14, weight: .semibold)).padding(.top, 8)
            TextField("Paste the setup block from the server’s page, or type a command: npx -y @example/server", text: $program, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced)).lineLimit(4...8)
                .padding(.horizontal, 14).padding(.vertical, 10).solidField()
                .accessibilityLabel("Setup block or command")
            HStack(alignment: .top, spacing: 8) {
                note("You see the exact command before it runs.")
                Spacer(minLength: 0)
                Button("Add", action: addProgram).buttonStyle(SolidButtonStyle()).disabled(blank(program)).fixedSize()
                    .accessibilityLabel("Add program")
            }
            if let problem { Text(problem).font(.system(size: 13.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var mostUsed: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Most used").padding(.bottom, 4)
            card(at: "most")
            calendarOffer
            ForEach(Service.mostUsed) { offer($0, place: "most") }
        }
    }

    /// Every group; at first only the top of them, fading and blurring into "See more".
    @ViewBuilder private var categories: some View {
        if more {
            VStack(alignment: .leading, spacing: 30) {
                ForEach(Service.groups) { group($0) }
                Button("Show less") { withAnimation(.spring(duration: 0.35)) { more = false } }
                    .buttonStyle(SolidButtonStyle()).frame(maxWidth: .infinity)
            }
        } else {
            let room: CGFloat = 28 // beside the rows, so the blur fades out instead of ending at a straight edge
            let top = VStack(alignment: .leading, spacing: 30) { ForEach(Service.groups.prefix(2)) { group($0) } }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, room)
                .frame(height: 360, alignment: .top)
                .clipped()
            let expand = { withAnimation(.spring(duration: 0.35)) { more = true } }
            top
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.4), .init(color: .clear, location: 0.85)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    top.blur(radius: 7)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.7), location: 0.7), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .overlay(alignment: .bottom) {
                    ZStack(alignment: .bottom) { // what has faded can't be clicked by mistake: a click there opens it all
                        Button(action: expand) { Color.clear.frame(height: 170).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityHidden(true)
                        Button("See more", action: expand).buttonStyle(SolidButtonStyle()).padding(.bottom, 14)
                    }
                }
                .padding(.horizontal, -room)
        }
    }

    private func group(_ group: ServiceGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(group.name).padding(.bottom, 4)
            card(at: group.name)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .top), count: wide ? 2 : 1), spacing: 0) {
                ForEach(group.services) { offer($0, place: group.name) }
            }
        }
    }

    @ViewBuilder private func card(at place: String) -> some View {
        if let setup, setup.place == place {
            GoogleSetup(service: setup.service, cancel: { self.setup = nil }) { app in
                connectorStore.save(appID: app)
                self.setup = nil
                add(Connector(name: setup.service.name, kind: .web(setup.service.url)))
            }
            .id(setup.service.id)
            .padding(.vertical, 6)
        }
    }

    private var calendarOffer: some View {
        let mine = connectorStore.all.first { $0.kind == .calendar }
        return offerRow(ConnectorIcon(service: nil, calendar: true), "Mac Calendar", about: "Your events; add new ones", from: "on this Mac",
                        mine: mine, label: "Connect Mac Calendar") { connectorStore.addCalendar() }
    }

    /// A service on offer: + adds it, a tick says you have it.
    private func offer(_ service: Service, place: String) -> some View {
        let mine = connectorStore.all.first { $0.kind == .web(service.url) }
        let first = service.needsAppID && connectorStore.appID == nil
        return offerRow(ConnectorIcon(service: service), service.name, about: service.about, from: service.url.host() ?? "",
                        mine: mine, label: first ? "Set up \(service.name)" : "Connect \(service.name)") {
            if first {
                setup = Setup(service: service, place: place)
                if place != "most" { more = true } // the card must not sit in the faded part
            } else {
                add(Connector(name: service.name, kind: .web(service.url)))
            }
        }
    }

    private func offerRow(_ icon: ConnectorIcon, _ name: String, about: String, from: String, mine: Connector?, label: String,
                          add: @escaping () -> Void) -> some View {
        let trouble = mine.flatMap { connectorStore.problems[$0.id] }
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(trouble ?? about).font(.system(size: 13))
                        .foregroundStyle(trouble == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).lineLimit(1).help(trouble ?? about)
                    Text("Connector · \(from)").font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let mine, connectorStore.connecting.contains(mine.id) {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                } else if mine != nil {
                    InkIcon("check", size: 16).foregroundStyle(.secondary).frame(width: 32, height: 32)
                        .help("Added: see Your connections").accessibilityLabel("\(name) added")
                } else {
                    Button(action: add) {
                        InkIcon("plus", size: 15).frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.08)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(label)
                    .accessibilityLabel(label)
                }
            }
            .padding(.vertical, 12)
            Divider().padding(.leading, 54)
        }
    }

    private func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func add(_ connector: Connector, environment: [String: String] = [:]) {
        connectorStore.add(connector, environment: environment)
        if case .web = connector.kind { connectorStore.connect(connector.id, browse: openInBrowser) } // a program waits for your OK
    }

    private func addAddress() {
        guard let url = ProviderRegistry.address(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            problem = "Use an address that starts with https:// (or http://localhost for a server on this Mac)."
            return
        }
        guard !connectorStore.all.contains(where: { $0.kind == .web(url) }) else { problem = "That server is already under Your connections."; return }
        (address, problem) = ("", nil)
        add(Connector(name: Service.all.first { $0.url.host() == url.host() }?.name ?? url.host() ?? "Server", kind: .web(url)))
    }

    private func addProgram() {
        let found = Connector.pasted(program)
        guard !found.isEmpty else { problem = "That doesn’t look like a command or a setup block."; return }
        (program, problem) = ("", nil)
        for item in found { add(item.connector, environment: item.environment) }
    }
}

/// Bloub himself, floating in the empty room under "Add your own" (Ben, 27 Nov); his eyes follow your pointer.
private struct CloudBloub: View {
    @State private var spot = CGPoint.zero // where he is on the screen

    var body: some View {
        Bloub(center: spot, caret: nil, typedAt: .distantPast, entrance: .greet(big: false), maxTravel: 0, maxRight: 0,
              hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
            .frame(width: 150, height: 150)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible) else { return }
                spot = CGPoint(x: window.frame.minX + frame.midX, y: window.frame.maxY - frame.midY)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The "…" beside one of your connections.
struct ConnectionMenu: View {
    let connector: Connector
    let busy: Bool
    let permissions: () -> Void
    let appID: () -> Void
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            InkIcon("more", size: 18).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Permissions, remove and more")
        .accessibilityLabel("Actions for \(connector.name)")
        .onAppear { if isTestRun && CommandLine.arguments.contains("-menuOf\(connector.name)") { open = true } } // for pictures
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 1) {
                if !connector.tools.isEmpty { Button("Permissions") { open = false; permissions() } }
                if busy {
                    Button("Cancel connecting") { open = false; connectorStore.cancelConnecting(connector.id) }
                } else {
                    Button("Connect again") { open = false; connectorStore.connect(connector.id, browse: openInBrowser) }
                }
                if connector.service?.needsAppID == true && !busy { Button("Google app ID…") { open = false; appID() } }
                Divider().padding(.vertical, 3)
                Button("Remove") { open = false; connectorStore.remove(connector.id) }.buttonStyle(GlassMenuRow(destructive: true))
                    .help("Remove it and forget its sign-in")
            }
            .buttonStyle(GlassMenuRow())
            .padding(6)
            .frame(width: 210)
        }
    }
}

/// Google doesn't let an app sign itself up: you make an app ID once and paste it here.
struct GoogleSetup: View {
    let service: Service
    let cancel: () -> Void
    let save: (MCPAuth.AppID) -> Void
    @State private var id = ""
    @State private var secret = ""

    var body: some View {
        let app = MCPAuth.AppID(id: id.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ConnectorIcon(service: service, size: 28)
                Text("\(service.name) needs your own app ID").font(.system(size: 16, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            note("Google doesn’t let an app sign itself up. Make an ID once in Google Cloud: application type “Desktop app”, with “Use this client for an AI-powered agent” ticked. Paste it here. The same ID serves Calendar, Gmail, Drive and Chat. If it is made with someone else’s account, yours must be added there as a test user (Google’s “personal mode” works only for its maker).")
            GlassField(title: "Client ID", text: $id)
            GlassField(title: "Client secret · kept in the Keychain", text: $secret, secret: true)
            let help = Group {
                if let guide = service.guide { Button("How to get it") { NSWorkspace.shared.open(guide) }.buttonStyle(SolidButtonStyle()).fixedSize() }
            }
            let answers = HStack(spacing: 8) {
                Button("Cancel", action: cancel).buttonStyle(SolidButtonStyle())
                Button("Save and sign in") { save(app) }.buttonStyle(SolidButtonStyle(prominent: true))
                    .disabled(app.id.isEmpty || app.secret.isEmpty)
            }
            .fixedSize()
            ViewThatFits(in: .horizontal) { // in a column, "How to get it" goes on its own line
                HStack(spacing: 8) { help; Spacer(minLength: 0); answers }
                VStack(alignment: .leading, spacing: 8) { help; answers }
            }
        }
        .outlined()
    }
}

/// Before a program runs the first time: the exact command, the names of its extra settings, and what that means.
struct ProgramApproval: View {
    let connector: Connector

    var body: some View {
        let names = connectorStore.environment(connector.id).keys.sorted()
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ConnectorIcon(connector, size: 28)
                Text("Run this program on your Mac?").font(.system(size: 16, weight: .semibold))
            }
            Text(ConnectorStore.visible(connector.commandLine ?? ""))
                .font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10).solidField()
            if !names.isEmpty { note("Extra settings: \(ConnectorStore.visible(names.joined(separator: ", "))) (values hidden, kept in the Keychain)") }
            Text("It runs with your rights: it can read and change your files and use the internet. Only run programs you trust.")
                .font(.system(size: 13.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Don’t") { connectorStore.remove(connector.id) }.buttonStyle(SolidButtonStyle())
                Button("Run it") {
                    connectorStore.setEnabled(connector.id, true) // a plugin's program comes in off: agreeing to run it turns it on
                    connectorStore.approve(connector.id)
                    connectorStore.connect(connector.id, browse: openInBrowser)
                }
                .buttonStyle(SolidButtonStyle(prominent: true))
            }
        }
        .outlined()
    }
}

// MARK: Settings → Connectors

/// What Bloub may do: a switch for each connector, all its tools at once, and Allow / Ask / Block for each one.
struct ConnectorPermissions: View {
    let overlays: Overlays
    @State private var open: Set<UUID> = isTestRun && CommandLine.arguments.contains("-toolsOpen") ? Set(connectorStore.all.prefix(1).map(\.id)) : [] // for pictures

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(connectorStore.all) { connector in card(connector) }
            if connectorStore.all.isEmpty {
                Text("Nothing is connected yet.").foregroundStyle(.secondary)
            } else {
                note("Names and descriptions come from the service. Every tool starts at “Ask”, and goes back to it if the service changes it. A blocked tool is not even shown to Bloub.")
            }
            Button("Get more in Customize → Connectors") {
                overlays.customizeTab = .connectors
                overlays.customize = true
            }
            .buttonStyle(SolidButtonStyle())
        }
        .task { await connectorStore.ready(connectorStore.unlisted()) }
    }

    private func card(_ connector: Connector) -> some View {
        let shown = open.contains(connector.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ConnectorIcon(connector, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connector.name).font(.system(size: 16, weight: .semibold))
                    if !connector.tools.isEmpty { Text(connector.summary).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                }
                Spacer()
                Toggle("Use \(connector.name)", isOn: Binding(get: { connector.enabled }, set: { connectorStore.setEnabled(connector.id, $0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            if connector.tools.isEmpty {
                note("No tools listed yet. Connect it in Customize → Connectors.")
            } else {
                let title = Text("All tools").font(.system(size: 14)).foregroundStyle(.secondary)
                let all = HStack(spacing: 8) {
                    Button("Allow all") { overlays.ask(.allowAll(connector.id)) } // asks once more
                    Button("Ask all") { connectorStore.setAll(.ask, in: connector.id) }
                    Button("Block all") { connectorStore.setAll(.block, in: connector.id) }
                }
                .buttonStyle(SolidButtonStyle()).fixedSize()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { title.fixedSize(); Spacer(minLength: 0); all }
                    VStack(alignment: .leading, spacing: 6) { title; all }
                }
                Divider()
                Button {
                    withAnimation(.spring(duration: 0.3)) { if shown { open.remove(connector.id) } else { open.insert(connector.id) } }
                } label: {
                    HStack(spacing: 6) {
                        Text(shown ? "Hide tools" : "Show tools")
                        InkIcon("chevron-right", size: 11).rotationEffect(.degrees(shown ? 90 : 0))
                        Spacer()
                    }
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if shown {
                    LazyVStack(alignment: .leading, spacing: 10) { ForEach(connector.tools, id: \.name) { row($0, of: connector) } }
                }
                if connector.kind == .calendar { note("Adding events always shows them to you first, and never sends invitations.") }
            }
        }
        .solidCard()
    }

    private func row(_ tool: MCPTool, of connector: Connector) -> some View {
        let about = connector.kind == .calendar ? CalendarTools.short(tool.name) : tool.about
        let words = VStack(alignment: .leading, spacing: 2) {
            Text(ConnectorStore.visible(tool.title ?? tool.name)).font(.system(size: 14.5, weight: .medium))
            if !about.isEmpty { Text(about).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2).help(about) }
        }
        .frame(minWidth: 170, idealWidth: 170, maxWidth: .infinity, alignment: .leading)
        let rule = Segmented(options: connector.canAllow(tool) ? ToolRule.allCases : [.ask, .block],
                             selection: Binding(get: { connector.rule(for: tool) }, set: { connectorStore.setRule($0, for: tool, in: connector.id) })) { rule in
            switch rule { case .allow: "Allow"; case .ask: "Ask"; case .block: "Block" }
        }
        .fixedSize()
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { words; rule }
                VStack(alignment: .leading, spacing: 6) { words; rule }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tool.title ?? tool.name)
    }
}

// MARK: The + by the typing box

/// Which connectors a chat or session may use, as the + in its typing box shows and changes them.
struct ConnectorPlug {
    var store = ConnectorStore.shared
    var place = "chat"
    let off: () -> Set<UUID>
    let set: (UUID, Bool) -> Void
}

extension ChatStore {
    func plug(_ chat: UUID?) -> ConnectorPlug {
        ConnectorPlug(store: connectors, off: { self.connectorsOff(chat) }, set: { self.setConnector($0, on: $1, in: chat) })
    }
}

/// The + in the typing box: attach files and, once you have connectors, switch them for this chat or session
/// (Ben, 27 Nov: no extra button in the bar).
struct PlusButton: View {
    var attach: (() -> Void)?
    var plug: ConnectorPlug?
    @State private var open = CommandLine.arguments.contains("-switchOpen") // for pictures

    var body: some View {
        let choices = plug.flatMap { $0.store.all.isEmpty ? nil : $0 }
        if attach != nil || choices != nil {
            AttachButton(help: choices == nil ? "Attach images, PDFs or text files" : attach == nil ? "Connectors" : "Attach files or choose connectors") {
                if choices == nil { attach?() } else { open.toggle() }
            }
            .popover(isPresented: $open, arrowEdge: .top) {
                if let choices {
                    ConnectorChoices(plug: choices, attach: attach.map { attach in { open = false; attach() } }) { open = false }
                }
            }
        }
    }
}

struct ConnectorChoices: View {
    let plug: ConnectorPlug
    var attach: (() -> Void)?
    let close: () -> Void

    var body: some View {
        let usable = plug.store.all.filter(\.offersTools), off = plug.off()
        VStack(alignment: .leading, spacing: 10) {
            if let attach {
                Button(action: attach) {
                    Label("Attach files…", ink: "attach", size: 15).font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
            Text("Connectors in this \(plug.place)").font(.system(size: 14, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(usable) { connector in
                        HStack(spacing: 10) {
                            ConnectorIcon(connector, size: 24)
                            Text(connector.name).font(.system(size: 14)).lineLimit(1)
                            Spacer(minLength: 10)
                            Toggle(connector.name, isOn: Binding(get: { !off.contains(connector.id) }, set: { plug.set(connector.id, $0) }))
                                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(usable.count) * 34, 272)) // many connectors scroll
            if usable.isEmpty { note("None is ready: connect it in Customize, or switch it on in Settings.") }
            Divider()
            Button("Manage connectors…") { close(); SlashActions.shared.openConnectors() }
                .buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 260)
    }
}

// MARK: The question

/// "Use Notion: Create pages?" with everything the tool would receive. No keyboard shortcut allows it: only your click.
struct ToolRequestCard: View {
    let request: ConnectorStore.Request
    let store: ConnectorStore
    var notch = false
    @State private var height: CGFloat = 0

    var body: some View {
        let connector = store.connector(request.connector), events = request.events ?? []
        let question = events.isEmpty ? "Use \(request.service): \(request.tool)?" : events.count == 1 ? "Add this event?" : "Add these \(events.count) events?"
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let connector { ConnectorIcon(connector, size: notch ? 22 : 28) }
                Text(question).font(.system(size: notch ? 14 : 16, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                Group {
                    if events.isEmpty {
                        Text(request.input)
                            .font(.system(size: notch ? 12 : 13, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    } else {
                        VStack(alignment: .leading, spacing: 6) { ForEach(events.indices, id: \.self) { row(events[$0]) } }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .frame(height: min(height, notch ? 120 : 220))
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(events.isEmpty ? 0.06 : 0)))
            if height > (notch ? 120 : 220) { Text("Scroll to see everything.").font(.system(size: 12)).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                Spacer()
                let yes = events.isEmpty ? "Allow" : events.count == 1 ? "Add it" : "Add all \(events.count)"
                if notch {
                    Button("Don’t") { store.answer(request.id, allow: false) }.buttonStyle(NotchButtonStyle())
                    Button(yes) { store.answer(request.id, allow: true) }.buttonStyle(NotchButtonStyle())
                } else {
                    Button("Don’t") { store.answer(request.id, allow: false) }.buttonStyle(SolidButtonStyle())
                    Button(yes) { store.answer(request.id, allow: true) }.buttonStyle(SolidButtonStyle(prominent: true))
                }
            }
        }
        .outlined()
        .accessibilityElement(children: .contain)
    }

    /// One new event, everything that will be written.
    private func row(_ event: EventDraft) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule().fill(bloubTint).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(ConnectorStore.visible(event.title)).font(.system(size: notch ? 13 : 14, weight: .semibold)).foregroundStyle(.primary)
                Text("\(CalendarTools.when(event)) · Calendar “\(ConnectorStore.visible(event.calendar.name))”")
                if !event.place.isEmpty { Text("Place: \(ConnectorStore.visible(event.place))") }
                if !event.notes.isEmpty { Text("Notes: \(ConnectorStore.visible(event.notes))") }
            }
            .font(.system(size: notch ? 12 : 13)).foregroundStyle(.secondary).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.06)))
    }
}
