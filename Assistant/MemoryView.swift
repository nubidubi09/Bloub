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

/// Memory's left side: back to your chats, the search, the folders with their pages, and Forget everything.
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
            if folders.isEmpty {
                Text(brain.pages.isEmpty ? "Nothing saved yet." : "No pages match your search.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(folders) { folder in
                            folderRow(folder)
                            if isOpen(folder) {
                                ForEach(folder.pages) { pageRow($0) }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            Spacer(minLength: 0)
            if !brain.pages.isEmpty {
                Button { overlays.ask(.deleteMemory(nil)) } label: { Label("Forget everything…", ink: "trash", size: 16) }
                    .buttonStyle(GlassMenuRow(destructive: true))
                    .help("Delete every page Bloub has saved")
            }
        }
        .buttonStyle(GlassMenuRow())
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(SidebarFill()) // solid, like the other sidebars
    }

    /// While you search every folder shows its matches, so nothing found is hidden in a folded folder.
    private func isOpen(_ folder: MemoryFolder) -> Bool {
        !overlays.memoryQuery.isEmpty || !overlays.memoryClosed.contains(folder.name)
    }

    private func folderRow(_ folder: MemoryFolder) -> some View {
        let open = isOpen(folder)
        return Button {
            withAnimation(.spring(duration: 0.3)) {
                if overlays.memoryClosed.contains(folder.name) { overlays.memoryClosed.remove(folder.name) }
                else { overlays.memoryClosed.insert(folder.name) }
            }
        } label: {
            HStack(spacing: 7) {
                InkIcon(open ? "chevron-down" : "chevron-right", size: 11).foregroundStyle(.secondary)
                InkIcon("folder", size: 16)
                Text(folder.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                Text("\(folder.pages.count)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
        .accessibilityLabel("\(folder.name), \(folder.pages.count) \(folder.pages.count == 1 ? "page" : "pages")")
        .accessibilityValue(open ? "open" : "folded")
    }

    private func pageRow(_ page: MemoryPage) -> some View {
        let selected = overlays.shownPage(in: brain)?.slug == page.slug
        return Button { overlays.memoryPage = page.slug } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(page.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(page.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 6)
            .padding(.leading, 51) // lines up with the folder name; the text sits inside its highlight, not on its edge (Ben, 24 Nov)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain) // GlassMenuRow is a fixed 32 pt high; a page row has two lines
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bloubTint.opacity(selected ? 0.22 : 0)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Memory's right side: the open page, with its folder, when it changed, and Delete at the end of that line.
struct MemoryPageView: View {
    let brain: Brain
    @Bindable var overlays: Overlays

    var body: some View {
        Group {
            if let page = overlays.shownPage(in: brain) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 7) {
                            InkIcon("folder", size: 15)
                            Text(page.folder)
                            Text("·")
                            Text(updated(page.updated))
                            Spacer(minLength: 12)
                            Button { overlays.ask(.deleteMemory(page.slug)) } label: { InkIcon("trash", size: 17) }
                                .buttonStyle(TitleIconStyle())
                                .help("Delete this page")
                                .accessibilityLabel("Delete \(page.title)")
                        }
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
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
                    }
                    .padding(28)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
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
            guard url.scheme == "bloub-memory", let slug = url.pathComponents.last, let page = brain.page(slug) else { return .discarded }
            overlays.memoryQuery = ""
            overlays.memoryClosed.remove(page.folder)
            overlays.memoryPage = page.slug
            return .handled
        })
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
            if let page = brain.page(matching: target), let url = URL(string: "bloub-memory://page/\(page.slug)") {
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
