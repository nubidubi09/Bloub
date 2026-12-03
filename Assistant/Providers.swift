import Foundation

/// Who answers (Ben, 26 Nov): Claude, or a service that speaks the OpenAI format. One connection for all of those.
nonisolated enum Provider: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude, claudeCode, openai, gemini, kimi, own
    var id: String { rawValue }

    static let others: [Provider] = [.openai, .gemini, .kimi, .own]

    var name: String {
        switch self {
        case .claude: "Claude"
        case .claudeCode: "Your Claude plan"
        case .openai: "OpenAI"
        case .gemini: "Google Gemini"
        case .kimi: "Kimi"
        case .own: ProviderRegistry.setup(.own).name.trimmingCharacters(in: .whitespaces).isEmpty ? "Your own address" : ProviderRegistry.setup(.own).name
        }
    }

    /// Where its OpenAI-format API lives (addresses from the providers' docs, read 26 Nov). `own` is what you typed.
    var base: URL? {
        switch self {
        case .claude, .claudeCode: nil
        case .openai: URL(string: "https://api.openai.com/v1")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
        case .kimi: URL(string: "https://api.moonshot.ai/v1")
        case .own: ProviderRegistry.address(ProviderRegistry.setup(.own).address)
        }
    }
}

/// A model you added, with its price in dollars per million tokens; without a price it doesn't count toward your limit.
nonisolated struct CustomModel: Codable, Equatable, Sendable {
    var id: String
    var priceIn: Double?
    var priceOut: Double?
}

nonisolated struct ProviderSetup: Codable, Equatable, Sendable {
    var models: [CustomModel] = []
    var name = ""        // your own address only
    var address = ""     // your own address only
    var hasKey = false   // so only keys that exist are read from the Keychain (each read can ask for your password)
}

/// What the rest of the app reads, from any thread: your providers and their keys. Set by `SettingsStore`.
nonisolated enum ProviderRegistry {
    nonisolated(unsafe) static var setups: [Provider: ProviderSetup] = [:]
    nonisolated(unsafe) static var keys: [Provider: String] = [:]

    static func setup(_ provider: Provider) -> ProviderSetup { setups[provider] ?? ProviderSetup() }

    /// Your own address: https, or plain http only on this Mac (your key and files must not travel unprotected).
    static func address(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let host = url.host()?.lowercased(), url.user() == nil, url.query() == nil else { return nil }
        if url.scheme?.lowercased() == "https" { return url }
        return url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "::1"].contains(host) ? url : nil
    }
}

/// A model: one of Claude's three, or "provider:name" for one you added. Saved as that one string, so what was saved
/// before other providers existed still reads.
nonisolated struct AIModel: Hashable, Codable, Sendable {
    let rawValue: String

    static let opus = AIModel(claude: "claude-opus-5-5"), sonnet = AIModel(claude: "claude-sonnet-5-5"), haiku = AIModel(claude: "claude-haiku-5-5")
    static let claude = [opus, sonnet, haiku]
    static let plan = ClaudeCode.models.map { AIModel(.claudeCode, $0) } // your Claude plan, through Claude Code (Ben, 3 Dec)

    private init(claude: String) { rawValue = claude }
    init(_ provider: Provider, _ model: String) { rawValue = "\(provider.rawValue):\(model)" }
    init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
        let known = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"].contains(rawValue)
        guard known || (parts.count == 2 && Provider(rawValue: parts[0]).map { $0 != .claude } == true) else { return nil }
        self.rawValue = rawValue
    }
    init(from decoder: Decoder) throws {
        self = AIModel(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .opus
    }
    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(rawValue)
    }

    /// Claude's three, then the ones you added.
    static var all: [AIModel] {
        claude + (ClaudeCode.executable == nil ? [] : plan) + Provider.others.flatMap { provider in ProviderRegistry.setup(provider).models.compactMap { model in
            model.id.trimmingCharacters(in: .whitespaces).isEmpty ? nil : AIModel(provider, model.id)
        } }
    }

    var isClaude: Bool { !rawValue.contains(":") }

    /// Without a Claude key, Claude's models answer through your Claude plan when Claude Code is on this Mac (Ben, 3 Dec:
    /// it should just work, without choosing anything).
    func viaPlan(key: String) -> AIModel {
        guard isClaude, key.isEmpty, ClaudeCode.executable != nil else { return self }
        return AIModel(.claudeCode, self == .opus ? "opus" : self == .haiku ? "haiku" : "sonnet")
    }
    var provider: Provider { isClaude ? .claude : Provider(rawValue: String(rawValue.prefix { $0 != ":" })) ?? .own }
    /// What the provider calls it.
    var modelID: String { isClaude ? rawValue : String(rawValue.drop { $0 != ":" }.dropFirst()) }
    private var yours: CustomModel? { ProviderRegistry.setup(provider).models.first { $0.id == modelID } }

    var name: String {
        switch self {
        case .opus: "Opus 5.5"
        case .sonnet: "Sonnet 5.5"
        case .haiku: "Haiku 5.5"
        default: provider == .claudeCode ? "\(modelID.capitalized) · your plan" : modelID
        }
    }

    /// Whether its cost can be counted.
    var priced: Bool { isClaude || (yours?.priceIn != nil && yours?.priceOut != nil) }

    /// Dollars per million tokens: (input, output).
    var price: (input: Double, output: Double) {
        switch self {
        case .opus: (4, 20)
        case .sonnet: (2, 10)
        case .haiku: (0.10, 0.50)
        default: (max(0, yours?.priceIn ?? 0), max(0, yours?.priceOut ?? 0))
        }
    }

    /// What a request costs in dollars. `input` is everything the model read. On Claude, `read` of it came back from the
    /// cache (a small part of the price: 5% on Opus and Sonnet, 10% on Haiku) and `written` was stored in it (125% for
    /// the 5-minute cache, 200% for the 1-hour one). Docs read 25 Nov.
    func cost(input: Int, output: Int, read: Int = 0, written: Int = 0, longCache: Bool = Claude.cacheHour) -> Double {
        let fresh = Double(max(0, input - read - written))
        let readRate = self == .haiku ? 0.10 : 0.05
        let counted = isClaude ? fresh + Double(read) * readRate + Double(written) * (longCache ? 2 : 1.25) : Double(input)
        return (counted * price.input + Double(output) * price.output) / 1_000_000
    }

    var about: String {
        switch self {
        case .opus: "The most capable. $4 in / $20 out per million tokens."
        case .sonnet: "Fast and strong. $2 in / $10 out per million tokens."
        case .haiku: "The quickest and cheapest. $0.10 in / $0.50 out per million tokens."
        default: provider == .claudeCode ? "Your Claude plan, through Claude Code. Chat only; not counted in your monthly limit."
            : priced ? "\(provider.name) · $\(price.input.formatted()) in / $\(price.output.formatted()) out per million tokens, as you typed it."
                        : "\(provider.name) · no price: not counted in your monthly limit."
        }
    }

    /// Its line in a model menu.
    var menuName: String { priced || provider == .claudeCode ? name : "\(name) · no price" }
}
