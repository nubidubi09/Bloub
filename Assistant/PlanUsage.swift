import Foundation
import SwiftUI

/// Your Claude plan's usage (Ben, 3 Dec): Claude's own limits (5 hours, week, extra usage), which Claude Code reports
/// with every answer, and Bloub's own count per week and month, split by what it was for. Kept on this Mac only.
@MainActor @Observable final class PlanUsage {
    static let shared = PlanUsage(file: isTestRun
        ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "plan-usage-\(UUID().uuidString).json")
        : URL.applicationSupportDirectory.appending(path: "Assistant/plan-usage.json"))

    /// What a request was for; set around the call, read where Claude Code answers.
    @TaskLocal nonisolated static var feature = "Chat"
    static let features = ["Chat", "Notch", "Code", "Memory", "Safety check", "Other"]

    nonisolated struct Window: Codable, Equatable, Sendable { var used: Double; var resets: Date } // used: 0…1
    nonisolated struct Limits: Codable, Equatable, Sendable { var fiveHours: Window?; var week: Window?; var extra: Bool; var seen: Date }
    nonisolated struct Record: Codable, Equatable, Sendable { var date: Date; var feature: String; var tokens: Int; var dollars: Double }
    private nonisolated struct Kept: Codable { var limits: Limits?; var records: [Record] = [] }

    private(set) var limits: Limits?
    private(set) var records: [Record]
    @ObservationIgnored private let file: URL

    init(file: URL) {
        self.file = file
        let kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        (limits, records) = (kept.limits, kept.records)
        #if DEBUG
        if isTestRun, CommandLine.arguments.contains("-planUsageDemo") { // made-up numbers, for pictures
            limits = Limits(fiveHours: Window(used: 0.07, resets: .now + 3 * 3600), week: Window(used: 1, resets: .now + 2 * 86_400), extra: true, seen: .now)
            records = [Record(date: .now, feature: "Code", tokens: 900_000, dollars: 6.1), Record(date: .now, feature: "Chat", tokens: 300_000, dollars: 2.4),
                       Record(date: .now, feature: "Notch", tokens: 80_000, dollars: 0.9), Record(date: .now - 10 * 86_400, feature: "Code", tokens: 500_000, dollars: 4.2)]
        }
        #endif
    }

    var visible: Bool { limits != nil || !records.isEmpty }

    func note(limits new: Limits?, record: Record?) {
        if let new { limits = new }
        if let record { records.append(record) }
        records.removeAll { $0.date < .now - 62 * 86_400 } // two months is enough for "this month"
        let kept = Kept(limits: limits, records: records), file = file
        Task.detached { // off the main thread, like the chats
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
        }
    }

    /// Bloub's own count since `start`: dollars at API prices (what Claude Code reports) and tokens, per feature.
    func spent(since start: Date) -> (dollars: Double, tokens: Int, by: [(feature: String, dollars: Double)]) {
        let these = records.filter { $0.date >= start }
        let by = Dictionary(grouping: these, by: \.feature).map { ($0.key, $0.value.reduce(0) { $0 + $1.dollars }) }.sorted { $0.1 > $1.1 }
        return (these.reduce(0) { $0 + $1.dollars }, these.reduce(0) { $0 + $1.tokens }, by.map { (feature: $0.0, dollars: $0.1) })
    }
    var weekStart: Date { Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now - 7 * 86_400 }
    var monthStart: Date { Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now - 30 * 86_400 }

    // MARK: From Claude Code's output

    /// Claude Code's limits line and its result line; nil for every other line.
    nonisolated static func parse(_ line: String, at now: Date = .now) -> (limits: Limits?, tokens: Int, dollars: Double)? {
        guard line.contains("\"rate_limit_event\"") || line.contains("\"result\""),
              let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
        switch json["type"] as? String {
        case "rate_limit_event":
            let info = json["rate_limit_info"] as? [String: Any] ?? [:]
            let windows = info["unifiedWindows"] as? [String: Any] ?? [:]
            func window(_ name: String) -> Window? {
                guard let w = windows[name] as? [String: Any], let used = w["utilization"] as? Double else { return nil }
                return Window(used: used, resets: Date(timeIntervalSince1970: w["resetsAt"] as? Double ?? 0))
            }
            let extra = info["isUsingOverage"] as? Bool == true || info["overageInUse"] as? Bool == true
            return (Limits(fiveHours: window("five_hour"), week: window("seven_day"), extra: extra, seen: now), 0, 0)
        case "result":
            let usage = json["usage"] as? [String: Any] ?? [:]
            let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"].reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
            return (nil, tokens, json["total_cost_usd"] as? Double ?? 0)
        default:
            return nil
        }
    }

    /// Notes one line of Claude Code's output, from any thread.
    nonisolated static func track(_ line: String, feature: String) {
        guard let found = parse(line) else { return }
        Task { @MainActor in
            shared.note(limits: found.limits, record: found.tokens + Int(found.dollars * 1e6) > 0
                        ? Record(date: .now, feature: feature, tokens: found.tokens, dollars: found.dollars) : nil)
        }
    }

    // MARK: Spend less

    /// Changes Spend less may suggest: only these, each one click and easy to undo in Settings.
    enum Change: String, CaseIterable {
        case sonnet = "model-sonnet", haiku = "model-haiku", lookBackOff = "look-back-off", learnsOff = "skill-suggestions-off", subagentsOff = "subagents-off"
        var title: String {
            switch self {
            case .sonnet: "Use Sonnet instead of Opus"
            case .haiku: "Use Haiku for everyday questions"
            case .lookBackOff: "Stop searching earlier chats"
            case .learnsOff: "Stop skill suggestions"
            case .subagentsOff: "No subagents in Code"
            }
        }
        @MainActor func apply(_ settings: SettingsStore) {
            switch self {
            case .sonnet: settings.model = .sonnet
            case .haiku: settings.model = .haiku
            case .lookBackOff: settings.lookBack = false
            case .learnsOff: settings.learns = false
            case .subagentsOff: settings.subagents = false
            }
        }
        @MainActor func applies(_ settings: SettingsStore) -> Bool {
            switch self {
            case .sonnet: settings.model == .opus || settings.model == AIModel(.claudeCode, "opus")
            case .haiku: settings.model != .haiku && settings.model != AIModel(.claudeCode, "haiku")
            case .lookBackOff: settings.lookBack
            case .learnsOff: settings.learns
            case .subagentsOff: settings.subagents
            }
        }
    }

    struct Advice: Equatable, Identifiable { var change: Change; var why: String; var id: String { change.rawValue } }

    /// What the advisor reads: numbers and switches only, never your chats.
    func facts(_ settings: SettingsStore) -> String {
        func percent(_ w: Window?) -> String { w.map { "\(Int(($0.used * 100).rounded()))%, resets \($0.resets.formatted(date: .abbreviated, time: .shortened))" } ?? "unknown" }
        let week = spent(since: weekStart), month = spent(since: monthStart)
        func split(_ s: (dollars: Double, tokens: Int, by: [(feature: String, dollars: Double)])) -> String {
            s.by.map { "\($0.feature) $\(String(format: "%.2f", $0.dollars))" }.joined(separator: ", ")
        }
        return """
            Plan limits: 5 hours \(percent(limits?.fiveHours)); week \(percent(limits?.week)); extra paid usage \(limits?.extra == true ? "ON" : "off").
            Bloub this week: $\(String(format: "%.2f", week.dollars)) at API prices (\(split(week))). This month: $\(String(format: "%.2f", month.dollars)) (\(split(month))).
            Settings: model \(settings.model.name); searching earlier chats \(settings.lookBack ? "on" : "off"); skill suggestions \(settings.learns ? "on" : "off"); subagents in Code \(settings.subagents ? "on" : "off").
            Changes you may suggest (ids): \(Change.allCases.filter { $0.applies(settings) }.map { "\($0.rawValue): \($0.title)" }.joined(separator: "; ")).
            """
    }

    static let advisePrompt = """
        You help someone use a little less of their Claude plan in Bloub, a Mac assistant, without losing what they rely \
        on. From the numbers, pick the 2 to 4 changes that save the most for what they cost them; for each give its id \
        and one short sentence why, with a rough saving if the numbers allow it ("Code is 60% of your use; …"). Only use \
        ids from the list. If nothing is worth changing, return an empty list.
        """
    static let adviseSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["changes"],
        "properties": ["changes": ["type": "array", "items": ["type": "object", "additionalProperties": false, "required": ["id", "why"],
                                                          "properties": ["id": ["type": "string"], "why": ["type": "string"]]]]],
    ]

    /// The advisor's answer, keeping only changes from the list that still apply.
    static func advice(from answer: [String: Any]?, settings: SettingsStore) -> [Advice] {
        var seen = Set<Change>()
        return (answer?["changes"] as? [[String: Any]] ?? []).compactMap { item in
            guard let change = Change(rawValue: item["id"] as? String ?? ""), change.applies(settings), seen.insert(change).inserted else { return nil }
            return Advice(change: change, why: String((item["why"] as? String ?? "").prefix(240)))
        }
    }

    func advise(_ settings: SettingsStore, helper: Helper?) async -> [Advice]? {
        guard let answer = await PlanUsage.$feature.withValue("Other", operation: { await helper?.ask(Self.advisePrompt, facts(settings), schema: Self.adviseSchema) })
        else { return nil }
        return Self.advice(from: answer, settings: settings)
    }
}
