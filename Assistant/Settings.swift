import AppKit
import os
import Security
import SwiftUI
import UniformTypeIdentifiers

/// Light or dark: like the Mac, or always one of them (Ben: "a light mode switch in the app, not just Apple's").
enum Appearance: String, CaseIterable {
    case system, light, dark

    var name: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// What the app window uses; nil follows the Mac. The notch stays black either way.
    var look: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// How Code mode handles changes. Anything permanent always needs your OK, whatever you pick.
enum ApprovalMode: String, CaseIterable, Codable {
    case plan, ask, auto, turbo

    var name: String {
        switch self {
        case .plan: "Plan first"
        case .ask: "Ask first"
        case .auto: "Automatic"
        case .turbo: "Turbo"
        }
    }

    var about: String {
        switch self {
        case .plan: "Bloub shows the whole plan and waits for your OK before he starts."
        case .ask: "Bloub asks before each change."
        case .auto: "Bloub works on his own. A separate safety check asks you before anything risky, and deleting always asks."
        case .turbo: "Bloub does everything without asking, deleting and commands included. Dangerous."
        }
    }
}

/// Your settings, kept on this Mac. The AI key is in the Keychain, never in a file.
@Observable final class SettingsStore {
    static let shared = SettingsStore()

    var name: String { didSet { defaults.set(name, forKey: "name") } }
    var bloubColor: Int { didSet { defaults.set(bloubColor, forKey: "bloubColor") } } // index into avatarColors
    var model: AIModel { didSet { defaults.set(model.rawValue, forKey: "model") } }
    var approval: ApprovalMode { didSet { defaults.set(approval.rawValue, forKey: "approval") } }
    var typewriter: Bool { didSet { defaults.set(typewriter, forKey: "typewriter") } } // answers type themselves out
    var learns: Bool { didSet { defaults.set(learns, forKey: "learns") } } // H3: Bloub may suggest skills from verified work and your corrections
    var subagents: Bool { didSet { defaults.set(subagents, forKey: "subagents") } } // Bloub may ask to start a subagent in Code
    var lookBack: Bool { didSet { defaults.set(lookBack, forKey: "lookBack") } } // H5: Bloub may search your earlier chats (and, in Code, the folder's sessions)
    var cacheHour: Bool { didSet { defaults.set(cacheHour, forKey: "cacheHour"); Claude.cacheHour = cacheHour } } // prompt caching: 1 hour instead of 5 minutes
    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            NSApp.appearance = appearance.look
        }
    }
    var picture: NSImage?
    var key: String { didSet { Keychain.save(key, account: "ai-key") } }
    /// Other providers you added (Ben, 26 Nov): kept in the settings, their keys only in the Keychain. Test runs keep
    /// neither, so they never touch yours.
    var providers: [Provider: ProviderSetup] = [:] {
        didSet {
            ProviderRegistry.setups = providers
            if !isTestRun, let data = try? JSONEncoder().encode(providers) { defaults.set(data, forKey: "providers") }
            if !model.isClaude && !AIModel.all.contains(model) { model = .opus } // the one you used was removed
        }
    }
    var providerKeys: [Provider: String] = [:] {
        didSet {
            ProviderRegistry.keys = providerKeys
            for provider in Provider.others where providerKeys[provider] != oldValue[provider] {
                if !isTestRun { Keychain.save(providerKeys[provider] ?? "", account: "ai-key-\(provider.rawValue)") }
                providers[provider, default: ProviderSetup()].hasKey = !(providerKeys[provider] ?? "").isEmpty
            }
        }
    }

    static let avatarColors: [Color] = [.white, Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1),
                                        Color(red: 1, green: 0.82, blue: 0.3)]
    private let defaults = UserDefaults.standard
    nonisolated static var pictureFile: URL { URL.applicationSupportDirectory.appending(path: "Assistant/profile.png") }

    private init() {
        name = defaults.string(forKey: "name") ?? NSFullUserName()
        bloubColor = defaults.integer(forKey: "bloubColor")
        let kept = (isTestRun ? nil : defaults.data(forKey: "providers")).flatMap { try? JSONDecoder().decode([Provider: ProviderSetup].self, from: $0) } ?? [:]
        let keys = Dictionary(uniqueKeysWithValues: Provider.others.filter { kept[$0]?.hasKey == true }
            .compactMap { provider in Keychain.read(account: "ai-key-\(provider.rawValue)").map { (provider, $0) } })
        ProviderRegistry.setups = kept
        ProviderRegistry.keys = keys
        providers = kept
        providerKeys = keys
        model = AIModel(rawValue: defaults.string(forKey: "model") ?? "") ?? .opus
        approval = ApprovalMode(rawValue: defaults.string(forKey: "approval") ?? "") ?? .plan
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        typewriter = defaults.object(forKey: "typewriter") as? Bool ?? true
        cacheHour = defaults.bool(forKey: "cacheHour")
        learns = defaults.object(forKey: "learns") as? Bool ?? true
        lookBack = defaults.object(forKey: "lookBack") as? Bool ?? true
        subagents = defaults.object(forKey: "subagents") as? Bool ?? true
        key = isTestRun ? "" : Keychain.read(account: "ai-key") ?? "" // a rebuilt app makes macOS ask for your Mac password
        picture = NSImage.thumbnail(of: Self.pictureFile, maxPixel: 512) // shown small; no need for the full size
        Claude.cacheHour = cacheHour
    }

    /// Lets you pick a picture (the Mac's own file picker), keeps a copy of it.
    func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return }
        try? FileManager.default.createDirectory(at: Self.pictureFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: Self.pictureFile)
        picture = image
    }

    func removePicture() {
        try? FileManager.default.removeItem(at: Self.pictureFile)
        picture = nil
    }
}

