import Foundation
import SQLite3

/// Your messages and mail, for Bloub on his own (Ben, 27 Nov): off until you switch them on. Reading iMessage needs
/// Full Disk Access; the Mail app and sending need macOS's permission to control those apps. Sending only after your
/// click (see `Autopilot.approve`).

nonisolated struct Incoming: Equatable, Sendable {
    var from: String, text: String, date: Date
    var chat = ""
    var line: String {
        "\(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) from \(from)\(chat.isEmpty ? "" : " in “\(chat)”"): "
            + String(text.replacingOccurrences(of: "\n", with: " ").prefix(500))
    }
}

protocol MessageSource: AnyObject {
    var readable: Bool { get }
    func recent(since: Date) throws -> [Incoming] // oldest first
    func send(_ text: String, to: String) async throws
}

nonisolated struct Letter: Equatable, Sendable {
    var from: String, subject: String, start: String, date: Date
    var line: String {
        "\(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) from \(from) | \(subject) | "
            + String(start.replacingOccurrences(of: "\n", with: " ").prefix(400))
    }
}

protocol MailSource: AnyObject {
    func recent(since: Date) async throws -> [Letter]
    func send(to: String, subject: String, body: String) async throws
}

/// Runs a fixed AppleScript; your words go in as arguments, never into the script itself.
nonisolated enum Script {
    static func run(_ script: String, _ arguments: [String], timeout: TimeInterval = 60) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            let process = Process(), out = Pipe(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script] + arguments
            process.standardOutput = out
            process.standardError = errors
            nonisolated(unsafe) let stop = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            DispatchQueue.global().async {
                do { try process.run() } catch { stop.cancel(); return done.resume(throwing: error) }
                let said = out.fileHandleForReading.readDataToEndOfFile(), wrong = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                if process.terminationStatus == 0 { return done.resume(returning: String(decoding: said, as: UTF8.self)) }
                let why = String(decoding: wrong, as: UTF8.self)
                done.resume(throwing: MCPError.failed(why.contains("-1743")
                    ? "macOS hasn't allowed it: System Settings → Privacy & Security → Automation."
                    : "That didn't work: \(why.prefix(200))"))
            }
        }
    }
}

/// iMessage, read from the Messages app's own database (read only).
final class MacMessages: MessageSource {
    private let file = URL.homeDirectory.appending(path: "Library/Messages/chat.db")

    var readable: Bool { FileManager.default.isReadableFile(atPath: file.path) && (try? recent(since: .now)) != nil }

    func recent(since: Date) throws -> [Incoming] { try Self.read(file, since: since) }

    static func read(_ file: URL, since: Date) throws -> [Incoming] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw MCPError.failed(noAccess) }
        let query = """
            SELECT m.date, m.text, m.attributedBody, h.id, c.display_name FROM message m
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            LEFT JOIN chat_message_join j ON j.message_id = m.ROWID
            LEFT JOIN chat c ON c.ROWID = j.chat_id
            WHERE m.is_from_me = 0 AND m.date > ? ORDER BY m.date DESC LIMIT 200
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw MCPError.failed(noAccess) }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSinceReferenceDate * 1_000_000_000)) // since 2001, in billionths
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        var found: [Incoming] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var words = text(1)
            if words.isEmpty, let bytes = sqlite3_column_blob(statement, 2) { // newer macOS keeps the words here
                words = Self.words(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2))))
            }
            guard !words.isEmpty else { continue }
            let date = Date(timeIntervalSinceReferenceDate: Double(sqlite3_column_int64(statement, 0)) / 1_000_000_000)
            found.append(Incoming(from: text(3).isEmpty ? "unknown" : text(3), text: words, date: date, chat: text(4)))
        }
        return found.reversed()
    }

    static let noAccess = "Bloub can't read your messages: switch on Full Disk Access for him in System Settings → Privacy & Security."

    /// The words out of Apple's old "typedstream" form of an attributed string.
    static func words(_ data: Data) -> String {
        // `NSUnarchiver` is the only reader of this form; Apple deprecated it without a replacement.
        guard let type = NSClassFromString("NSUnarchiver") as? NSObject.Type,
              let value = type.perform(NSSelectorFromString("unarchiveObjectWithData:"), with: data)?.takeUnretainedValue() as? NSAttributedString
        else { return "" }
        return value.string.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `service` and (in Mail) `words` are the apps' own words: as variable names the scripts fail.
    nonisolated static let sendScript = """
        on run {who, what}
            tell application "Messages"
                set myAccount to 1st account whose service type = iMessage
                send what to participant who of myAccount
            end tell
        end run
        """

    func send(_ text: String, to handle: String) async throws {
        _ = try await Script.run(Self.sendScript, [handle, text])
    }
}

/// The Mail app: its inbox while it is open, and sending.
final class MacMail: MailSource {
    nonisolated static let readScript = """
        on run {secs}
            if application "Mail" is not running then return ""
            set cutoff to (current date) - (secs as integer)
            set out to ""
            tell application "Mail"
                set found to (messages of inbox whose date received > cutoff)
                set n to 0
                repeat with m in found
                    set n to n + 1
                    if n > 25 then exit repeat
                    set body to ""
                    try
                        set body to (content of m)
                        if (length of body) > 600 then set body to text 1 thru 600 of body
                    end try
                    set age to ((current date) - (date received of m))
                    set out to out & (age as text) & character id 31 & (sender of m) & character id 31 & (subject of m) & character id 31 & body & character id 30
                end repeat
            end tell
            return out
        end run
        """

    nonisolated static let sendScript = """
        on run {toAddress, theSubject, theBody}
            tell application "Mail"
                set m to make new outgoing message with properties {subject:theSubject, content:theBody, visible:false}
                tell m to make new to recipient at end of to recipients with properties {address:toAddress}
                send m
            end tell
        end run
        """

    func recent(since: Date) async throws -> [Letter] {
        let seconds = Int(max(60, Date.now.timeIntervalSince(since)))
        let said = try await Script.run(Self.readScript, [String(seconds)])
        return Self.letters(said)
    }

    static func letters(_ said: String, now: Date = .now) -> [Letter] {
        said.split(separator: "\u{1E}").compactMap { row in
            let parts = row.split(separator: "\u{1F}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let age = Double(parts[0].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) else { return nil }
            return Letter(from: parts[1], subject: parts[2], start: parts[3], date: now - age)
        }.sorted { $0.date < $1.date }
    }

    func send(to: String, subject: String, body: String) async throws {
        _ = try await Script.run(Self.sendScript, [to, subject, body])
    }
}

#if DEBUG
/// Test runs: made-up messages; "sending" only notes what would have gone out.
final class DemoMessages: MessageSource {
    var readable = true
    var incoming: [Incoming] = []
    private(set) var sent: [(to: String, text: String)] = []
    func recent(since: Date) throws -> [Incoming] { incoming.filter { $0.date > since } }
    func send(_ text: String, to: String) async throws { sent.append((to, text)) }
}

final class DemoMail: MailSource {
    var letters: [Letter] = []
    private(set) var sent: [String] = []
    func recent(since: Date) async throws -> [Letter] { letters.filter { $0.date > since } }
    func send(to: String, subject: String, body: String) async throws { sent.append(to) }
}
#endif
