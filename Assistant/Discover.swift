import SwiftUI

// Security (Ben, 3 Dec): skills and plugins from GitHub are untrusted text until you have reviewed them.
// - Nothing from GitHub is installed or run without your click on the review card. The scan is the app's own reading;
//   no skill text reaches Claude before you install it.
// - Only text is kept: SKILL.md files and plugin commands (as skills). Scripts, program files, hooks and agents are never
//   downloaded, installed or run.
// - A plugin's connectors come in switched off, with every tool on "Ask". A program still needs your OK of its exact
//   command before it runs, a web server your sign-in.

/// The catalogs are read at most once a day and kept in Application Support, so they still show when you're offline.
nonisolated enum DailyCache {
    private struct Saved<T: Codable>: Codable { var fetched: Date; var items: T }

    static func isFresh(_ fetched: Date?, now: Date = .now) -> Bool {
        guard let fetched else { return false }
        return fetched <= now && now.timeIntervalSince(fetched) < 86_400
    }

    static func read<T: Codable>(_ type: T.Type, from file: URL) -> (fetched: Date, items: T)? {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved<T>.self, from: data) else { return nil }
        return (saved.fetched, saved.items)
    }

    static func write<T: Codable>(_ items: T, fetched: Date, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(fetched: fetched, items: items)).write(to: file, options: .atomic)
    }

    /// Test runs never reach GitHub: they look offline unless a test brings its own stand-in.
    static let offline: SkillFetcher.Fetch = { _ in throw SkillFetcher.Problem.network }
}

/// One skill of a catalog, read at one exact commit and already scanned (its review is what you see before installing).
nonisolated struct CatalogSkill: Codable, Equatable, Identifiable, Sendable {
    var review: SkillReview
    var id: String { review.name }
    var checked: Bool { !review.flagged } // "checked": the scan found nothing to warn about
}

/// Customize → Skills → Discover: Anthropic's skills (github.com/anthropics/skills), read once a day.
@Observable final class DiscoverStore {
    static let shared = DiscoverStore(folder: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-discover-\(UUID().uuidString)")
                                                        : URL.applicationSupportDirectory.appending(path: "Assistant/Discover"),
                                      fetch: isTestRun && !CommandLine.arguments.contains("-liveGitHub") ? DailyCache.offline : SkillFetcher.live) // -liveGitHub: a self-test against the real GitHub
    /// The most recent chat's title and your words in it, for "Suggested for …". Set by the app; read on this Mac only.
    static var recentChat: () -> (title: String, text: String)? = { nil }

    nonisolated static let repository = GitHubLink(owner: "anthropics", repo: "skills", ref: "main", path: "skills")

    private(set) var skills: [CatalogSkill] = []
    private(set) var fetched: Date?
    private(set) var loading = false
    private(set) var problem: String?
    let folder: URL
    @ObservationIgnored var fetch: SkillFetcher.Fetch
    private var file: URL { folder.appending(path: "skills.json") }

    init(folder: URL, fetch: @escaping SkillFetcher.Fetch) {
        self.folder = folder
        self.fetch = fetch
        if let saved = DailyCache.read([CatalogSkill].self, from: file) { (fetched, skills) = (saved.fetched, saved.items) }
    }

