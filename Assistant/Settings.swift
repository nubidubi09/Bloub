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
    case profile = "Profile", ai = "AI", memory = "Memory", usage = "Usage", code = "Code mode", shortcut = "Shortcut"
    var id: Self { self }

    var icon: String {
        switch self {
        case .profile: "person.crop.circle"
        case .ai: "sparkles"
        case .memory: "brain.head.profile"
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
        case .memory:
            MemoryPages(brain: .shared, overlays: overlays)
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

/// Settings → Memory: everything Bloub has learned about you, one page per topic. Open a page to read it, delete it,
/// or forget everything.
private struct MemoryPages: View {
    let brain: Brain
    let overlays: Overlays // deleting always asks first, in our glass dialog
    @State private var open: String?

    var body: some View {
        Text("Bloub saves what he learns about you on his own, here on this Mac. With each question only the relevant pages go to Claude.")
            .font(.system(size: 14)).foregroundStyle(.secondary)
        if brain.pages.isEmpty {
            Text("Nothing yet. Tell Bloub about yourself in a chat and it shows up here.").font(.system(size: 15))
        }
        ForEach(brain.pages) { page in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Button { withAnimation(.spring(duration: 0.3)) { open = open == page.slug ? nil : page.slug } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.title).font(.system(size: 15, weight: .semibold))
                            Text(page.summary).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(open == page.slug ? "Hides the page" : "Shows the page")
                    Button { overlays.ask(.deleteMemory(page.slug)) } label: {
                        Image(systemName: "trash").frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Delete this page")
                    .accessibilityLabel("Delete \(page.title)")
                }
                if open == page.slug {
                    Text(page.text).font(.system(size: 14)).textSelection(.enabled).padding(.top, 4)
                }
            }
            .padding(.vertical, 6)
            Divider()
        }
        if !brain.pages.isEmpty {
            Button("Forget everything") { overlays.ask(.deleteMemory(nil)) }
                .buttonStyle(SolidButtonStyle())
        }
    }
}
