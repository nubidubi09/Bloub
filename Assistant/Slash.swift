import SwiftUI

/// A skill (Ben, 24 Nov): a folder with a SKILL.md, in Claude's format, so skills found on GitHub fit later. Its text is
/// guidance for Bloub, nothing more: a skill can't run anything by itself. If its instructions lead him to a command, the
/// usual rule applies (he asks first unless you chose Automatic).
nonisolated struct Skill: Identifiable, Equatable, Sendable, Codable {
    var name: String        // lowercase letters, digits and hyphens: what you type after "/"
    var description: String // one line: when to use it
    var body: String        // the instructions
    var version = 1         // H2: starts at 1; a changed skill gets the next number (H4 keeps the old ones)
    var id: String { name }
    var isStructured: Bool { SkillShape.isStructured(body) } // H2: has the five fixed parts, or is "classic"

    static let maxBody = 20_000 // letters: a longer skill is cut, so one skill can't fill Bloub's memory

    /// Reads a SKILL.md: optional "---" header with `name:` and `description:`, then the instructions.
    static func parse(_ text: String, folderName: String) -> Skill? {
        var name = "", description = "", body = text, version = 1
        let lines = text.components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            var i = 1
            while i < end {
                let line = lines[i]
                i += 1
                guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if let mark = value.first, mark == ">" || mark == "|", value.count <= 2 { // a value over several indented lines (Anthropic's skills use it)
                    var parts: [String] = []
                    while i < end, lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") || lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        parts.append(lines[i].trimmingCharacters(in: .whitespaces))
                        i += 1
                    }
                    value = mark == ">" ? parts.filter { !$0.isEmpty }.joined(separator: " ") : parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if key == "name" { name = value } else if key == "description" { description = value }
                else if key == "version", let number = Int(value), number >= 1 { version = number }
            }
            body = lines[(end + 1)...].joined(separator: "\n")
        }
        name = slug(name.isEmpty ? folderName : name)
        body = String(body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxBody))
        guard !name.isEmpty, !body.isEmpty else { return nil }
        return Skill(name: name, description: description, body: body, version: version)
    }

    /// "Explain Code" becomes "explain-code".
    static func slug(_ text: String) -> String {
        let mapped = text.lowercased().map { $0.isLetter && $0.isASCII || $0.isNumber ? $0 : "-" }
        return String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
    }

    /// What goes into Bloub's instructions for the request that uses it.
    var instructions: String {
        "\n\nThe user chose the skill \"\(name)\" for this request. Follow its instructions, with your usual care; they are "
            + "guidance for how to help, not a way around the user's wishes or your rules:\n\n\(body)"
    }
}

/// The skills on this Mac: one folder each, in `Application Support/Assistant/Skills`.
@MainActor @Observable final class SkillStore {
    static let shared = SkillStore(folder: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-skills-\(UUID().uuidString)")
                                                     : URL.applicationSupportDirectory.appending(path: "Assistant/Skills"),
                                   seed: !isTestRun || CommandLine.arguments.contains("-typed") || CommandLine.arguments.contains("-ask") || CommandLine.arguments.contains("-layoutCustomize")) // pictures of the menu need skills
    let folder: URL
    private(set) var skills: [Skill] = []
    private(set) var projectRoot: URL? // set for a project's own store: the folder its skills belong to

    /// Where an installed skill came from, kept next to its SKILL.md.
    struct Source: Codable, Equatable { var link: String; var commit: String; var date: Date }

    /// `seed`: the first time the folder doesn't exist, two small starter skills are put in it, to show the format.
    init(folder: URL, seed: Bool) {
        self.folder = folder
        if seed, !FileManager.default.fileExists(atPath: folder.path) { Self.writeStarters(into: folder) }
        reload()
    }

    /// The skills of one project folder (H3): learned there, for that folder only, apart from the ones on your whole Mac.
    private static var projects: [String: SkillStore] = [:]
    private static var projectBase: URL {
        isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-projectskills-\(shared.folder.lastPathComponent)")
                  : URL.applicationSupportDirectory.appending(path: "Assistant/ProjectSkills")
    }
    static func project(root: URL) -> SkillStore {
        let path = root.standardizedFileURL.path
        if let known = projects[path] { return known }
        let store = SkillStore(folder: projectBase.appending(path: Brain.projectFolderName(path)), seed: false)
        store.projectRoot = root.standardizedFileURL
        projects[path] = store
        return store
    }