    /// Reads the catalog again when the copy here is a day old (or you ask). Offline, the copy stays.
    func refresh(force: Bool = false, now: Date = .now) async {
        guard force || !DailyCache.isFresh(fetched, now: now), !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let found = try await Self.read(fetch: fetch)
            (skills, fetched, problem) = (found, now, nil)
            DailyCache.write(found, fetched: now, to: file)
        } catch {
            problem = fetched.map { "Couldn't reach GitHub just now. This is the list from \($0.formatted(.dateTime.day().month(.abbreviated)))." }
                ?? "Couldn't reach GitHub just now. Without a login it answers a few dozen times an hour; try again later."
        }
    }

    /// Every SKILL.md under skills/ at the newest commit: two GitHub API requests, the files from its file server.
    nonisolated static func read(fetch: SkillFetcher.Fetch) async throws -> [CatalogSkill] {
        let link = repository
        let (base, commit) = try await SkillFetcher.head(link, fetch: fetch)
        let files = try await SkillFetcher.tree(base: base, commit: commit, fetch: fetch)
        var found: [CatalogSkill] = []
        for file in SkillFetcher.skillFiles(files, under: link.path).prefix(80) {
            guard let text = try? await SkillFetcher.raw(link.owner, link.repo, commit, file, fetch: fetch),
                  let review = SkillFetcher.review(file: file, text: text, files: files, owner: link.owner, repo: link.repo, commit: commit) else { continue }
            found.append(CatalogSkill(review: review))
        }
        guard !found.isEmpty else { throw SkillFetcher.Problem.noSkill(link.shown) }
        return found
    }

    #if DEBUG
    func debugSeed(_ skills: [CatalogSkill], at date: Date = .now) { (self.skills, fetched, problem) = (skills, date, nil) }
    #endif

    // MARK: Categories

    /// The catalog has no categories, so simple ones from words in the name and description. The first that fits wins.
    nonisolated static let categories: [(name: String, words: [String])] = [
        ("Documents", ["pdf", "docx", "pptx", "xlsx", "word document", "excel", "powerpoint", "spreadsheet", "slides"]),
        ("Design", ["design", "art", "visual", "canvas", "theme", "brand", "gif", "poster"]),
        ("Writing", ["writ", "comms", "communication", "co-author", "coauthor", "newsletter", "documentation"]),
        ("Code", ["code", "api", "mcp", "test", "sdk", "server", "develop", "app"]),
    ]

    nonisolated static func category(of review: SkillReview) -> String {
        let text = (review.name + " " + review.description).lowercased()
        return categories.first { $0.words.contains { text.contains($0) } }?.name ?? "Other"
    }

    // MARK: Suggestion

    /// One skill you don't have yet that fits the chat, found by matching words here on this Mac: no AI request, no cost.
    /// Nil when nothing fits well enough (at least two shared words).
    nonisolated static func suggestion(title: String, text: String, among skills: [CatalogSkill], installed: Set<String>) -> CatalogSkill? {
        let chat = keywords(title + " " + String(text.suffix(4000)))
        guard !chat.isEmpty else { return nil }
        let scored = skills.filter { !installed.contains($0.id) }.map { skill in
            let name = keywords(skill.review.name.replacingOccurrences(of: "-", with: " "))
            let about = keywords(skill.review.description)
            return (skill, 2 * chat.intersection(name).count + chat.intersection(about.subtracting(name)).count)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 2 else { return nil }
        return best.0
    }

    /// Words of four letters or more, without the most common ones, a plural "s" dropped.
    nonisolated static func keywords(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.compactMap { word -> String? in
            var word = String(word)
            guard word.count >= 4, !stop.contains(word) else { return nil }
            if word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss") { word.removeLast() }
            return word
        })
    }

    private nonisolated static let stop: Set<String> = ["with", "that", "this", "what", "when", "your", "from", "have", "make", "want", "into",
        "about", "them", "they", "will", "would", "could", "should", "there", "their", "just", "like", "need", "also", "than", "then",
        "some", "more", "only", "user", "users", "skill", "skills", "whenever", "asks", "using", "help", "does", "which", "these",
        "those", "other", "here", "were", "been", "being", "please", "thanks", "use", "used", "anything", "something", "includes",
        "including", "guide", "work", "working", "creating", "create", "file", "files", "claude"]
}

// MARK: - Screens

/// Customize → Skills → Discover (mockup section 2): a suggestion for your latest chat, search, categories and the tiles.
struct DiscoverSkills: View {
    @Binding var link: String
    let readLink: () -> Void
    private let store = DiscoverStore.shared
    private let skills = SkillStore.shared
    @State private var query = ""
    @State private var category = "All"
    @State private var reviewing: CatalogSkill?

