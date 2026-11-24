import AppKit
import Security
import SwiftUI
import UniformTypeIdentifiers

/// The models you can choose. Prices are Anthropic's, per million tokens, input / output (checked 12 Nov 2026).
nonisolated enum AIModel: String, CaseIterable, Codable {
    case opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5"

    var name: String {
        switch self {
        case .opus: "Opus 5.5"
        case .sonnet: "Sonnet 5.5"
        case .haiku: "Haiku 5.5"
        }
    }

    /// Dollars per million tokens: (input, output).
    var price: (input: Double, output: Double) {
        switch self {
        case .opus: (4, 20)
        case .sonnet: (2, 10)
        case .haiku: (0.10, 0.50)
        }
    }

    var about: String {
        switch self {
        case .opus: "The most capable. $4 in / $20 out per million tokens."
        case .sonnet: "Fast and strong. $2 in / $10 out per million tokens."
        case .haiku: "The quickest and cheapest. $0.10 in / $0.50 out per million tokens."
        }
    }
}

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
    case plan, ask, auto

    var name: String {
        switch self {
        case .plan: "Plan first"
        case .ask: "Ask first"
        case .auto: "Automatic"
        }
    }

    var about: String {
        switch self {
        case .plan: "Bloub shows the whole plan and waits for your OK before he starts."
        case .ask: "Bloub asks before each change."
        case .auto: "Bloub works on his own and only asks before anything permanent."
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
    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            NSApp.appearance = appearance.look
        }
    }
    var picture: NSImage?
    var key: String { didSet { Keychain.save(key, account: "ai-key") } }

    static let avatarColors: [Color] = [.white, Color(red: 0.45, green: 0.65, blue: 1), Color(red: 0.62, green: 0.48, blue: 1),
                                        Color(red: 1, green: 0.82, blue: 0.3)]
    private let defaults = UserDefaults.standard
    nonisolated static var pictureFile: URL { URL.applicationSupportDirectory.appending(path: "Assistant/profile.png") }

    private init() {
        name = defaults.string(forKey: "name") ?? NSFullUserName()
        bloubColor = defaults.integer(forKey: "bloubColor")
        model = AIModel(rawValue: defaults.string(forKey: "model") ?? "") ?? .opus
        approval = ApprovalMode(rawValue: defaults.string(forKey: "approval") ?? "") ?? .plan
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        key = isTestRun ? "" : Keychain.read(account: "ai-key") ?? "" // a rebuilt app makes macOS ask for your Mac password
        picture = NSImage(contentsOf: Self.pictureFile)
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

/// The Mac's Keychain, for the AI key.
enum Keychain {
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
    case profile = "Profile", ai = "AI", usage = "Usage", code = "Code mode", shortcut = "Shortcut"
    var id: Self { self }

    var icon: String {
        switch self {
        case .profile: "person.crop.circle"
        case .ai: "sparkles"
        case .usage: "chart.bar"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .shortcut: "command"
        }
    }
}

/// Settings' left side: back to your chats, then the pages.
struct SettingsSidebar: View {
    let overlays: Overlays

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.spring(duration: 0.35)) { overlays.settings = nil } } label: {
                Label("Back to chats", systemImage: "chevron.left").foregroundStyle(.secondary)
            }
            .keyboardShortcut(.cancelAction)
            .padding(.bottom, 8)
            ForEach(SettingsPage.allCases) { page in
                let selected = overlays.settings == page
                Button { overlays.settings = page } label: { Label(page.rawValue, systemImage: page.icon) }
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
    let page: SettingsPage
    var overlays = Overlays() // for the delete question; the window passes its own

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(page.rawValue).font(.system(size: 25, weight: .semibold))
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .solidCard()
            }
            .padding(28)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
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
            GlassField(title: "Your Claude key", text: $settings.key, secret: true)
            Text("Kept in the Mac's Keychain, never in a file.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            GlassPicker(selection: $settings.model, options: AIModel.allCases.map { ($0, $0.name) })
            Text(settings.model.about).font(.system(size: 14)).foregroundStyle(.secondary)
        case .usage:
            let calendar = Calendar.current
            HStack(spacing: 24) {
                usage("Today", chats.spent(since: calendar.startOfDay(for: .now)))
                usage("This month", chats.spent(since: calendar.dateInterval(of: .month, for: .now)?.start ?? .now))
            }
            Text("What your questions cost on the Claude account behind your key, counted on this Mac.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        case .code:
            GlassPicker(selection: $settings.approval, options: ApprovalMode.allCases.map { ($0, $0.name) })
            Text(settings.approval.about + " Anything permanent always needs your OK.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
        case .shortcut:
            HStack(spacing: 8) {
                KeyCap("option")
                KeyCap("command")
                Text("Tap to open or close the notch. Hold to talk to Bloub.")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }
        }
    }

    private func usage(_ title: String, _ dollars: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14)).foregroundStyle(.secondary)
            Text(String(format: "$%.2f", dollars)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
        }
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

private struct MemoryFolder: Identifiable {
    let name: String
    let pages: [MemoryPage]
    var id: String { name }
}

/// Memory fills the app's content area. The existing screen stays mounted and blurred underneath.
struct MemoryWindowView: View {
    let brain: Brain
    @Bindable var overlays: Overlays
    @State private var query = ""
    @State private var selectedSlug: String?
    @State private var collapsedFolders: Set<String> = []

