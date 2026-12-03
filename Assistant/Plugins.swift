import SwiftUI

// Plugins (Ben, 3 Dec): Claude Code plugins from Anthropic's official marketplace, mapped onto what Bloub has.
// - Skills stay skills. Commands become skills too: in Bloub a skill is exactly a "/name" with instructions you call from
//   the "/" menu, which is what a plugin command is; Bloub's own slash commands are app actions, not text.
// - MCP servers become connectors, switched off, every tool on "Ask" (see the security note in Discover.swift).
// - Hooks, agents, language servers, scripts and program files are never installed or run.

/// A plugin in the marketplace's list.
nonisolated struct PluginEntry: Codable, Equatable, Identifiable, Sendable {
    /// Where its files are on GitHub. Nil: Bloub can't read it (for example one a program installs).
    struct Place: Codable, Equatable, Sendable { var owner: String; var repo: String; var commit: String; var path: String }
    var name: String
    var description: String
    var category: String?
    var author: String?
    var place: Place?
    var parts: PluginParts? // known once its files were listed
    var lsp = false
    var id: String { name }
    var from: String { place.map { "\($0.owner)/\($0.repo)" } ?? "not on GitHub" }
}

/// What a plugin holds, from its file list (paths relative to the plugin's folder).
nonisolated struct PluginParts: Codable, Equatable, Sendable {
    var skills: [String] = []   // SKILL.md files
    var commands: [String] = [] // commands/*.md
    var mcp = false             // has a .mcp.json
    var servers: Int?           // how many connectors, once read
    var hooks = false
    var agents = false

    /// "2 skills", "1 connector", "hooks skipped"… for a card.
    var badges: [String] {
        func n(_ count: Int, _ word: String) -> String? { count == 0 ? nil : "\(count) \(word)\(count == 1 ? "" : "s")" }
        return [n(skills.count, "skill"), n(commands.count, "command"),
                servers.map { n($0, "connector") } ?? (mcp ? "connectors" : nil),
                hooks ? "hooks skipped" : nil, agents ? "agents skipped" : nil].compactMap { $0 }
    }
}

/// A plugin you installed: what it added, so Uninstall takes exactly that away.
nonisolated struct InstalledPlugin: Codable, Equatable, Identifiable, Sendable {
    var name: String
    var source: String
    var commit: String
    var date: Date
    var skills: [String]
    var connectors: [UUID]
    var id: String { name }
}

/// A plugin read and scanned, waiting for your click. Nothing of it is saved yet.
nonisolated struct PluginInstall: Sendable {
    var entry: PluginEntry
    var skills: [SkillReview] = []
    var commands: Set<String> = []   // the skills that were commands
    var connectors: [Connector] = [] // switched off
    var environments: [UUID: [String: String]] = [:]
    var skipped: [String] = []
}

/// A name and a set of your skills and connectors that go on and off together.
nonisolated struct SkillBundle: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var skills: [String] = []
    var connectors: [UUID] = []
}

@Observable final class PluginStore {
    static let shared = PluginStore(folder: isTestRun ? URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-plugins-\(UUID().uuidString)")
                                                      : URL.applicationSupportDirectory.appending(path: "Assistant/Plugins"),
                                    fetch: isTestRun && !CommandLine.arguments.contains("-liveGitHub") ? DailyCache.offline : SkillFetcher.live, skills: .shared, connectors: .shared)
    nonisolated static let marketplace = GitHubLink(owner: "anthropics", repo: "claude-plugins-official", ref: "main", path: "")

    private(set) var catalog: [PluginEntry] = []
    private(set) var fetched: Date?
    private(set) var installed: [InstalledPlugin] = []
    private(set) var bundles: [SkillBundle] = []
    private(set) var loading = false
    private(set) var problem: String?
    let folder: URL
    @ObservationIgnored var fetch: SkillFetcher.Fetch
    @ObservationIgnored private let skillStore: SkillStore
    @ObservationIgnored private let connectorStore: ConnectorStore
    private var catalogFile: URL { folder.appending(path: "catalog.json") }
    private var installedFile: URL { folder.appending(path: "installed.json") }
    private var bundlesFile: URL { folder.appending(path: "bundles.json") }

