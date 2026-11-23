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
        key = Keychain.read(account: "ai-key") ?? ""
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

/// Settings, in glass. Opens with Cmd+, or from your profile at the bottom left.
struct SettingsView: View {
    @Bindable var settings: SettingsStore
    let chats: ChatStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                group("Profile") {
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
                                        .frame(width: 20, height: 20)
                                        .overlay(Circle().strokeBorder(glassRim, lineWidth: settings.bloubColor == i ? 2.5 : 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Colour \(i + 1)")
                                .accessibilityAddTraits(settings.bloubColor == i ? .isSelected : [])
                            }
                        }
                        .font(.system(size: 13))
                    }
                }
                group("AI") {
                    GlassField(title: "Your AI key", text: $settings.key, secret: true)
                    Text("Kept in the Mac's Keychain. Bloub uses it once the AI is connected.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    GlassPicker(selection: $settings.model, options: AIModel.allCases.map { ($0, $0.name) })
                    Text(settings.model.about).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                group("Usage") {
                    let calendar = Calendar.current
                    HStack(spacing: 24) {
                        usage("Today", chats.spent(since: calendar.startOfDay(for: .now)))
                        usage("This month", chats.spent(since: calendar.dateInterval(of: .month, for: .now)?.start ?? .now))
                    }
                    Text("What your questions cost on the Claude account behind your key, counted on this Mac.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                group("Code mode") {
                    GlassPicker(selection: $settings.approval, options: ApprovalMode.allCases.map { ($0, $0.name) })
                    Text(settings.approval.about + " Anything permanent always needs your OK.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                group("Shortcut") {
                    HStack(spacing: 8) {
                        KeyCap("option")
                        KeyCap("command")
                        Text("Tap to open or close the notch. Hold to talk to Bloub.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 520, alignment: .leading)
        }
        .frame(minWidth: 480, minHeight: 520)
        .background(Backdrop())
    }

    private func usage(_ title: String, _ dollars: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(String(format: "$%.2f", dollars)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .solidCard()
    }
}

/// A key on the keyboard, solid like VoiceOS's.
struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.1)))
    }
}

/// Opens the settings window (the app's Settings scene).
@MainActor func openSettings() {
    NSApp.activate()
    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
}