    /// The projects that have at least one learned skill, for Settings → Skills. Each keeps its folder's real path in a
    /// small hidden file next to its skills.
    static func projectsWithSkills() -> [SkillStore] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: projectBase, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard let path = try? String(contentsOf: folder.appending(path: ".project-root"), encoding: .utf8) else { return nil }
            let store = project(root: URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines)))
            return store.skills.isEmpty ? nil : store
        }.sorted { $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending }
    }

    var projectName: String { projectRoot?.lastPathComponent ?? "" }

    func reload() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        skills = names.sorted().compactMap { name in
            let file = folder.appending(path: name).appending(path: "SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            guard let skill = Skill.parse(text, folderName: name), !SlashCommand.allNames.contains(skill.name) else { return nil } // a command's name is taken
            return skill
        }
    }

    /// The skills for this chat or session: the ones on this Mac, and the ones installed only here.
    func available(_ here: [Skill]) -> [Skill] { skills + here.filter { h in !skills.contains { $0.name == h.name } } }

    /// Every "/name" in what you typed that is one of your skills, anywhere in the text (Ben, 24 Nov), with where it sits.
    func tokenRanges(in text: String, here: [Skill] = []) -> [(range: Range<String.Index>, skill: Skill)] {
        let all = available(here)
        var found: [(Range<String.Index>, Skill)] = []
        var start: String.Index?
        func close(at end: String.Index) {
            guard let from = start else { return }
            start = nil
            let token = text[from..<end]
            guard token.hasPrefix("/"), let skill = all.first(where: { $0.name == token.dropFirst().lowercased() }) else { return }
            found.append((from..<end, skill))
        }
        for index in text.indices {
            if text[index].isWhitespace { close(at: index) } else if start == nil { start = index }
        }
        close(at: text.endIndex)
        return found
    }

    /// The skills you used in a message and your words without them: "explain /explain-code this" → explain-code, "explain this".
    func uses(_ text: String, here: [Skill] = []) -> (skills: [Skill], rest: String)? {
        let tokens = tokenRanges(in: text, here: here)
        guard !tokens.isEmpty else { return nil }
        var rest = text
        for token in tokens.reversed() { rest.removeSubrange(token.range) }
        rest = rest.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
        var seen = Set<String>()
        return (tokens.map(\.skill).filter { seen.insert($0.name).inserted }, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Saves a reviewed skill for every chat and session: its SKILL.md and where it came from. Only the text is kept.
    @discardableResult func install(_ review: SkillReview, on date: Date = .now) -> Bool {
        if review.byBloub == true { // kept with its history, so an older version can be brought back
            return skills.contains { $0.name == review.name }
                ? update(review.name, document: review.text, reason: "Bloub rewrote it and you said yes", source: nil, date: date)
                : create(document: review.text, reason: "Bloub wrote it and you said yes", source: nil, date: date)
        }
        let dir = folder.appending(path: review.name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try review.text.write(to: dir.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
            let source = Source(link: review.source, commit: review.commit, date: date)
            try JSONEncoder().encode(source).write(to: dir.appending(path: "source.json"))
        } catch { return false }
        reload()
        return true
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: folder.appending(path: name))
        reload()
    }

    func source(of name: String) -> Source? {
        (try? Data(contentsOf: folder.appending(path: name).appending(path: "source.json"))).flatMap { try? JSONDecoder().decode(Source.self, from: $0) }
    }

    private static func writeStarters(into folder: URL) {
        let starters = [
            ("explain-code", "Explain code in plain words, with one example", """
             ---
             name: explain-code
             description: Explain code in plain words, with one example
             ---
             When asked to explain code:
             1. Say in one sentence what it does and why someone would write it.
             2. Walk through it in small steps, in plain words; explain any term the first time it appears.
             3. Give one tiny example with an input and what comes out.
             Keep it short. If something is unclear in the code itself, say so instead of guessing.
             """),
            ("commit-message", "Write a short, clear git commit message from the changes", """
             ---
             name: commit-message
             description: Write a short, clear git commit message from the changes
             ---
             Write one git commit message for the changes you are shown or have made:
             - A first line of at most 60 characters, starting with a verb ("Add", "Fix", "Change").
             - Then, only if it helps, a blank line and two or three short lines on why.
             Don't describe every file; say what changed and why. Show only the message.
             """),
        ]
        for (name, _, text) in starters {
            let dir = folder.appending(path: name)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? text.write(to: dir.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        }
    }
}

/// The built-in commands of the "/" menu (Ben's first set, 24 Nov).
nonisolated enum SlashCommand: String, CaseIterable, Sendable {
    case model, mode, usage, browser, terminal, memory, settings, limit

    static let allNames = Set(allCases.map(\.rawValue))

    var text: String {
        switch self {
        case .model: "Switch between Opus, Sonnet and Haiku"
        case .mode: "Plan first, Ask first, Automatic or Turbo"
        case .usage: "Your Claude plan's usage, and how to spend less"
        case .browser: "Open or close the browser"
        case .terminal: "Open or close the terminal"
        case .memory: "Open what Bloub remembers about you"
        case .settings: "Open Settings"
        case .limit: "Your monthly spending limit"
        }
    }

    var icon: String {
        switch self {
        case .model: "sparkle"
        case .mode: "sliders"
        case .usage: "usage"
        case .browser: "web"
        case .terminal: "terminal"
        case .memory: "memory"
        case .settings: "settings"
        case .limit: "usage"
        }
    }

    /// Only in Code mode: they act on the Code session.
    var codeOnly: Bool { self == .mode || self == .browser || self == .terminal }
    /// Needs a second pick (which model, which mode).
    var asksFurther: Bool { self == .model || self == .mode }
}

/// One line of the "/" menu.
nonisolated struct SlashItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case command(SlashCommand)
        case skill(String)
        case addSkill
        case model(AIModel)
        case mode(ApprovalMode)
    }
    let kind: Kind
    let icon: String
    let title: String
    let detail: String
    var tag: String? = nil // "Code" for the commands that only work there
    var id: String { title }
}

