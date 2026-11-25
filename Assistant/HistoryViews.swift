import SwiftUI

/// Where "Open" on a piece of history goes: that chat or session (set by the window, like the Memory page's sources).
@MainActor enum HistoryLink {
    static var open: (MemorySource) -> Void = { _ in }
}

/// For pictures: `-searchDemo "words"` types them into the sidebar's search box.
@MainActor var demoSearch: String {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: "-searchDemo"), i + 1 < args.count else { return "" }
    return args[i + 1]
}

/// Your words, marked in a piece of history.
enum HistoryMarks {
    static func marked(_ text: String, _ words: [String]) -> AttributedString {
        var out = AttributedString(text)
        for word in words {
            var from = out.startIndex
            while let found = out[from...].range(of: word, options: [.caseInsensitive]) {
                out[found].backgroundColor = bloubTint.opacity(0.25)
                from = found.upperBound
            }
        }
        return out
    }
}

/// One result of your search in the sidebar: the title, the matching part with your words marked, where it is from.
struct HistoryResultRow: View {
    let hit: HistoryHit
    let words: [String]
    let selected: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color(nsColor: .labelColor)).lineLimit(1)
                if !hit.snippet.isEmpty {
                    Text(HistoryMarks.marked(hit.snippet, words)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                }
                HistoryHitMeta(hit: hit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6).padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? bloubTint.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(hit.kind == .chat ? "Chat" : "Session") \(hit.title): \(hit.snippet)")
    }
}

/// "Chat · yesterday", or "Session [folder] · today".
struct HistoryHitMeta: View {
    let hit: HistoryHit

    var body: some View {
        HStack(spacing: 6) {
            InkIcon(hit.kind == .chat ? "chat" : "code", size: 11)
            Text(hit.kind == .chat ? "Chat" : "Session")
            if let folder = hit.folder {
                Text(folder).padding(.horizontal, 6).overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.18)))
            }
            Text("· " + hit.date.formatted(.relative(presentation: .named)))
        }
        .font(.system(size: 12))
        .foregroundStyle(.tertiary)
    }
}

/// What Bloub read when he looked back: each short piece, where it is from, and "Open" to go there.
struct HistoryHitList: View {
    let hits: [HistoryHit]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(hits) { hit in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hit.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                        Text(hit.snippet).font(.system(size: 13)).lineLimit(3)
                        HistoryHitMeta(hit: hit)
                    }
                    Spacer(minLength: 8)
                    Button("Open") { HistoryLink.open(hit.source) }
                        .buttonStyle(.plain).foregroundStyle(bloubTint).font(.system(size: 13.5, weight: .medium))
                }
            }
        }
        .padding(.leading, 4).padding(.top, 2)
    }
}
