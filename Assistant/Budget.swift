import AppKit
import SwiftUI

/// Your monthly spending cap (Ben, 24 Nov): set in Settings → AI, none until you set one. The money is yours (your own
/// key), so this is a promise Bloub keeps for you, counted on this Mac: Chat's answers plus Code's requests. At 85%
/// a message pops up once ("Change limit" or "Cancel": Bloub keeps answering); at 100% he stops asking Claude until you
/// raise the cap or the month ends.
@MainActor @Observable final class Budget {
    static let shared = Budget(file: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-spend-\(UUID().uuidString).json")
                                               : URL.applicationSupportDirectory.appending(path: "Assistant/spend.json"),
                               defaults: isTestRun ? UserDefaults(suiteName: "com.notchassistant.budget-test")! : .standard)

    enum Level: Int, Comparable { case fine, warning, reached
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    struct Spend: Codable, Equatable { var date: Date; var dollars: Double }

    /// Chat keeps its own cost per message; set at launch so the month adds up both.
    var chats: ChatStore?
    /// Set by the window: opens Settings on the AI page.
    @ObservationIgnored var openSettings: (() -> Void)?
    private(set) var code: [Spend] = []
    var cap: Double? { didSet { defaults.set(cap ?? 0, forKey: "monthlyCap"); acknowledged = .fine; save(ack: .fine) } }
    private(set) var acknowledged = Level.fine // the highest level you already saw the message for, this month
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults

    init(file: URL, defaults: UserDefaults) {
        self.file = file
        self.defaults = defaults
        let saved = defaults.double(forKey: "monthlyCap")
        cap = saved > 0 ? saved : nil
        if let data = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([Spend].self, from: data) { code = all }
        acknowledged = Level(rawValue: defaults.integer(forKey: Self.ackKey())) ?? .fine
    }

    private static func ackKey(_ now: Date = .now) -> String {
        let parts = Calendar.current.dateComponents([.year, .month], from: now)
        return "budgetAck-\(parts.year ?? 0)-\(parts.month ?? 0)"
    }

    static func monthStart(_ now: Date = .now) -> Date { Calendar.current.dateInterval(of: .month, for: now)?.start ?? now }

    /// Code's requests are recorded here; Chat's are on its messages.
    func record(_ dollars: Double, at date: Date = .now) {
        guard dollars > 0 else { return }
        code.append(Spend(date: date, dollars: dollars))
        if code.count > 5000 { code.removeFirst(code.count - 5000) }
        if let data = try? JSONEncoder().encode(code) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    func spent(since start: Date) -> Double {
        (chats?.spent(since: start) ?? 0) + code.filter { $0.date >= start }.map(\.dollars).reduce(0, +)
    }
    var spentToday: Double { spent(since: Calendar.current.startOfDay(for: .now)) }
    var spentThisMonth: Double { spent(since: Self.monthStart()) }

    /// How much of the cap is used, 0 to 1 (more when over); nil without a cap.
    var fraction: Double? { cap.map { spentThisMonth / $0 } }
    var level: Level {
        guard let fraction else { return .fine }
        return fraction >= 1 ? .reached : fraction >= 0.85 ? .warning : .fine
    }
    var reached: Bool { level == .reached }

    /// The ring's and the Usage page's colour: yellow above 70%, red above 90%, nil below.
    static let red = Color(red: 0.92, green: 0.27, blue: 0.27), yellow = Color(red: 0.95, green: 0.72, blue: 0.1)
    var tone: Color? {
        guard let fraction else { return nil }
        return fraction > 0.9 ? Self.red : fraction > 0.7 ? Self.yellow : nil
    }

    func acknowledge() { acknowledged = level; save(ack: level) }
    private func save(ack: Level) { defaults.set(ack.rawValue, forKey: Self.ackKey()) }

    static func money(_ dollars: Double) -> String { String(format: "$%.2f", dollars) }

    /// What Bloub says when he stops.
    var limitMessage: String {
        let first = Calendar.current.date(byAdding: .month, value: 1, to: Self.monthStart()) ?? .now
        return "You've reached your monthly limit of \(Self.money(cap ?? 0)). Raise it in Settings → AI, or wait until "
            + first.formatted(.dateTime.day().month(.wide)) + "."
    }
}

/// The one small ring next to the typing row. With a monthly limit it shows this month's spending, yellow from 70% and
/// red from 90% (Ben, 24 Nov: the second ring didn't fit); without one it is the memory ring as before. At 85% a
/// message pops up once.
struct UsageRing: View {
    let budget: Budget
    let memory: Double // how full Claude's memory of this chat is, 0 to 1
    @State private var open = false

