import Foundation
import Testing
@testable import Assistant

/// Your Claude plan's usage block (Ben, 3 Dec): Claude Code's own report, Bloub's count, and Spend less.
@MainActor struct PlanUsageTests {
    private func store() -> PlanUsage { PlanUsage(file: FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID()).json")) }

    /// The limits line exactly as Claude Code 2.1.335 wrote it on 3 Dec.
    @Test func claudeCodesLimitsLineIsRead() throws {
        let line = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1796414400,"rateLimitType":"seven_day","overageStatus":"allowed","isUsingOverage":true,"overageInUse":true,"unifiedWindows":{"five_hour":{"utilization":0.07,"resetsAt":1796328000,"status":"allowed"},"seven_day":{"utilization":1,"resetsAt":1796414400,"status":"rejected"}}}}"#
        let limits = try #require(PlanUsage.parse(line)?.limits)
        #expect(limits.fiveHours?.used == 0.07 && limits.week?.used == 1 && limits.extra)
        #expect(limits.week?.resets == Date(timeIntervalSince1970: 1796414400))
        let result = try #require(PlanUsage.parse(#"{"type":"result","total_cost_usd":0.5,"usage":{"input_tokens":2,"cache_creation_input_tokens":2755,"cache_read_input_tokens":649,"output_tokens":5}}"#))
        #expect(result.dollars == 0.5 && result.tokens == 3411 && result.limits == nil)
        #expect(PlanUsage.parse(#"{"type":"assistant"}"#) == nil)
    }

    @Test func weekAndMonthAreSplitByWhatTheyWereFor() {
        let usage = store()
        usage.note(limits: nil, record: .init(date: .now, feature: "Code", tokens: 10, dollars: 3))
        usage.note(limits: nil, record: .init(date: .now, feature: "Chat", tokens: 5, dollars: 1))
        usage.note(limits: nil, record: .init(date: .now - 90 * 86_400, feature: "Chat", tokens: 5, dollars: 9)) // too old: dropped
        let week = usage.spent(since: usage.weekStart)
        #expect(week.dollars == 4 && week.tokens == 15 && week.by.map(\.feature) == ["Code", "Chat"])
        #expect(usage.records.count == 2 && usage.visible)
    }

    @Test func spendLessOnlyOffersKnownChangesThatStillApply() {
        let settings = SettingsStore.shared
        let (model, lookBack) = (settings.model, settings.lookBack)
        defer { (settings.model, settings.lookBack) = (model, lookBack) }
        (settings.model, settings.lookBack) = (.opus, false)
        let answer: [String: Any] = ["changes": [["id": "model-sonnet", "why": "Opus costs most."], ["id": "look-back-off", "why": "x"],
                                                 ["id": "delete-everything", "why": "x"], ["id": "model-sonnet", "why": "again"]]]
        let advice = PlanUsage.advice(from: answer, settings: settings)
        #expect(advice.map(\.change) == [.sonnet]) // unknown, already-off and repeated ones are dropped
        advice[0].change.apply(settings)
        #expect(settings.model == .sonnet)
        #expect(!usageFacts(settings).contains("look-back-off") && usageFacts(settings).contains("model-haiku"))
    }
    private func usageFacts(_ settings: SettingsStore) -> String { store().facts(settings) }

    @Test func theAdvisorReadsNumbersNeverChats() async {
        let claude = ScriptedClaude([[["type": "text", "text": #"{"changes":[{"id":"skill-suggestions-off","why":"Saves a request per answer."}]}"#]]])
        let settings = SettingsStore.shared
        let learns = settings.learns
        defer { settings.learns = learns }
        settings.learns = true
        let usage = store()
        usage.note(limits: nil, record: .init(date: .now, feature: "Chat", tokens: 5, dollars: 1))
        let advice = await usage.advise(settings, helper: Helper(caller: claude.call, key: { "k" }))
        #expect(advice?.map(\.change) == [.learnsOff])
        let sent = String(describing: claude.sent.first?["messages"] ?? "")
        #expect(sent.contains("Chat $1.00") && !sent.contains("messages\": [") )
    }
}