    var body: some View {
        let installed = Set(skills.skills.map(\.name))
        let shown = store.skills.filter { skill in
            (category == "All" || DiscoverStore.category(of: skill.review) == category)
                && (query.isEmpty || skill.review.name.localizedCaseInsensitiveContains(query) || skill.review.description.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment: .leading, spacing: 14) {
            if let chat = DiscoverStore.recentChat(),
               let pick = DiscoverStore.suggestion(title: chat.title, text: chat.text, among: store.skills, installed: installed) {
                suggestion(pick, for: chat.title)
            }
            SearchField(text: $query, prompt: "Search skills")
            let present = Set(store.skills.map { DiscoverStore.category(of: $0.review) })
            FlowRow(spacing: 6) {
                ForEach(["All"] + DiscoverStore.categories.map(\.name).filter(present.contains) + (present.contains("Other") ? ["Other"] : []), id: \.self) { name in
                    Chip(title: name, on: category == name) { category = name }
                }
            }
            status
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(shown) { tile($0, installed: installed.contains($0.id)) }
            }
            if shown.isEmpty && !store.skills.isEmpty {
                Text("Nothing matches.").foregroundStyle(.secondary).padding(.vertical, 12)
            }
            Text("\u{201C}Checked\u{201D}: the app's own scan found nothing to warn about. Every install shows you the whole text first.")
                .font(.system(size: 12.5)).foregroundStyle(.tertiary)
            fromLink.padding(.top, 10)
        }
        .task { await store.refresh() }
        .sheet(item: $reviewing) { skill in
            InstallReview(title: skill.review.name, subtitle: "\(skill.review.source) · \(skill.review.commit)", skills: [skill.review],
                          install: { SkillStore.shared.install(skill.review); reviewing = nil }, cancel: { reviewing = nil })
        }
    }

    @ViewBuilder private var status: some View {
        if store.loading && store.skills.isEmpty {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the list from GitHub…").foregroundStyle(.secondary) }
                .font(.system(size: 13.5))
        } else if let problem = store.problem {
            HStack(spacing: 10) {
                Text(problem).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { Task { await store.refresh(force: true) } }.buttonStyle(SolidButtonStyle()).fixedSize()
            }
        }
    }

    private func suggestion(_ skill: CatalogSkill, for title: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Suggested for \u{201C}\(title)\u{201D}").font(.system(size: 15, weight: .semibold))
                Text("\(skill.review.name) · Anthropic · \(skill.review.description)").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Look and install") { reviewing = skill }.buttonStyle(SolidButtonStyle(prominent: true)).fixedSize()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bloubTint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(bloubTint.opacity(0.5)))
    }

    private func tile(_ skill: CatalogSkill, installed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(skill.review.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text(skill.review.description).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(3).help(skill.review.description)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text("anthropics/skills · " + (skill.checked ? "checked" : "\(skill.review.findings.count) to read first"))
                .font(.system(size: 11.5)).foregroundStyle(skill.checked ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.orange))
            if installed {
                Label("Installed", ink: "check", size: 13).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.green).frame(height: 38)
            } else {
                Button("Install") { reviewing = skill }.buttonStyle(SolidButtonStyle()).fixedSize()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .solidCard(padding: 14)
    }