    var body: some View {
        if let fraction = budget.fraction {
            Button { open.toggle() } label: {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.02, min(1, fraction)))
                        .stroke(budget.tone.map { AnyShapeStyle($0) } ?? AnyShapeStyle(ContextRing.gradient), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
                .padding(4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Spending: \(Budget.money(budget.spentThisMonth)) of \(Budget.money(budget.cap ?? 0)) this month")
            .accessibilityLabel("Spending \(Int((fraction * 100).rounded())) percent of your monthly limit")
            .popover(isPresented: $open, arrowEdge: .top) { message }
            .onChange(of: budget.level) { if budget.level > budget.acknowledged { open = true } }
            .onAppear { if budget.level > budget.acknowledged { open = true } }
        } else {
            ContextRing(used: memory)
        }
    }

    private var message: some View {
        let percent = Int(((budget.fraction ?? 0) * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            Text(budget.reached ? "You've reached your limit" : "You've used \(percent)% of your limit").font(.system(size: 14, weight: .semibold))
            Text("\(Budget.money(budget.spentThisMonth)) of \(Budget.money(budget.cap ?? 0)) this month. "
                 + (budget.reached ? "Bloub has stopped answering until you raise the limit or the month ends."
                                   : "At \(Budget.money(budget.cap ?? 0)) Bloub stops answering until you raise the limit or the month ends."))
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(String(format: "Bloub's memory of this chat: %.0f%% full", memory * 100))
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            HStack {
                Spacer()
                Button("Cancel") { budget.acknowledge(); open = false }.buttonStyle(SolidButtonStyle())
                Button("Change limit") { budget.acknowledge(); open = false; budget.openSettings?() }
                    .buttonStyle(SolidButtonStyle(prominent: true))
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}

/// A small text file of what went wrong and when, never your messages (Ben, 24 Nov): "2026-11-24 17:02 · chat · busy".
nonisolated enum ErrorLog {
    static let file = isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-errors-\(UUID().uuidString).log")
                                : URL.applicationSupportDirectory.appending(path: "Assistant/errors.log")

    /// Adds one line; the file keeps the last 300.
    static func record(_ failure: Claude.Failure, where place: String, at date: Date = .now) {
        let kind: String
        switch failure {
        case .noKey: kind = "no key"
        case .badKey: kind = "key refused"
        case .billing: kind = "no credit"
        case .busy: kind = "busy"
        case .rateLimit: kind = "rate limit"
        case .network: kind = "no connection"
        case .other(let detail): kind = "other: " + String(detail.prefix(120)) // Claude's own error text, which doesn't contain your messages
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH:mm"
        let line = "\(stamp.string(from: date)) · \(place) · \(kind)"
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append(line)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.suffix(300).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    @MainActor static func show() {
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "No errors yet.\n".write(to: file, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}

/// Settings → AI: the monthly limit. Empty means none.
struct LimitField: View {
    let budget: Budget
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Monthly limit").foregroundStyle(.secondary)
                Text("$").foregroundStyle(.secondary)
                GlassField(title: "no limit", text: $text).frame(width: 110)
                    .onChange(of: text) {
                        let value = Double(text.replacingOccurrences(of: ",", with: "."))
                        budget.cap = value.flatMap { $0 > 0 ? $0 : nil }
                    }
            }
            .font(.system(size: 15))
            Text("Bloub warns you at 85% and stops answering at 100%. Counted on this Mac, for Chat and Code together; it can't see "
                 + "other apps that use your key.")
                .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { text = budget.cap.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" }
    }
}