enum SidebarPosition: String, CaseIterable, Codable, Identifiable {
    case left, right
    var id: Self { self }
}

enum SidebarOrderKey {
    static let chatControls = "chat.controls"
    static let chatGroups = "chat.groups"
    static let codeControls = "code.controls"
}

enum SidebarItemID {
    static let chatSearch = "search"
    static let chatNew = "new-chat"
    static let codeNewSession = "new-session"
    static let codeSearch = "search-sessions"
    static let codeArtifacts = "artifacts"
    static let codeScheduled = "scheduled"
    static let codeCustomize = "customize"
    static let pinned = "pinned"
    static let recent = "recent"
    static func section(_ id: UUID) -> String { "section:\(id.uuidString)" }
}

@Observable final class SidebarPreferences {
    private static let defaultsKey = "sidebarPreferences"

    private struct Persisted: Codable {
        var position: SidebarPosition
        var orders: [String: [String]]
    }

    @ObservationIgnored private let defaults: UserDefaults
    var position: SidebarPosition { didSet { save() } }
    private(set) var orders: [String: [String]] { didSet { save() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let persisted: Persisted?
        if let data = defaults.data(forKey: Self.defaultsKey) {
            do {
                persisted = try JSONDecoder().decode(Persisted.self, from: data)
            } catch {
                notchLog.error("loading sidebar preferences failed: \(error.localizedDescription, privacy: .public)")
                persisted = nil
            }
        } else {
            persisted = nil
        }
        position = persisted?.position ?? .left
        orders = persisted?.orders ?? [:]
    }

    func ordered(_ candidates: [String], for key: String) -> [String] {
        var uniqueCandidates: [String] = []
        var candidateSet = Set<String>()
        for id in candidates where candidateSet.insert(id).inserted { uniqueCandidates.append(id) }

        let valid = Set(uniqueCandidates)
        var seen = Set<String>()
        var result = (orders[key] ?? []).filter { valid.contains($0) && seen.insert($0).inserted }
        for (index, id) in uniqueCandidates.enumerated() where seen.insert(id).inserted {
            if let next = uniqueCandidates.dropFirst(index + 1).first(where: seen.contains),
               let insertion = result.firstIndex(of: next) {
                result.insert(id, at: insertion)
            } else {
                result.append(id)
            }
        }
        return result
    }

    func setOrder(_ ids: [String], for key: String) {
        var seen = Set<String>()
        orders[key] = ids.filter { seen.insert($0).inserted }
    }

    @discardableResult
    func move(_ id: String, in key: String, by offset: Int, candidates: [String]) -> Bool {
        var result = ordered(candidates, for: key)
        guard let source = result.firstIndex(of: id) else { return false }
        let destination = min(max(source + offset, 0), result.count - 1)
        guard destination != source else { return false }
        let item = result.remove(at: source)
        result.insert(item, at: destination)
        setOrder(result, for: key)
        return true
    }

    @discardableResult
    func move(_ id: String, in key: String, relativeTo target: String, after: Bool, candidates: [String]) -> Bool {
        var result = ordered(candidates, for: key)
        guard id != target, let source = result.firstIndex(of: id) else { return false }
        let item = result.remove(at: source)
        guard let targetIndex = result.firstIndex(of: target) else { return false }
        result.insert(item, at: targetIndex + (after ? 1 : 0))
        setOrder(result, for: key)
        return true
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Persisted(position: position, orders: orders))
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            notchLog.error("saving sidebar preferences failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The Mac's Keychain, for the AI key and connector sign-ins.
nonisolated enum Keychain {
    private static let service = "com.notchassistant.Assistant"

    static func read(account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves `value`; an empty value removes it.
    static func save(_ value: String, account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// You: your picture, or Bloub in your colour.
struct Avatar: View {
    let settings: SettingsStore
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let picture = settings.picture {
                Image(nsImage: picture).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(.black)
                    Bloub(center: .zero, caret: nil, typedAt: .distantPast, entrance: .greet(big: false), maxTravel: 0,
                          maxRight: 0, hidden: 0...0, ink: SettingsStore.avatarColors[settings.bloubColor % SettingsStore.avatarColors.count])
                        .padding(size * 0.12)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The pages of Settings, listed where your chats usually are.
enum SettingsPage: String, CaseIterable, Identifiable {
    case profile = "Profile", general = "General", ai = "AI", usage = "Usage", skills = "Skills", connectors = "Connectors", autonomy = "On his own", code = "Code mode",
         shortcut = "Shortcut",
         sidebar = "Sidebar", data = "Data"
    var id: Self { self }

    var icon: String {
        switch self {
        case .profile: "user"
        case .general: "settings"
        case .data: "folder"
        case .ai: "sparkle"
        case .usage: "usage"
        case .skills: "bookmark"
        case .connectors: "web"
        case .autonomy: "sparkle"
        case .code: "code"
        case .shortcut: "shortcut"
        case .sidebar: "sidebar"
        }
    }
}

/// Settings' left side: back to your chats, then the pages.
struct SettingsSidebar: View {
    let overlays: Overlays

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.spring(duration: 0.35)) { overlays.settings = nil } } label: {
                Label("Back to chats", ink: "chevron-left", size: 15).foregroundStyle(.secondary)
            }
            .keyboardShortcut(.cancelAction)
            .padding(.bottom, 8)
            ForEach(SettingsPage.allCases) { page in
                let selected = overlays.settings == page
                Button { overlays.settings = page } label: { Label(page.rawValue, ink: page.icon) }
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(selected ? 0.22 : 0)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
        }
        .buttonStyle(GlassMenuRow())
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background(SidebarFill()) // solid, like the other sidebars
    }
}

/// One page of Settings, inside the main window. Opens with Cmd+, or from your profile menu.
struct SettingsView: View {
    @Bindable var settings: SettingsStore
    let chats: ChatStore
    let sidebarPreferences: SidebarPreferences
    let page: SettingsPage
    var overlays = Overlays() // for the delete question; the window passes its own

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(page.rawValue).font(.system(size: 25, weight: .semibold))
                if page == .connectors {
                    ConnectorPermissions(overlays: overlays) // one card for each connector
                } else if page == .autonomy {
                    AutonomySettingsPage(overlays: overlays)
                } else {
                    VStack(alignment: .leading, spacing: 10) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .solidCard()
                }
            }
            .padding(28)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .connectors, .autonomy: EmptyView() // their own cards, above
        case .profile:
            HStack(spacing: 16) {
                Avatar(settings: settings, size: 64)
                VStack(alignment: .leading, spacing: 10) {
                    GlassField(title: "Your name", text: $settings.name)
                    HStack(spacing: 8) {
                        Button(settings.picture == nil ? "Choose picture…" : "Change picture…") { settings.choosePicture() }
                        if settings.picture != nil {
                            Button("Remove") { settings.removePicture() }
                        }
                    }
                    .buttonStyle(SolidButtonStyle())
                }
            }
            if settings.picture == nil {
                HStack(spacing: 10) {
                    Text("Bloub's colour").foregroundStyle(.secondary)
                    ForEach(SettingsStore.avatarColors.indices, id: \.self) { i in
                        Button { settings.bloubColor = i } label: {
                            Circle().fill(SettingsStore.avatarColors[i])
                                .frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(settings.bloubColor == i ? AnyShapeStyle(bloubTint) : AnyShapeStyle(.primary.opacity(0.3)), // the white dot shows on light too
                                                               lineWidth: settings.bloubColor == i ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour \(i + 1)")
                        .accessibilityAddTraits(settings.bloubColor == i ? .isSelected : [])
                    }
                }
                .font(.system(size: 15))
            }
            HStack(spacing: 10) {
                Text("Appearance").foregroundStyle(.secondary)
                GlassPicker(selection: $settings.appearance, options: Appearance.allCases.map { ($0, $0.name) })
            }
            .font(.system(size: 15))
        case .ai:
            ProvidersSettings(settings: settings)
            LimitField(budget: .shared)
            GlassPicker(selection: $settings.cacheHour, options: [(false, "Remember 5 minutes"), (true, "Remember 1 hour")])
            Text(settings.cacheHour
                 ? "Claude remembers the start of a conversation for an hour, so pauses cost nothing extra. Storing it costs twice the normal price, reading it back a twentieth to a tenth."
                 : "Claude remembers the start of a conversation for 5 minutes. Storing it costs a quarter more than normal, reading it back a twentieth to a tenth. After a longer pause it is stored again.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        case .usage:
            let budget = Budget.shared
            if PlanUsage.shared.visible { PlanUsageCard().padding(.bottom, 8) } // your Claude plan (Ben, 3 Dec)
            HStack(alignment: .top, spacing: 44) {
                usage("Today", budget.spentToday)
                VStack(alignment: .leading, spacing: 2) {
                    usage("This month", budget.spentThisMonth)
                    if let fraction = budget.fraction, let cap = budget.cap {
                        Text("of \(Budget.money(cap)) · \(Int((fraction * 100).rounded()))%")
                            .font(.system(size: 13)).foregroundStyle(budget.tone ?? Color.secondary)
                    }
                }
            }
            if let fraction = budget.fraction {
                Capsule().fill(.quaternary).frame(maxWidth: 360, minHeight: 6, maxHeight: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(budget.tone.map { AnyShapeStyle($0) } ?? AnyShapeStyle(bloubTint))
                                .frame(width: geo.size.width * min(1, fraction))
                        }
                    }
            }
            Text("What your questions cost on the Claude account behind your key, counted on this Mac. Chat and Code.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            Button { ErrorLog.show() } label: { Label("Show error log in Finder", ink: "file", size: 16) }
                .buttonStyle(.plain)
                .padding(.top, 4)
        case .general:
            GeneralSettings(settings: settings)
        case .data:
            DataSettings(chats: chats, overlays: overlays)
        case .skills:
            SkillsPage()
        case .code:
            GlassPicker(selection: $settings.approval, options: ApprovalMode.allCases.map { ($0, $0.name) }, danger: .turbo)
            Text(settings.approval.about + ([.plan, .ask].contains(settings.approval) ? " Anything permanent always needs your OK." : ""))
                .font(.system(size: 14)).foregroundStyle(.secondary)
            Toggle(isOn: $settings.subagents) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let Bloub use subagents").font(.system(size: 15, weight: .semibold))
                    Text("Another AI for a large, separate part of a job. Each one needs your Allow, works in the same folder with your approvals, and costs money like any request.")
                        .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        case .shortcut:
            HStack(spacing: 8) {
                KeyCap("option")
                KeyCap("command")
                Text("Tap to open or close the notch. Hold to talk to Bloub.")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }
        case .sidebar:
            SidebarSettingsView(preferences: sidebarPreferences, chats: chats)
        }
    }

    private func usage(_ title: String, _ dollars: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14)).foregroundStyle(.secondary)
            Text(String(format: "$%.2f", dollars)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
        }
    }
}

private enum SidebarCustomizationMode: String, CaseIterable, Identifiable {
    case chat = "Chat", code = "Code"
    var id: Self { self }
}

private struct SidebarOrderItem: Identifiable {
    let id: String
    let title: String
    let icon: String // an ink icon
}

/// Settings → Sidebar: which side the sidebar sits on, and the order of its top controls and of Chat's groups.
/// Chats themselves stay pinned first, then newest first (Ben, 24 Nov).
struct SidebarSettingsView: View {
    @Bindable var preferences: SidebarPreferences
    let chats: ChatStore
    @State private var mode = SidebarCustomizationMode.chat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Side").foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
                GlassPicker(selection: $preferences.position, options: [(.left, "Left"), (.right, "Right")])
            }
            HStack(spacing: 10) {
                Text("Order for").foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
                GlassPicker(selection: $mode, options: SidebarCustomizationMode.allCases.map { ($0, $0.rawValue) })
            }
            Text("Drag a row to reorder it. Changes apply at once.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            if mode == .chat {
                order("Top of the sidebar", key: SidebarOrderKey.chatControls, items: [
                    SidebarOrderItem(id: SidebarItemID.chatSearch, title: "Search chats", icon: "search"),
                    SidebarOrderItem(id: SidebarItemID.chatNew, title: "New chat and New section", icon: "chat-new"),
                ])
                order("Groups", key: SidebarOrderKey.chatGroups, items: chatGroups)
                Text("Chats inside a group stay newest first; pinned chats stay on top.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            } else {
                order("Top of the sidebar", key: SidebarOrderKey.codeControls, items: [
                    SidebarOrderItem(id: SidebarItemID.codeNewSession, title: "New session", icon: "plus"),
                    SidebarOrderItem(id: SidebarItemID.codeSearch, title: "Search sessions", icon: "search"),
                    SidebarOrderItem(id: SidebarItemID.codeArtifacts, title: "Artifacts", icon: "copy"),
                    SidebarOrderItem(id: SidebarItemID.codeScheduled, title: "Scheduled", icon: "clock"),
                    SidebarOrderItem(id: SidebarItemID.codeCustomize, title: "Customize", icon: "sliders"),
                ])
            }
        }
        .font(.system(size: 15))
    }

    /// Pinned, your sections, Recent: the same groups the Chat sidebar shows.
    private var chatGroups: [SidebarOrderItem] {
        [SidebarOrderItem(id: SidebarItemID.pinned, title: "Pinned", icon: "bookmark")]
            + chats.sections.map { SidebarOrderItem(id: SidebarItemID.section($0.id), title: $0.name, icon: "folder") }
            + [SidebarOrderItem(id: SidebarItemID.recent, title: "Recent", icon: "clock")]
    }

    private func order(_ title: String, key: String, items: [SidebarOrderItem]) -> some View {
        let ids = items.map(\.id)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let ordered = preferences.ordered(ids, for: key).compactMap { byID[$0] }
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, item in
                SidebarOrderRow(item: item, first: index == 0, last: index == ordered.count - 1) { offset in
                    withAnimation(.spring(duration: 0.3)) { _ = preferences.move(item.id, in: key, by: offset, candidates: ids) }
                } drop: { source, after in
                    withAnimation(.spring(duration: 0.3)) {
                        preferences.move(source, in: key, relativeTo: item.id, after: after, candidates: ids)
                    }
                }
            }
        }
    }
}