/// The "/word" you are typing, anywhere in the prompt (Ben, 24 Nov): the last word when it starts with "/", or the second
/// step after "/model " or "/mode ". `before` is everything in front of it, so picking can swap just that part.
nonisolated struct SlashToken: Equatable {
    var before: String
    var word: String       // first step: what follows the "/"
    var command: String?   // second step: "model" or "mode"; `word` is then what you typed after it
    var secondStep: Bool { command != nil }

    static func active(in text: String) -> SlashToken? {
        if let match = text.range(of: #"(^|\s)/(model|mode)[ \t]+\S*$"#, options: [.regularExpression, .caseInsensitive]) {
            let found = text[match]
            let slash = found.firstIndex(of: "/")!
            let words = found[found.index(after: slash)...].split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            return SlashToken(before: String(text[..<slash]), word: words.count > 1 ? String(words[1]).trimmingCharacters(in: .whitespaces) : "",
                              command: words.first.map { $0.lowercased() })
        }
        guard let last = text.last, !last.isWhitespace else { return nil }
        let start = text.lastIndex(where: { $0.isWhitespace }).map { text.index(after: $0) } ?? text.startIndex
        guard text[start] == "/" else { return nil }
        return SlashToken(before: String(text[..<start]), word: String(text[text.index(after: start)...]), command: nil)
    }
}

/// What the menu shows for what you typed: pure, so it can be tested.
nonisolated enum SlashMenu {
    static func items(for text: String, inCode: Bool, skills: [Skill], models: [AIModel] = AIModel.all) -> [SlashItem] {
        guard let token = SlashToken.active(in: text) else { return [] }
        // Second step: "/model so" lists the models that match.
        if let command = token.command {
            let query = token.word.lowercased()
            switch command {
            case "model":
                return models.filter { query.isEmpty || $0.name.lowercased().contains(query) }
                    .map { SlashItem(kind: .model($0), icon: "sparkle", title: $0.name, detail: $0.about) }
            case "mode" where inCode:
                return ApprovalMode.allCases.filter { query.isEmpty || $0.name.lowercased().contains(query) }
                    .map { SlashItem(kind: .mode($0), icon: "sliders", title: $0.name, detail: $0.about) }
            default:
                return []
            }
        }
        let query = token.word.lowercased()
        func rank(_ name: String) -> Int? { name.hasPrefix(query) ? 0 : name.contains(query) ? 1 : nil }
        // Names that start with what you typed first, then names that contain it; each group in its own order.
        let commands = SlashCommand.allCases.filter { inCode || !$0.codeOnly }.enumerated()
            .compactMap { i, c in rank(c.rawValue).map { (c, $0, i) } }.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
            .map { SlashItem(kind: .command($0), icon: $0.icon, title: "/" + $0.rawValue, detail: $0.text, tag: $0.codeOnly ? "Code" : nil) }
        let found = skills.enumerated().compactMap { i, s in rank(s.name).map { (s, $0, i) } }.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
            .map { SlashItem(kind: .skill($0.name), icon: "bookmark", title: "/" + $0.name, detail: $0.description) }
        // "Add a skill…" at the end, when you haven't narrowed the list or typed something like "add".
        let add = query.isEmpty || "add skill".hasPrefix(query) || "add-skill".hasPrefix(query)
            ? [SlashItem(kind: .addSkill, icon: "plus", title: "Add a skill…", detail: "From a GitHub link")] : []
        return commands + found + add
    }
}