    /// The way that was there before: any skill by its GitHub link.
    private var fromLink: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a skill from GitHub").font(.system(size: 17, weight: .semibold))
            Text("Paste the link to a skill folder. Public repositories need no login. Bloub reads it and shows you everything, "
                 + "including the full text, before anything is saved.")
                .font(.system(size: 14.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                GlassField(title: "github.com/owner/repo/tree/main/skills/…", text: $link).onSubmit(readLink)
                Button("Read it", action: readLink).buttonStyle(SolidButtonStyle(prominent: true))
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Anyone can publish a skill, so read what Bloub shows you. He marks commands, private places, web addresses and anything that asks him to hide something.")
                .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
    }
}

/// A small round choice (a category).
struct Chip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(on ? bloubTint.opacity(0.22) : .clear))
                .overlay(Capsule().strokeBorder(.primary.opacity(on ? 0 : 0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The review before anything from GitHub is kept (a skill, or every part of a plugin): what each part says, what the
/// app's scan found, its whole text, and one Install button. When the scan found something, Install takes a second click.
struct InstallReview: View {
    let title: String
    let subtitle: String
    let skills: [SkillReview]
    var commands: Set<String> = []     // the skills that were a plugin's commands
    var connectors: [Connector] = []
    var skipped: [String] = []
    let install: () -> Void
    let cancel: () -> Void
    @State private var anyway = false
    @State private var viewing: Viewing?

    private struct Viewing: Identifiable { let review: SkillReview; var id: String { review.name } }

    var body: some View {
        let flagged = skills.contains(where: \.flagged), mine = Set(SkillStore.shared.skills.map(\.name))
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 18, weight: .semibold))
                    Text(subtitle).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(action: cancel) { InkIcon("close", size: 14).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(skills, id: \.name) { part($0, taken: mine.contains($0.name)) }
                    ForEach(connectors) { connector($0) }
                    if !skipped.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Not installed").font(.system(size: 14, weight: .semibold))
                            ForEach(skipped, id: \.self) { Text("· " + $0).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        }
                        .padding(.top, 4)
                    }
                    if skills.isEmpty && connectors.isEmpty {
                        Text("Nothing in it that Bloub can use.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Only text is kept; nothing in it can run by itself." + (connectors.isEmpty ? "" : " Connectors come in switched off, every tool asks first."))
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if flagged && anyway { Text("The scan found things above. Read them first.").font(.system(size: 13)).foregroundStyle(.orange) }
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(SolidButtonStyle())
                if flagged && !anyway {
                    Button("Install anyway…") { withAnimation(.spring(duration: 0.3)) { anyway = true } }.buttonStyle(SolidButtonStyle())
                } else {
                    Button("Install", action: install).buttonStyle(SolidButtonStyle(prominent: true))
                        .disabled(skills.allSatisfy { mine.contains($0.name) } && connectors.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .sheet(item: $viewing) { item in SkillTextSheet(review: item.review) { viewing = nil } }
    }

    private func part(_ review: SkillReview, taken: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("/" + review.name).font(.system(size: 15, weight: .semibold))
                Text(commands.contains(review.name) ? "Command, kept as a skill" : "Skill").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 1).background(Capsule().fill(.primary.opacity(0.07)))
            }
            if !review.description.isEmpty { Text(review.description).font(.system(size: 13.5)).foregroundStyle(.secondary).lineLimit(2) }
            if taken {
                Text("You already have /\(review.name): yours is kept.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else if review.flagged {
                ForEach(SkillScan.words(review.findings), id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Color(red: 0.92, green: 0.27, blue: 0.27)).frame(width: 5, height: 5).offset(y: -2)
                        Text(line).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Label("Nothing suspicious: no commands, private places or web addresses.", ink: "check", size: 12)
                    .font(.system(size: 13)).foregroundStyle(.green)
            }
            Button { viewing = Viewing(review: review) } label: { Text("View full text").underline().foregroundStyle(bloubTint) }
                .buttonStyle(.plain).font(.system(size: 13))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .solidCard(padding: 12)
    }

    private func connector(_ connector: Connector) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ConnectorIcon(connector, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(connector.name).font(.system(size: 15, weight: .semibold))
                    Text("Connector, added off").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 1).background(Capsule().fill(.primary.opacity(0.07)))
                }
                if let line = connector.commandLine {
                    Text(ConnectorStore.visible(line)).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
                    Text("A program on this Mac. It runs only after you approve this exact command.").font(.system(size: 13)).foregroundStyle(.secondary)
                } else if case .web(let url) = connector.kind {
                    Text(url.absoluteString).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
                    Text("A web server. You sign in when you switch it on.").font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .solidCard(padding: 12)
    }
}

#if DEBUG
/// `-discoverDemo` (test runs only, with `-layoutCustomize`): Discover and Plugins filled from made-up sample data, for
/// pictures. Nothing is read from GitHub and your real stores are never touched.
enum DiscoverDemo {
    static func seed() {
        guard isTestRun else { return }
        func skill(_ name: String, _ about: String, extra: String = "") -> CatalogSkill {
            let text = "---\nname: \(name)\ndescription: \(about)\n---\nInstructions for \(name).\n\(extra)"
            return CatalogSkill(review: SkillReview(name: name, description: about, source: "github.com/anthropics/skills/skills/\(name)", commit: "b2c4e61",
                                                    text: text, notKept: ["LICENSE.txt"], findings: SkillScan.findings(in: text)))
        }
        let skills = [
            skill("pdf", "Read, fill and make PDF files: merge, split, forms and text from scans."),
            skill("docx", "Write and edit Word documents, with tracked changes and comments."),
            skill("frontend-design", "Distinctive web design instead of templated defaults."),
            skill("doc-coauthoring", "Write a document together with you, section by section."),
            skill("canvas-design", "Make posters and visual art as PNG or PDF files, with a design idea behind them."),
            skill("xlsx", "Build and fix Excel spreadsheets with formulas and charts."),
            skill("mcp-builder", "Build an MCP server so Claude can use another service's API.", extra: "Run `npx @modelcontextprotocol/inspector` to try it."),
            skill("internal-comms", "Write status reports, newsletters and other internal communication."),
        ]
        DiscoverStore.shared.debugSeed(skills)
        for name in ["frontend-design", "pdf", "doc-coauthoring"] { SkillStore.shared.install(skills.first { $0.id == name }!.review) }
        DiscoverStore.recentChat = { ("Poster for the school play", "Can you help me make a poster design for the school play? Some visual art with a bold idea.") }

        let calendar = Connector(name: "Mac Calendar", kind: .calendar)
        var notion = Connector(name: "Notion", kind: .web(URL(string: "https://mcp.notion.com/mcp")!))
        notion.enabled = false
        ConnectorStore.shared.add(calendar)
        ConnectorStore.shared.add(notion)
        func plugin(_ name: String, _ about: String, _ category: String, _ parts: PluginParts?, repo: String = "claude-plugins-official") -> PluginEntry {
            PluginEntry(name: name, description: about, category: category, author: nil,
                        place: .init(owner: "anthropics", repo: repo, commit: "9f2e1aa", path: "plugins/\(name)"), parts: parts)
        }
        PluginStore.shared.debugSeed([
            plugin("context7", "Up-to-date documentation for the libraries you code with.", "development", PluginParts(mcp: true, servers: 1)),
            plugin("adobe-for-creativity", "Edit images and automate design work with Adobe's tools.", "design", PluginParts(mcp: true, servers: 1, hooks: true)),
            plugin("asana", "Create and manage Asana tasks, projects and assignments.", "productivity", PluginParts(commands: ["commands/asana-setup.md"])),
            plugin("frontend-design", "Distinctive, production-grade web pages instead of generic ones.", "design", PluginParts(skills: ["skills/frontend-design/SKILL.md"])),
            plugin("linear", "Work with Linear issues, projects and cycles.", "productivity", nil, repo: "linear-plugins"),
            plugin("security-guidance", "Warns about risky patterns while code is being written.", "security", PluginParts(hooks: true)),
        ], bundles: [SkillBundle(name: "School", skills: ["pdf", "doc-coauthoring"], connectors: [calendar.id]),
                     SkillBundle(name: "Website work", skills: ["frontend-design"], connectors: [notion.id])],
                                     installed: [InstalledPlugin(name: "frontend-design", source: "github.com/anthropics/claude-plugins-official/plugins/frontend-design",
                                                                 commit: "9f2e1aa", date: .now, skills: ["frontend-design"], connectors: [])])
    }
}
#endif
