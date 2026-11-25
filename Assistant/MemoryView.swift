import SwiftUI

/// Memory opens in the window the way Settings does: your memory's folders take the place of your chats on the left,
/// the chosen page fills the right. Back to chats, Esc or Chat/Code close it.
private struct MemoryFolder: Identifiable {
    let name: String
    let pages: [MemoryPage]
    var id: String { name }
}

/// What both sides of Memory show: the pages matching the search, by folder, and the one that is open.
private extension Overlays {
    func visiblePages(in brain: Brain) -> [MemoryPage] {
        let query = memoryQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return brain.pages }
        return brain.pages.filter { "\($0.folder) \($0.title) \($0.summary) \($0.text)".localizedCaseInsensitiveContains(query) }
    }

    func folders(in brain: Brain) -> [MemoryFolder] {
        Dictionary(grouping: visiblePages(in: brain), by: \.folder)
            .map { MemoryFolder(name: $0.key, pages: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func shownPage(in brain: Brain) -> MemoryPage? {
        let visible = visiblePages(in: brain)
        return visible.first { $0.slug == memoryPage } ?? visible.first
    }

}

extension Overlays {
    /// The memory the page side shows: the open project's, or yours (also when that project has nothing left).
    func activeBrain(yours: Brain) -> Brain {
        if let path = memoryProject {
            let project = Brain.project(root: URL(fileURLWithPath: path))
            if !project.pages.isEmpty { return project }
        }
        return yours
    }

    /// Opens a page of yours (`project` nil) or of a project.
    func select(_ slug: String, project: String?) {
        memoryProject = project
        memoryPage = slug
    }
}

private func projectKey(_ brain: Brain) -> String { brain.projectRoot?.path ?? "" }

/// Memory's left side: back to your chats, the search, your folders with their pages, then the projects (H1), and
/// Forget everything.
struct MemorySidebar: View {
    let brain: Brain
    @Bindable var overlays: Overlays

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.spring(duration: 0.35)) { overlays.memory = false } } label: {
                Label("Back to chats", ink: "chevron-left", size: 15).foregroundStyle(.secondary)
            }
            .keyboardShortcut(.cancelAction)
            .padding(.bottom, 8)
            SearchField(text: $overlays.memoryQuery, prompt: "Search memory")
                .background(WindowProbe(name: "memory-search"))
                .padding(.bottom, 8)
            let folders = overlays.folders(in: brain)
            let projects = Brain.projectsWithMemory().filter { !overlays.visiblePages(in: $0).isEmpty }
            if folders.isEmpty && projects.isEmpty {
                Text(brain.pages.isEmpty && Brain.projectsWithMemory().isEmpty ? "Nothing saved yet." : "No pages match your search.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !projects.isEmpty { sectionLabel("You") }
                        ForEach(folders) { folder in
                            folderRow(name: folder.name, count: folder.pages.count, key: folder.name)
                            if isOpen(folder.name) {
                                ForEach(folder.pages) { pageRow($0, project: nil) }
                            }
                        }
                        if !projects.isEmpty {
                            sectionLabel("Projects")
                            ForEach(projects, id: \.folder) { project in
                                let key = "project:" + projectKey(project)
                                folderRow(name: project.projectName, count: project.pages.count, key: key)
                                if isOpen(key) {
                                    ForEach(overlays.visiblePages(in: project)) { pageRow($0, project: projectKey(project)) }
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            Spacer(minLength: 0)
            if !overlays.activeBrain(yours: brain).pages.isEmpty {
                Button { overlays.ask(.deleteMemory(nil, project: overlays.activeBrain(yours: brain) === brain ? nil : overlays.memoryProject)) }
                    label: { Label("Forget everything…", ink: "trash", size: 16) }
                    .buttonStyle(GlassMenuRow(destructive: true))
                    .help(overlays.activeBrain(yours: brain) === brain ? "Delete every page Bloub has saved about you" : "Delete every page Bloub has saved about this project")
            }
        }
        .buttonStyle(GlassMenuRow())
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(SidebarFill()) // solid, like the other sidebars
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11.5, weight: .medium))
            .tracking(0.5)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }

    /// While you search every folder shows its matches, so nothing found is hidden in a folded folder.
    private func isOpen(_ key: String) -> Bool {
        !overlays.memoryQuery.isEmpty || !overlays.memoryClosed.contains(key)
    }

    private func folderRow(name: String, count: Int, key: String) -> some View {
        let open = isOpen(key)
        return Button {
            withAnimation(.spring(duration: 0.3)) {
                if overlays.memoryClosed.contains(key) { overlays.memoryClosed.remove(key) }
                else { overlays.memoryClosed.insert(key) }
            }
        } label: {
            HStack(spacing: 7) {
                InkIcon(open ? "chevron-down" : "chevron-right", size: 11).foregroundStyle(.secondary)
                InkIcon("folder", size: 16)
                Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                Text("\(count)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
        .accessibilityLabel("\(name), \(count) \(count == 1 ? "page" : "pages")")
        .accessibilityValue(open ? "open" : "folded")
    }

    private func pageRow(_ page: MemoryPage, project: String?) -> some View {
        let selected = overlays.memoryProject == project && overlays.shownPage(in: overlays.activeBrain(yours: brain))?.slug == page.slug
        return Button { overlays.select(page.slug, project: project) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(page.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(page.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 6)
            .padding(.leading, 51) // lines up with the folder name; the text sits inside its highlight, not on its edge (Ben, 25 Nov)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain) // GlassMenuRow is a fixed 32 pt high; a page row has two lines
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(selected ? 0.22 : 0)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Memory's right side: the open page, with its folder, who wrote it last, when it changed, where it came from (H1),
/// and Edit and Delete at the end of that line.
struct MemoryPageView: View {
    let brain: Brain // yours; a project's memory is found through `overlays.memoryProject`
    @Bindable var overlays: Overlays
    @State private var editing = false
    @State private var title = ""
    @State private var summary = ""
    @State private var text = ""

    private var active: Brain { overlays.activeBrain(yours: brain) }
    private var projectPath: String? { active === brain ? nil : overlays.memoryProject }

    var body: some View {
        Group {
            if let page = overlays.shownPage(in: active) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header(page)
                        if editing { editor(page) } else { reader(page) }
                    }
                    .padding(28)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: page.slug) { editing = false }
                .onChange(of: overlays.memoryProject) { editing = false }
                .onAppear { if CommandLine.arguments.contains("-memoryEdit") { begin(page) } } // for its picture
            } else {
                ContentUnavailableView {
                    Label { Text(brain.pages.isEmpty ? "No memories yet" : "No pages match") } icon: { InkIcon("memory", size: 40) }
                } description: {
                    Text(brain.pages.isEmpty ? "Tell Bloub about yourself in a chat. Useful things he learns show up here."
                                             : "Try another word, or clear the search.")
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in // a [[link]] opens that page
            guard url.scheme == "bloub-memory", let slug = url.pathComponents.last, let page = active.page(slug) else { return .discarded }
            overlays.memoryQuery = ""
            overlays.memoryClosed.remove(page.folder)
            overlays.select(page.slug, project: projectPath)
            return .handled
        })
    }

    // MARK: Reading

    private func header(_ page: MemoryPage) -> some View {
        HStack(spacing: 7) {
            if let project = active.projectRoot, projectPath != nil {
                MemoryTag(text: "Project: \(project.lastPathComponent)", tone: .project)
            } else {
                InkIcon("folder", size: 15)
                Text(page.folder)
            }
            MemoryTag(text: page.origin == .you ? "Edited by you" : "Learned", tone: page.origin == .you ? .you : .plain)
            Text("·")
            Text("Created \(day(page.created))")
            Text("·")
            Text(updated(page.updated))
            Spacer(minLength: 12)
            if !editing {
                Button { begin(page) } label: { Label("Edit", ink: "edit", size: 15) }
                    .buttonStyle(MessageActionStyle())
                    .help("Edit this page")
            }
            Button { overlays.ask(.deleteMemory(page.slug, project: projectPath)) } label: { InkIcon("trash", size: 17) }
                .buttonStyle(TitleIconStyle())
                .help("Delete this page")
                .accessibilityLabel("Delete \(page.title)")
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder private func reader(_ page: MemoryPage) -> some View {
        Text(page.title).font(.system(size: 25, weight: .semibold)) // as big as a Settings page title
        if !page.summary.isEmpty {
            Text(page.summary).font(.system(size: 16)).foregroundStyle(.secondary)
        }
        Divider().padding(.vertical, 6)
        Text(linkedText(page.text))
            .font(.system(size: 16))
            .lineSpacing(7)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        if !page.sources.isEmpty { sources(page.sources) }
    }

    /// Where Bloub learned it: the chats and sessions, the oldest first. A link opens it, unless it was deleted.
    private func sources(_ sources: [MemorySource]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where this came from").font(.system(size: 13, weight: .semibold))
            ForEach(sources.indices, id: \.self) { i in
                let source = sources[i]
                HStack(spacing: 8) {
                    Text(source.kind == .chat ? "Chat" : "Session").foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
                    if overlays.sourceExists(source) {
                        Button { overlays.openSource(source) } label: {
                            Text(source.title).underline().foregroundStyle(bloubTint).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("Open it")
                    } else {
                        Text("\(source.title) (deleted)").foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(day(source.at)).foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
            }
        }
        .solidCard(padding: 12)
        .padding(.top, 6)
    }

    // MARK: Editing

    private func begin(_ page: MemoryPage) {
        title = page.title
        summary = page.summary
        text = page.text
        editing = true
    }

    @ViewBuilder private func editor(_ page: MemoryPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Title").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("Title", text: $title).textFieldStyle(.plain).font(.system(size: 15)).padding(.horizontal, 11).frame(height: 36).solidField()
            Text("Summary").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 6)
            TextField("One line", text: $summary).textFieldStyle(.plain).font(.system(size: 15)).padding(.horizontal, 11).frame(height: 36).solidField()
            Text("Text").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 6)
            TextEditor(text: $text)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 140)
                .solidField()
        }
        HStack {
            Spacer()
            Button("Cancel") { editing = false }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(SolidButtonStyle())
            Button("Save changes") {
                active.edit(page.slug, title: title, summary: summary, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
                editing = false
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(SolidButtonStyle(prominent: true))
        }
    }

    private func day(_ date: Date) -> String {
        date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
                       ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }

    private func updated(_ date: Date) -> String {
        Date.now.timeIntervalSince(date) < 60 ? "Updated just now" : "Updated \(date.formatted(.relative(presentation: .named)))"
    }

    /// The page's text with every `[[title]]` that names a page turned into a link to it.
    private func linkedText(_ text: String) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        while let open = text.range(of: "[[", range: cursor..<text.endIndex) {
            result.append(AttributedString(String(text[cursor..<open.lowerBound])))
            guard let close = text.range(of: "]]", range: open.upperBound..<text.endIndex) else {
                result.append(AttributedString(String(text[open.lowerBound...])))
                return result
            }
            let target = String(text[open.upperBound..<close.lowerBound])
            if let page = active.page(matching: target), let url = URL(string: "bloub-memory://page/\(page.slug)") {
                var link = AttributedString(target)
                link.link = url
                link.foregroundColor = bloubTint
                link.underlineStyle = .single
                result.append(link)
            } else {
                result.append(AttributedString(String(text[open.lowerBound..<close.upperBound])))
            }
            cursor = close.upperBound
        }
        result.append(AttributedString(String(text[cursor...])))
        return result
    }
}

/// A small rounded label on a Memory page: who wrote it, or which project it belongs to.
private struct MemoryTag: View {
    enum Tone { case plain, you, project }
    let text: String
    let tone: Tone

    var body: some View {
        let color: Color = switch tone {
        case .plain: .secondary
        case .you: bloubTint
        case .project: Color(red: 0.12, green: 0.62, blue: 0.4)
        }
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(tone == .plain ? 0.12 : 0.16)))
    }
}