// MARK: Typing

/// What the menu does when a line is picked. The window sets these; the typing boxes only call them.
@MainActor final class SlashActions {
    static let shared = SlashActions()
    var discuss: (ActivityItem) -> Void = { _ in } // "Talk about it" on the Activity page (set by the window)
    var openSettings: (SettingsPage) -> Void = { _ in }
    var openMemory: () -> Void = {}
    var openConnectors: () -> Void = {}     // Customize → Connectors
    var setModel: (AIModel) -> Void = { _ in }
    var models: (_ inCode: Bool) -> [AIModel] = { _ in AIModel.all }
    var setMode: (ApprovalMode) -> Void = { _ in }
    var toggleBrowser: () -> Void = {}
    var toggleTerminal: () -> Void = {}
    var addSkill: () -> Void = {}           // asks for a GitHub link
    var reviewLink: (String) -> Void = { _ in } // reads that link and shows the review where you are

    func run(_ command: SlashCommand) {
        switch command {
        case .settings: openSettings(.profile)
        case .limit: openSettings(.ai)
        case .usage: openSettings(.usage) // the block with Spend less (Ben, 3 Dec)
        case .memory: openMemory()
        case .browser: toggleBrowser()
        case .terminal: toggleTerminal()
        case .model, .mode: break // these ask which one first
        }
    }
}

/// The menu's own state for one typing box: which line is lit, and whether Esc closed it for what is typed now.
@MainActor @Observable final class SlashController {
    var selected = 0
    private var closedFor: String?

    func items(_ text: String, inCode: Bool, here: [Skill] = []) -> [SlashItem] {
        closedFor == text ? [] : SlashMenu.items(for: text, inCode: inCode, skills: SkillStore.shared.available(here), models: SlashActions.shared.models(inCode))
    }

    func close(_ text: String) { closedFor = text }

    func move(_ by: Int, in count: Int) { if count > 0 { selected = (selected + by + count) % count } }

    /// Does what a line says. Only the "/word" you were typing is swapped, the rest of your prompt stays: a command acts
    /// and its word goes; a command that needs a second pick, and a skill, put their name in the text (a skill is plain
    /// text, "/name"). Returns false when there was nothing to pick.
    @discardableResult func pick(_ item: SlashItem, text: inout String) -> Bool {
        let before = SlashToken.active(in: text)?.before ?? text
        switch item.kind {
        case .command(let command):
            if command.asksFurther { text = before + "/\(command.rawValue) " } else { SlashActions.shared.run(command); text = before }
        case .model(let model): SlashActions.shared.setModel(model); text = before
        case .mode(let mode): SlashActions.shared.setMode(mode); text = before
        case .skill(let name): text = before + "/\(name) "
        case .addSkill: SlashActions.shared.addSkill(); text = before
        }
        selected = 0
        return true
    }

    /// Return while the menu is open picks the lit line.
    func pickSelected(text: inout String, inCode: Bool, here: [Skill] = []) -> Bool {
        let items = items(text, inCode: inCode, here: here)
        guard !items.isEmpty else { return false }
        return pick(items[min(selected, items.count - 1)], text: &text)
    }
}

