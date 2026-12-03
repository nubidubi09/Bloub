import SwiftUI

/// The usage block (Ben, 3 Dec): Claude's limits, Bloub's week and month and what it went to, and Spend less.
/// Compact, so it sits beside the home screen without covering it; the suggestions open in their own popover.
struct PlanUsageCard: View {
    @Bindable var usage = PlanUsage.shared
    @State private var advising = false

    private func percent(_ window: PlanUsage.Window?) -> String { window.map { "\(Int(($0.used * 100).rounded()))%" } ?? "–" }
    private func money(_ dollars: Double) -> String { dollars < 0.01 && dollars > 0 ? "<$0.01" : String(format: "$%.2f", dollars) }

    private func bar(_ title: String, _ window: PlanUsage.Window?) -> some View {
        let used = min(1, max(0, window?.used ?? 0)), hot = used >= 0.9
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(percent(window)).fontWeight(.semibold).monospacedDigit().foregroundStyle(hot ? Color.orange : Color.primary)
            }
            .font(.system(size: 12))
            Capsule().fill(.primary.opacity(0.1)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { box in Capsule().fill(hot ? AnyShapeStyle(Color.orange) : AnyShapeStyle(bloubAccent)).frame(width: box.size.width * used) }
                }
        }
        .help(window.map { "Resets \($0.resets.formatted(.relative(presentation: .named)))" } ?? "Not known yet: it shows after your next answer")
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let week = usage.spent(since: usage.weekStart), month = usage.spent(since: usage.monthStart)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Text("Your Claude plan").font(.system(size: 13, weight: .bold))
                Spacer(minLength: 4)
                if usage.limits?.extra == true {
                    InkIcon("warning", size: 11).foregroundStyle(.orange)
                    Text("Extra usage on").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.orange)
                }
            }
            .help(usage.limits?.extra == true ? "Your weekly limit is used up: each answer now costs extra." : "")
            HStack(spacing: 14) { bar("5 hours", usage.limits?.fiveHours); bar("Week", usage.limits?.week) }
            Text("Bloub: \(money(week.dollars)) this week · \(money(month.dollars)) this month").font(.system(size: 12, weight: .medium)).monospacedDigit()
            if !month.by.isEmpty {
                Text(month.by.prefix(3).map { "\($0.feature) \(month.dollars > 0 ? Int(($0.dollars / month.dollars * 100).rounded()) : 0)%" }.joined(separator: " · "))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Button("Spend less") { advising = true }
                .buttonStyle(SolidButtonStyle(prominent: true))
                .help("A small AI reads only these numbers and your settings, never your chats, and suggests what to change.")
                .popover(isPresented: $advising, arrowEdge: .bottom) { SpendLess() }
        }
        .frame(width: 270, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))) // solid: nothing shows through
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 1))
        .help("Plan limits come from Claude; Bloub's dollars are at API prices, counted on this Mac (Claude doesn't report a month).")
    }
}

/// Spend less: the advisor's suggestions, each with Apply.
private struct SpendLess: View {
    @Bindable var settings = SettingsStore.shared
    @State private var advice: [PlanUsage.Advice]?
    @State private var applied: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Spend a bit less").font(.system(size: 14, weight: .bold))
            if let advice {
                if advice.isEmpty { Text("Nothing worth changing right now.").font(.system(size: 13)).foregroundStyle(.secondary) }
                ForEach(advice) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.change.title).font(.system(size: 13, weight: .semibold))
                        if !item.why.isEmpty { Text(item.why).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        Button(applied.contains(item.id) ? "Applied" : "Apply") {
                            item.change.apply(settings)
                            applied.insert(item.id)
                        }
                        .buttonStyle(SolidButtonStyle()).disabled(applied.contains(item.id))
                    }
                }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Working it out…").font(.system(size: 13)).foregroundStyle(.secondary) }
            }
        }
        .frame(width: 300, alignment: .leading)
        .padding(16)
        .task { advice = await PlanUsage.shared.advise(settings, helper: Helper(caller: AI.call, key: { SettingsStore.shared.key })) ?? [] }
    }
}

/// The small line in every chat and Code session: this week's limit; a click opens the block.
struct PlanUsageBadge: View {
    @Bindable var usage = PlanUsage.shared
    @State private var open = false

    var body: some View {
        if usage.visible {
            let week = usage.limits?.week?.used
            let warn = usage.limits?.extra == true || (week ?? 0) >= 0.9
            Button { open.toggle() } label: {
                HStack(spacing: 4) {
                    if warn { InkIcon("warning", size: 11) }
                    Text(week.map { "Plan \(Int(($0 * 100).rounded()))% this week" } ?? "Plan usage")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(warn ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(.primary.opacity(0.07)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .bottom) { PlanUsageCard().padding(4) }
            .accessibilityLabel(week.map { "Your Claude plan: \(Int(($0 * 100).rounded())) percent used this week" } ?? "Your Claude plan usage")
        }
    }
}

/// Under the typing box, beside the model (mockup 2, Ben picked it on 3 Dec): two small bars, orange when it costs extra.
/// A click opens the block with Spend less.
struct PlanUsageLine: View {
    @Bindable var usage = PlanUsage.shared
    @State private var open = false

    private func bar(_ window: PlanUsage.Window?) -> some View {
        let used = min(1, max(0, window?.used ?? 0)), hot = used >= 0.9
        return Capsule().fill(.primary.opacity(0.12)).frame(width: 46, height: 5)
            .overlay(alignment: .leading) { Capsule().fill(hot ? AnyShapeStyle(Color.orange) : AnyShapeStyle(bloubAccent)).frame(width: 46 * used) }
    }

    var body: some View {
        if usage.visible {
            let extra = usage.limits?.extra == true
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Text("5h"); bar(usage.limits?.fiveHours)
                    Text("Week").padding(.leading, 4); bar(usage.limits?.week)
                    if extra { Text("extra usage on").foregroundStyle(.orange).padding(.leading, 2) }
                }
                .font(.system(size: 12.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .fixedSize()
            .popover(isPresented: $open, arrowEdge: .top) { PlanUsageCard().padding(4) }
            .help(usage.limits.map { l in "5 hours \(Int(((l.fiveHours?.used ?? 0) * 100).rounded()))% · week \(Int(((l.week?.used ?? 0) * 100).rounded()))%. Click for more." } ?? "Your Claude plan")
            .accessibilityLabel("Your Claude plan: 5 hours \(Int(((usage.limits?.fiveHours?.used ?? 0) * 100).rounded())) percent, week \(Int(((usage.limits?.week?.used ?? 0) * 100).rounded())) percent\(extra ? ", extra usage on" : "")")
        }
    }
}

extension View {
    /// Its own row above a chat or Code session, so it never sits on a message.
    func planUsageRow() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if PlanUsage.shared.visible { HStack { Spacer(); PlanUsageBadge() }.padding(.horizontal, 14).padding(.top, 8) }
        }
    }
}