/// One row to reorder: drag it anywhere, or use the arrows, which show on hover or when the keyboard lands on them
/// (like the "…" on chats).
private struct SidebarOrderRow: View {
    let item: SidebarOrderItem
    let first: Bool
    let last: Bool
    let move: (Int) -> Void
    let drop: (String, Bool) -> Bool
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            InkIcon(item.icon, size: 17)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                arrow("chevron-up", "Move \(item.title) up", disabled: first) { move(-1) }
                arrow("chevron-down", "Move \(item.title) down", disabled: last) { move(1) }
            }
            .opacity(hovering || focused ? 1 : 0)
            InkIcon("menu", size: 15).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(hovering ? 0.07 : 0.04)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .draggable(item.id) {
            Label(item.title, ink: item.icon, size: 16)
                .font(.system(size: 14))
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .dropDestination(for: String.self) { ids, location in
            guard let source = ids.first else { return false }
            return drop(source, location.y > 19)
        }
        .help("Drag to reorder")
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if !first { Button("Move up") { move(-1) } }
            if !last { Button("Move down") { move(1) } }
        }
    }

    private func arrow(_ icon: String, _ label: String, disabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            InkIcon(icon, size: 13)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.secondary)) // faint only when not enabled
        .disabled(disabled)
        .focused($focused)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A key on the keyboard, solid like VoiceOS's.
struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.1)))
    }
}