    init(folder: URL, fetch: @escaping SkillFetcher.Fetch, skills: SkillStore, connectors: ConnectorStore) {
        (self.folder, self.fetch, skillStore, connectorStore) = (folder, fetch, skills, connectors)
        if let saved = DailyCache.read([PluginEntry].self, from: catalogFile) { (fetched, catalog) = (saved.fetched, saved.items) }
        installed = Self.load([InstalledPlugin].self, installedFile) ?? []
        bundles = Self.load([SkillBundle].self, bundlesFile) ?? []
    }

    private static func load<T: Decodable>(_ type: T.Type, _ file: URL) -> T? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, _ file: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: file, options: .atomic)
    }

    // MARK: Catalog

    /// The marketplace's list, read again when the copy here is a day old (or you ask). Offline, the copy stays.
    func refresh(force: Bool = false, now: Date = .now) async {
        guard force || !DailyCache.isFresh(fetched, now: now), !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let found = try await Self.read(fetch: fetch)
            (catalog, fetched, problem) = (found, now, nil)
            DailyCache.write(found, fetched: now, to: catalogFile)
        } catch {
            problem = fetched.map { "Couldn't reach GitHub just now. This is the list from \($0.formatted(.dateTime.day().month(.abbreviated)))." }
                ?? "Couldn't reach GitHub just now. Without a login it answers a few dozen times an hour; try again later."
        }
    }

    /// marketplace.json at the newest commit, and the repository's file list so the plugins kept there show their parts
    /// at once (two GitHub API requests).
    nonisolated static func read(fetch: SkillFetcher.Fetch) async throws -> [PluginEntry] {
        let link = marketplace
        let (base, commit) = try await SkillFetcher.head(link, fetch: fetch)
        // Too long for SkillFetcher.raw's 40 KB limit for skills, so read as it is.
        let data = try await fetch(URL(string: "https://raw.githubusercontent.com/\(link.owner)/\(link.repo)/\(commit)/.claude-plugin/marketplace.json")!)
        var entries = parse(data, owner: link.owner, repo: link.repo, commit: commit)
        guard !entries.isEmpty else { throw SkillFetcher.Problem.notFound }
        let files = (try? await SkillFetcher.tree(base: base, commit: commit, fetch: fetch)) ?? []
        for i in entries.indices where entries[i].place?.owner == link.owner && entries[i].place?.repo == link.repo && !files.isEmpty {
            entries[i].parts = parts(in: files, root: entries[i].place?.path ?? "")
        }
        return entries
    }

    /// The marketplace's plugins. A source is a folder in the same repository ("./plugins/x"), or another GitHub
    /// repository ("url", "git-subdir", "github") at a commit; anything else can't be read by Bloub.
    nonisolated static func parse(_ data: Data, owner: String, repo: String, commit: String) -> [PluginEntry] {
        let plugins = MCP.object(data)?["plugins"] as? [[String: Any]] ?? []
        return plugins.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            var place: PluginEntry.Place?
            if let local = item["source"] as? String {
                place = .init(owner: owner, repo: repo, commit: commit, path: clean(local))
            } else if let source = item["source"] as? [String: Any] {
                let address = (source["url"] as? String) ?? (source["repo"] as? String).map { "github.com/\($0)" } ?? ""
                if let link = GitHubLink.find(in: address) {
                    place = .init(owner: link.owner, repo: link.repo, commit: (source["sha"] as? String) ?? (source["ref"] as? String) ?? "HEAD",
                                  path: clean(source["path"] as? String ?? ""))
                }
            }
            return PluginEntry(name: name, description: item["description"] as? String ?? "", category: item["category"] as? String,
                               author: (item["author"] as? [String: Any])?["name"] as? String, place: place, lsp: item["lspServers"] != nil)
        }
    }

    private nonisolated static func clean(_ path: String) -> String {
        var path = path
        while path.hasPrefix("./") { path.removeFirst(2) }
        return path.trimmingCharacters(in: CharacterSet(charactersIn: "/."))
    }

    /// A plugin's parts, from its repository's file list.
    nonisolated static func parts(in files: [String], root: String) -> PluginParts {
        let prefix = root.isEmpty ? "" : root + "/"
        let mine = files.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        var parts = PluginParts()
        parts.skills = SkillFetcher.skillFiles(mine, under: "")
        parts.commands = mine.filter { $0.hasPrefix("commands/") && $0.lowercased().hasSuffix(".md") }.sorted()
        parts.mcp = mine.contains(".mcp.json")
        parts.hooks = mine.contains { $0.hasPrefix("hooks/") }
        parts.agents = mine.contains { $0.hasPrefix("agents/") && $0.lowercased().hasSuffix(".md") }
        return parts
    }

    // MARK: Install

    /// Reads every part Bloub can use at the plugin's commit and scans it. Nothing is saved; you see it first.
    nonisolated static func prepare(_ entry: PluginEntry, fetch: SkillFetcher.Fetch) async throws -> PluginInstall {
        guard let place = entry.place else { throw SkillFetcher.Problem.notFound }
        let files = try await SkillFetcher.tree(base: "https://api.github.com/repos/\(place.owner)/\(place.repo)", commit: place.commit, fetch: fetch)
        let prefix = place.path.isEmpty ? "" : place.path + "/"
        guard place.path.isEmpty || files.contains(where: { $0.hasPrefix(prefix) }) else { throw SkillFetcher.Problem.notFound }
        var parts = parts(in: files, root: place.path)
        func raw(_ path: String) async -> String? { try? await SkillFetcher.raw(place.owner, place.repo, place.commit, prefix + path, fetch: fetch) }
        var out = PluginInstall(entry: entry)
        for file in parts.skills.prefix(30) {
            guard let text = await raw(file),
                  let review = SkillFetcher.review(file: prefix + file, text: text, files: files, owner: place.owner, repo: place.repo, commit: place.commit)
            else { out.skipped.append("\(file): too long or not a skill"); continue }
            out.skills.append(review)
        }
        for file in parts.commands.prefix(30) {
            guard let text = await raw(file), let skill = commandSkill(text, file: file, plugin: entry.name),
                  !out.skills.contains(where: { $0.name == skill.name }) else { continue }
            out.skills.append(SkillReview(name: skill.name, description: skill.description,
                                          source: GitHubLink(owner: place.owner, repo: place.repo, path: prefix + file).shown,
                                          commit: String(place.commit.prefix(7)), text: skill.text, notKept: [], findings: SkillScan.findings(in: skill.text)))
            out.commands.insert(skill.name)
        }
        let taken = out.skills.filter { SlashCommand.allNames.contains($0.name) }.map(\.name)
        out.skills.removeAll { taken.contains($0.name) }
        out.skipped += taken.map { "/\($0): a name Bloub's own commands use" }
        // Its manifest can hold connectors and hooks of its own.
        let manifest = MCP.object(await raw(".claude-plugin/plugin.json").map { Data($0.utf8) })
        if manifest?["hooks"] != nil { parts.hooks = true }
        var servers: [String: Any] = [:]
        if parts.mcp, let file = MCP.object(await raw(".mcp.json").map { Data($0.utf8) }) {
            servers.merge(file["mcpServers"] as? [String: Any] ?? file) { a, _ in a }
        }
        if let inline = manifest?["mcpServers"] as? [String: Any] { servers.merge(inline) { a, _ in a } }
        for (name, value) in servers.sorted(by: { $0.key < $1.key }) {
            guard let value = value as? [String: Any] else { continue }
            let json = String(decoding: MCP.data([name: value]), as: UTF8.self)
            if json.contains("${") { // Claude Code fills these in from its own settings or the plugin's files; Bloub has neither
                out.skipped.append("Connector \(name): needs settings or files that only Claude Code fills in. Add it yourself under Connectors if you want it.")
                continue
            }
            guard let found = Connector.pasted(json).first else { continue }
            var connector = found.connector, environment = found.environment
            connector.enabled = false // added off; no tool has a choice, so every one asks
            connector.choices = [:]
            out.connectors.append(connector)
            if !environment.isEmpty { out.environments[connector.id] = environment }
        }
        parts.servers = out.connectors.count
        out.entry.parts = parts
        if parts.hooks { out.skipped.append("Hooks: never installed or run.") }
        if parts.agents { out.skipped.append("Agents: never installed.") }
        if entry.lsp { out.skipped.append("Language servers: not used by Bloub.") }
        let other = files.filter { $0.hasPrefix(prefix) }.contains { $0.hasPrefix(prefix + "scripts/") || $0.hasSuffix(".sh") || $0.hasSuffix(".py") || $0.hasSuffix(".js") || $0.hasSuffix(".ts") }
        if other { out.skipped.append("Scripts and program files: never downloaded.") }
        return out
    }

    /// A plugin command as a skill: its file name is the name, its description stays, its text is the instructions.
    /// Other header lines (allowed-tools, model…) are dropped: Bloub's own rules decide. A "!`command`" in it stays text.
    nonisolated static func commandSkill(_ text: String, file: String, plugin: String) -> (name: String, description: String, text: String)? {
        let leaf = String(file.split(separator: "/").last ?? "").replacingOccurrences(of: ".md", with: "", options: [.caseInsensitive, .anchored, .backwards])
        guard let skill = Skill.parse(text, folderName: leaf) else { return nil }
        let name = Skill.slug(leaf)
        guard !name.isEmpty else { return nil }
        let about = (skill.description.isEmpty ? "The /\(name) command from the \(plugin) plugin" : skill.description).replacingOccurrences(of: "\n", with: " ")
        return (name, about, "---\nname: \(name)\ndescription: \(about)\n---\n\(skill.body)\n")
    }

    /// Lists a plugin's files once, so its card shows what's inside (one GitHub request).
    func details(_ name: String) async {
        guard let i = catalog.firstIndex(where: { $0.name == name }), catalog[i].parts == nil, let place = catalog[i].place,
              let files = try? await SkillFetcher.tree(base: "https://api.github.com/repos/\(place.owner)/\(place.repo)", commit: place.commit, fetch: fetch),
              let j = catalog.firstIndex(where: { $0.name == name }) else { return }
        catalog[j].parts = Self.parts(in: files, root: place.path)
        DailyCache.write(catalog, fetched: fetched ?? .now, to: catalogFile)
    }

    /// Reads and scans a plugin for its review card (and remembers the counts).
    func prepare(_ entry: PluginEntry) async throws -> PluginInstall {
        let prepared = try await Self.prepare(entry, fetch: fetch)
        if let i = catalog.firstIndex(where: { $0.name == entry.name }) {
            catalog[i].parts = prepared.entry.parts
            DailyCache.write(catalog, fetched: fetched ?? .now, to: catalogFile)
        }
        return prepared
    }

    /// After your click: the skills you don't have yet, and the connectors switched off. Remembered for Uninstall.
    @discardableResult func install(_ plugin: PluginInstall, on date: Date = .now) -> InstalledPlugin {
        var record = InstalledPlugin(name: plugin.entry.name, source: plugin.entry.place.map { "github.com/\($0.owner)/\($0.repo)" + ($0.path.isEmpty ? "" : "/" + $0.path) } ?? "",
                                     commit: String(plugin.entry.place?.commit.prefix(7) ?? ""), date: date, skills: [], connectors: [])
        for review in plugin.skills where !skillStore.skills.contains(where: { $0.name == review.name }) {
            if skillStore.install(review, on: date) { record.skills.append(review.name) }
        }
        for var connector in plugin.connectors {
            connector.enabled = false
            connector.choices = [:]
            connectorStore.add(connector, environment: plugin.environments[connector.id] ?? [:])
            record.connectors.append(connector.id)
        }
        installed.removeAll { $0.name == record.name }
        installed.append(record)
        save(installed, installedFile)
        return record
    }

    /// Takes away exactly what the plugin added (and those from your bundles).
    func uninstall(_ name: String) {
        guard let record = installed.first(where: { $0.name == name }) else { return }
        for skill in record.skills { skillStore.remove(skill) }
        for id in record.connectors { connectorStore.remove(id) }
        installed.removeAll { $0.name == name }
        save(installed, installedFile)
        for i in bundles.indices {
            bundles[i].skills.removeAll(where: record.skills.contains)
            bundles[i].connectors.removeAll(where: record.connectors.contains)
        }
        save(bundles, bundlesFile)
    }

    // MARK: Bundles

    @discardableResult func addBundle(_ name: String, skills: [String] = [], connectors: [UUID] = []) -> SkillBundle {
        let bundle = SkillBundle(name: name, skills: skills, connectors: connectors)
        bundles.append(bundle)
        save(bundles, bundlesFile)
        return bundle
    }

    func updateBundle(_ bundle: SkillBundle) {
        guard let i = bundles.firstIndex(where: { $0.id == bundle.id }) else { return }
        bundles[i] = bundle
        save(bundles, bundlesFile)
    }

    func deleteBundle(_ id: UUID) {
        bundles.removeAll { $0.id == id }
        save(bundles, bundlesFile)
    }

    /// On when every connector of the bundle is switched on. Skills have no switch in Bloub (one acts only when you type
    /// its /name), so a bundle switches its connectors.
    func isOn(_ bundle: SkillBundle) -> Bool {
        let mine = connectorStore.all.filter { bundle.connectors.contains($0.id) }
        return !mine.isEmpty && mine.allSatisfy(\.enabled)
    }

    func setOn(_ bundle: SkillBundle, _ on: Bool) {
        for id in bundle.connectors where connectorStore.connector(id) != nil { connectorStore.setEnabled(id, on) }
    }

    #if DEBUG
    func debugSeed(_ entries: [PluginEntry], bundles: [SkillBundle] = [], installed: [InstalledPlugin] = []) {
        (catalog, fetched, problem) = (entries, .now, nil)
        (self.bundles, self.installed) = (bundles, installed)
    }
    #endif
}