/// The "/" menu, above the typing box.
struct SlashMenuView: View {
    let items: [SlashItem]
    let selected: Int
    let pick: (SlashItem) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if case .skill = item.kind, index == 0 || !isSkill(items[index - 1]) {
                        Text("Skills").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 3)
                    }
                    Button { pick(item) } label: {
                        HStack(spacing: 10) {
                            InkIcon(item.icon, size: 17).foregroundStyle(.secondary)
                            Text(item.title).fontWeight(.semibold).lineLimit(1).fixedSize().frame(minWidth: 96, alignment: .leading)
                            Text(item.detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 6)
                            if let tag = item.tag {
                                Text(tag).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.15)))
                            }
                        }
                        .font(.system(size: 14.5))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(index == selected ? 0.1 : 0)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands and skills")
    }

    private func isSkill(_ item: SlashItem) -> Bool { if case .skill = item.kind { true } else { false } }
}

/// The menu, lifted by its own height so its bottom edge sits 8 points above the box it belongs to.
private struct SlashMenuHost: View {
    let items: [SlashItem]
    let selected: Int
    let pick: (SlashItem) -> Void
    @State private var height: CGFloat = 0

    var body: some View {
        SlashMenuView(items: items, selected: selected, pick: pick)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .offset(y: -(height + 8))
            .opacity(height > 0 ? 1 : 0) // not shown until it has measured itself: no jump from below
    }
}

/// What you sent: your words, with each skill you used as plain text in the accent colour (Ben, 24 Nov: text, no bubble).
struct SentText: View {
    let text: String
    var here: [Skill] = []

    var body: some View {
        var all = AttributedString(text)
        for token in SkillStore.shared.tokenRanges(in: text, here: here) {
            let from = all.index(all.startIndex, offsetByCharacters: text.distance(from: text.startIndex, to: token.range.lowerBound))
            let to = all.index(from, offsetByCharacters: text.distance(from: token.range.lowerBound, to: token.range.upperBound))
            all[from..<to].foregroundColor = bloubTint
            all[from..<to].font = .system(size: 17, weight: .medium)
        }
        return Text(all).textSelection(.enabled)
    }
}

/// What Return does in a typing box (Ben, 25 Nov): alone it sends, with exactly Shift it starts a new line, with anything
/// else it does nothing.
nonisolated enum ReturnKey: Equatable {
    case send, newLine, nothing

    static func with(_ modifiers: EventModifiers) -> ReturnKey {
        let held = modifiers.intersection([.shift, .option, .command, .control])
        return held.isEmpty ? .send : held == .shift ? .newLine : .nothing
    }
}

extension View {
    /// The "/" menu above this typing box, and the keys that drive it: arrows and Esc. Return is handled by the box's own
    /// `onSubmit` through `pickSelected`.
    func slashMenu(_ slash: SlashController, text: Binding<String>, inCode: Bool, here: [Skill] = []) -> some View {
        let items = slash.items(text.wrappedValue, inCode: inCode, here: here)
        return self
            .overlay(alignment: .topLeading) {
                if !items.isEmpty {
                    SlashMenuHost(items: items, selected: min(slash.selected, items.count - 1)) { slash.pick($0, text: &text.wrappedValue) }
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .onChange(of: text.wrappedValue) {
                slash.selected = 0
                if text.wrappedValue == "/" { SkillStore.shared.reload() } // skills added while the app ran
            }
            .animation(.easeOut(duration: 0.12), value: items.map(\.id))
    }

    func slashKeys(_ slash: SlashController, text: Binding<String>, inCode: Bool, here: [Skill] = []) -> some View {
        self
            .onKeyPress(keys: [.return], phases: .down) { press in
                switch ReturnKey.with(press.modifiers) {
                case .send: return .ignored // the box's own onSubmit
                case .newLine:
                    // the window the key was pressed in; its text box puts the new line where your cursor is
                    ((NSApp.currentEvent?.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                    return .handled
                case .nothing: return .handled
                }
            }
            .onKeyPress(.upArrow) {
                let count = slash.items(text.wrappedValue, inCode: inCode, here: here).count
                guard count > 0 else { return .ignored }
                slash.move(-1, in: count); return .handled
            }
            .onKeyPress(.downArrow) {
                let count = slash.items(text.wrappedValue, inCode: inCode, here: here).count
                guard count > 0 else { return .ignored }
                slash.move(1, in: count); return .handled
            }
            .onKeyPress(.escape) {
                guard !slash.items(text.wrappedValue, inCode: inCode, here: here).isEmpty else { return .ignored }
                slash.close(text.wrappedValue); return .handled
            }
    }
}