    private var visiblePages: [MemoryPage] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return brain.pages }
        return brain.pages.filter {
            "\($0.folder) \($0.title) \($0.summary) \($0.text)".localizedCaseInsensitiveContains(query)
        }
    }

    private var folders: [MemoryFolder] {
        Dictionary(grouping: visiblePages, by: \.folder)
            .map { MemoryFolder(name: $0.key, pages: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var selectedPage: MemoryPage? {
        if let selectedSlug, let page = visiblePages.first(where: { $0.slug == selectedSlug }) { return page }
        return visiblePages.first
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.12))
                .ignoresSafeArea()
            VStack(spacing: 0) {
                header
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: 270)
                        .background(SidebarFill())
                    Rectangle().fill(.primary.opacity(0.08)).frame(width: 1)
                    pageView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .topTrailing) {
                Button { withAnimation(.spring(duration: 0.3)) { overlays.memory = false } } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(GlassMenuRow())
                .keyboardShortcut(.cancelAction)
                .help("Close Memory")
                .accessibilityLabel("Close Memory")
                .padding(.top, 14)
                .padding(.trailing, 18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(glassRim, lineWidth: 1))
            .shadow(color: glassShadow.opacity(0.2), radius: 22, y: 12)
            .padding(36)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.985)))
        .onExitCommand { withAnimation(.spring(duration: 0.3)) { overlays.memory = false } }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "bloub-memory", let slug = url.pathComponents.last,
                  let page = brain.page(slug) else { return .discarded }
            query = ""
            collapsedFolders.remove(page.folder)
            selectedSlug = page.slug
            return .handled
        })
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "brain.head.profile")
                .foregroundStyle(bloubTint)
                .font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text("Memory").font(.system(size: 17, weight: .semibold))
                Text("Saved on this Mac").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 58)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your brain")
                .font(.system(size: 18, weight: .semibold))
                .padding(.horizontal, 12)
            SearchField(text: $query, prompt: "Search memory")
                .padding(.horizontal, 12)
                .background(WindowProbe(name: "memory-search"))
            if folders.isEmpty {
                ContentUnavailableView("No memories found", systemImage: "magnifyingglass",
                                       description: Text(query.isEmpty ? "Bloub will save useful things he learns here." : "Try another search."))
                    .font(.system(size: 14))
                    .padding(.top, 18)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(folders) { folder in
                            DisclosureGroup(isExpanded: expanded(folder.name)) {
                                ForEach(folder.pages) { page in
                                    pageRow(page)
                                }
                            } label: {
                                Label(folder.name, systemImage: "folder")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .padding(.vertical, 4)
                            }
                            .tint(bloubTint)
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
            }
            Spacer(minLength: 0)
            if !brain.pages.isEmpty {
                Button("Forget everything", systemImage: "trash") { overlays.ask(.deleteMemory(nil)) }
                    .buttonStyle(SolidButtonStyle(destructive: true))
                    .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 16)
    }

    private var pageView: some View {
        Group {
            if let page = selectedPage {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(spacing: 8) {
                            Label(page.folder, systemImage: "folder")
                            Text("·").foregroundStyle(.tertiary)
                            Text("Updated \(page.updated, style: .relative)")
                            Spacer()
                            Button { overlays.ask(.deleteMemory(page.slug)) } label: {
                                Image(systemName: "trash").frame(width: 28, height: 28)
                            }
                            .buttonStyle(GlassMenuRow())
                            .help("Delete this page")
                            .accessibilityLabel("Delete \(page.title)")
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        Text(page.title)
                            .font(.system(size: 28, weight: .semibold))
                            .tracking(-0.5)
                        Text(page.summary)
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        Divider().padding(.vertical, 3)
                        Text(linkedText(page.text))
                            .font(.system(size: 15))
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(32)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView("No memories yet", systemImage: "brain.head.profile",
                                       description: Text("Tell Bloub about yourself in a chat and useful things will appear here."))
                    .font(.system(size: 15))
            }
        }
    }

    private func pageRow(_ page: MemoryPage) -> some View {
        let selected = selectedPage?.slug == page.slug
        return Button { selectedSlug = page.slug } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(page.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(selected ? 0.2 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 17)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func expanded(_ folder: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedFolders.contains(folder) },
            set: { isExpanded in
                if isExpanded { collapsedFolders.remove(folder) }
                else { collapsedFolders.insert(folder) }
            }
        )
    }

    private func linkedText(_ text: String) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        while let open = text.range(of: "[[", range: cursor..<text.endIndex) {
            result.append(AttributedString(String(text[cursor..<open.lowerBound])))
            guard let close = text.range(of: "]]", range: open.upperBound..<text.endIndex) else {
                result.append(AttributedString(String(text[open.lowerBound...])))
                return result
            }
            let target = String(text[open.upperBound..<close.lowerBound])
            if let page = brain.page(matching: target), let url = URL(string: "bloub-memory://page/\(page.slug)") {
                var link = AttributedString(target)
                link.link = url
                link.foregroundColor = bloubTint
                link.underlineStyle = .single
                result.append(link)
            } else {
                result.append(AttributedString(String(text[open.lowerBound..<close.upperBound])))
            }
            cursor = close.upperBound
        }
        result.append(AttributedString(String(text[cursor...])))
        return result
    }
}