// MARK: - Screens

/// Customize → Plugins (mockup section 3): From GitHub, or Your bundles.
struct PluginsPage: View {
    enum Part: String, CaseIterable { case github = "From GitHub", bundles = "Your bundles" }
    let part: Part

    var body: some View {
        switch part {
        case .github: PluginCatalog()
        case .bundles: BundlesList()
        }
    }
}

private struct PluginCatalog: View {
    private let store = PluginStore.shared
    @State private var query = ""
    @State private var reading: String?
    @State private var review: Review?
    @State private var problem: String?

    private struct Review: Identifiable { let plugin: PluginInstall; var id: String { plugin.entry.name } }

    var body: some View {
        let shown = store.catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 14) {
            SearchField(text: $query, prompt: store.catalog.isEmpty ? "Search plugins" : "Search \(store.catalog.count) plugins")
            if store.loading && store.catalog.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the list from GitHub…").foregroundStyle(.secondary) }.font(.system(size: 13.5))
            } else if let trouble = problem ?? store.problem {
                HStack(spacing: 10) {
                    Text(trouble).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { problem = nil; Task { await store.refresh(force: true) } }.buttonStyle(SolidButtonStyle()).fixedSize()
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(shown) { card($0) }
            }
            if shown.isEmpty && !store.catalog.isEmpty { Text("Nothing matches.").foregroundStyle(.secondary).padding(.vertical, 12) }
            Text("Claude Code plugins from Anthropic's official marketplace. Bloub uses their skills, commands (as skills) and connectors; hooks and agents are skipped. Look inside shows everything before anything is kept.")
                .font(.system(size: 12.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await store.refresh() }
        .sheet(item: $review) { item in
            let plugin = item.plugin
            InstallReview(title: plugin.entry.name, subtitle: plugin.entry.place.map { "github.com/\($0.owner)/\($0.repo)/\($0.path) · \($0.commit.prefix(7))" } ?? "",
                          skills: plugin.skills, commands: plugin.commands, connectors: plugin.connectors, skipped: plugin.skipped,
                          install: { store.install(plugin); review = nil }, cancel: { review = nil })
        }
    }

    private func card(_ entry: PluginEntry) -> some View {
        let mine = store.installed.first { $0.name == entry.name }
        return VStack(alignment: .leading, spacing: 6) {
            Text(entry.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text(entry.description).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(3).help(entry.description)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let badges = entry.parts?.badges, !badges.isEmpty {
                FlowRow(spacing: 5) {
                    ForEach(badges, id: \.self) { badge in
                        Text(badge).font(.system(size: 11)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.07)))
                    }
                }
            }
            Text([entry.from, entry.category].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(.tertiary).lineLimit(1)
            if let mine {
                HStack {
                    Label("Installed", ink: "check", size: 13).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.green)
                    Spacer()
                    Button("Uninstall") { store.uninstall(mine.name) }.buttonStyle(SolidButtonStyle()).fixedSize()
                        .help("Removes its \(mine.skills.count) skills and \(mine.connectors.count) connectors")
                }
            } else if entry.place == nil {
                Text("Can't be added to Bloub").font(.system(size: 13)).foregroundStyle(.secondary).frame(height: 38)
            } else if reading == entry.name {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading…").foregroundStyle(.secondary) }.font(.system(size: 13)).frame(height: 38)
            } else {
                Button("Look inside") { open(entry) }.buttonStyle(SolidButtonStyle()).fixedSize().disabled(reading != nil)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .solidCard(padding: 14)
    }

    private func open(_ entry: PluginEntry) {
        reading = entry.name
        problem = nil
        Task {
            do { review = Review(plugin: try await store.prepare(entry)) } catch {
                problem = (error as? SkillFetcher.Problem).map { $0 == .network ? $0.message : "I couldn't read \(entry.name) on GitHub." } ?? "I couldn't read \(entry.name) on GitHub."
            }
            reading = nil
        }
    }
}

/// Your bundles: a name and some of your skills and connectors; the switch turns their connectors on or off together.
private struct BundlesList: View {
    private let store = PluginStore.shared
    @State private var editing: SkillBundle?
    @State private var isNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                ForEach(store.bundles) { bundle in
                    if editing?.id == bundle.id { editor } else { row(bundle) }
                    Divider()
                }
                if isNew, editing != nil { editor } else {
                    Button { editing = SkillBundle(name: ""); isNew = true } label: {
                        Label("New bundle", ink: "plus", size: 14).font(.system(size: 14.5)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .solidCard(padding: 14)
            Text("The switch turns a bundle's connectors on or off together (the same switch as in Settings → Connectors). Skills have no switch in Bloub: one acts only when you type its /name, so a bundle lists them to keep them together.")
                .font(.system(size: 12.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ bundle: SkillBundle) -> some View {
        let connectors = ConnectorStore.shared.all.filter { bundle.connectors.contains($0.id) }
        let skills = bundle.skills.filter { name in SkillStore.shared.skills.contains { $0.name == name } }
        let about = [skills.joined(separator: ", "), connectors.map(\.name).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bundle.name).font(.system(size: 15, weight: .semibold))
                Text(about.isEmpty ? "Empty" : about).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Edit") { editing = bundle; isNew = false }.buttonStyle(SolidButtonStyle()).fixedSize()
            Toggle("Use \(bundle.name)", isOn: Binding(get: { store.isOn(bundle) }, set: { store.setOn(bundle, $0) }))
                .toggleStyle(.switch).labelsHidden().disabled(connectors.isEmpty)
                .help(connectors.isEmpty ? "No connectors in it: skills have no switch" : "Turns its connectors on or off")
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var editor: some View {
        if let bundle = editing {
            let set = { (change: (inout SkillBundle) -> Void) in var copy = bundle; change(&copy); editing = copy }
            VStack(alignment: .leading, spacing: 10) {
                GlassField(title: "Name, for example School", text: Binding(get: { bundle.name }, set: { name in set { $0.name = name } }))
                Text("Skills").font(.system(size: 13.5, weight: .semibold))
                if SkillStore.shared.skills.isEmpty { Text("No skills yet.").font(.system(size: 13)).foregroundStyle(.secondary) }
                FlowRow(spacing: 6) {
                    ForEach(SkillStore.shared.skills) { skill in
                        Chip(title: "/" + skill.name, on: bundle.skills.contains(skill.name)) {
                            set { $0.skills = $0.skills.contains(skill.name) ? $0.skills.filter { $0 != skill.name } : $0.skills + [skill.name] }
                        }
                    }
                }
                Text("Connectors").font(.system(size: 13.5, weight: .semibold))
                if ConnectorStore.shared.all.isEmpty { Text("No connectors yet.").font(.system(size: 13)).foregroundStyle(.secondary) }
                FlowRow(spacing: 6) {
                    ForEach(ConnectorStore.shared.all) { connector in
                        Chip(title: connector.name, on: bundle.connectors.contains(connector.id)) {
                            set { $0.connectors = $0.connectors.contains(connector.id) ? $0.connectors.filter { $0 != connector.id } : $0.connectors + [connector.id] }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if !isNew { Button("Delete") { store.deleteBundle(bundle.id); editing = nil }.buttonStyle(SolidButtonStyle(destructive: true)) }
                    Spacer()
                    Button("Cancel") { editing = nil; isNew = false }.buttonStyle(SolidButtonStyle())
                    Button("Save") {
                        var done = bundle
                        done.name = done.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if isNew { store.addBundle(done.name, skills: done.skills, connectors: done.connectors) } else { store.updateBundle(done) }
                        editing = nil
                        isNew = false
                    }
                    .buttonStyle(SolidButtonStyle(prominent: true))
                    .disabled(bundle.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.vertical, 12)
        }
    }
}
