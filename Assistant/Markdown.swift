import SwiftUI

/// Bloub's answers, formatted: our own small Markdown reader (no package: Ben chose none in slices 1–2). It knows
/// headings, paragraphs, bullet and numbered lists, code blocks, quotes and rules; bold, italics, inline code and
/// links inside a line come from Apple's own inline Markdown. Nested lists come out flat. A code block that is still
/// streaming in (no closing fence yet) shows as a code block already.
nonisolated enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(ordered: Bool, start: Int, items: [String])
    case code(language: String, text: String)
    case quote(String)
    case rule

    /// How many letters it shows, for typing it out: the letters you see, not the ** _ ` and link addresses in the
    /// text (counting those made a list stall for a moment after each item with bold words, Ben 24 Nov).
    var length: Int {
        switch self {
        case .heading(_, let t), .paragraph(let t), .quote(let t): Markdown.inline(t).characters.count
        case .code(_, let t): t.count
        case .list(_, _, let items): items.reduce(0) { $0 + Markdown.inline($1).characters.count + 2 }
        case .rule: 1
        }
    }
}

nonisolated enum Markdown {
    /// Parsing the same text again (every typing frame redraws the answer) comes from here; bounded, thread-safe.
    private final class Box<T>: @unchecked Sendable { let value: T; init(_ value: T) { self.value = value } }
    private static let blockCache: NSCache<NSString, Box<[MarkdownBlock]>> = { let c = NSCache<NSString, Box<[MarkdownBlock]>>(); c.countLimit = 64; return c }()
    private static let inlineCache: NSCache<NSString, Box<AttributedString>> = { let c = NSCache<NSString, Box<AttributedString>>(); c.countLimit = 1024; return c }()

    static func blocks(_ text: String) -> [MarkdownBlock] {
        if let hit = blockCache.object(forKey: text as NSString) { return hit.value }
        let parsed = parse(text)
        blockCache.setObject(Box(parsed), forKey: text as NSString)
        return parsed
    }

    private static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = [], quote: [String] = []
        var list: (ordered: Bool, start: Int, items: [String])?
        var code: (language: String, lines: [String])?

        func flushParagraph() { if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] } }
        func flushList() { if let l = list { blocks.append(.list(ordered: l.ordered, start: l.start, items: l.items)); list = nil } }
        func flushQuote() { if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] } }
        func flushAll() { flushParagraph(); flushList(); flushQuote() }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = code {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
                    code = nil
                } else {
                    code?.lines.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flushAll()
                code = (String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
            } else if trimmed.isEmpty {
                flushAll()
            } else if let (level, title) = heading(trimmed) {
                flushAll()
                blocks.append(.heading(level: level, text: title))
            } else if ["---", "***", "___"].contains(trimmed) {
                flushAll()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                flushParagraph(); flushList()
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if let item = bullet(trimmed) {
                flushParagraph(); flushQuote()
                if list?.ordered != false { flushList(); list = (false, 1, []) }
                list?.items.append(item)
            } else if let (number, item) = numbered(trimmed) {
                flushParagraph(); flushQuote()
                if list?.ordered != true { flushList(); list = (true, number, []) }
                list?.items.append(item)
            } else if list != nil, line.hasPrefix("  ") || line.hasPrefix("\t") { // an item that goes on in the next line
                list!.items[list!.items.count - 1] += " " + trimmed
            } else {
                flushList(); flushQuote()
                paragraph.append(trimmed)
            }
        }
        if let open = code { blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n"))) }
        flushAll()
        return blocks
    }

    /// Bold, italics, inline code and links inside one line.
    static func inline(_ text: String) -> AttributedString {
        if let hit = inlineCache.object(forKey: text as NSString) { return hit.value }
        let out = readInline(text)
        inlineCache.setObject(Box(out), forKey: text as NSString)
        return out
    }

    private static func readInline(_ text: String) -> AttributedString {
        var out = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        // An answer can contain anything: only web, mail and memory links stay clickable, never one that starts a program.
        for (link, range) in out.runs[\.link] where link.map({ !["http", "https", "mailto", "bloub-memory"].contains($0.scheme?.lowercased() ?? "") }) == true {
            out[range].link = nil
        }
        return out
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, String(line.dropFirst(hashes + 1)))
    }

    private static func bullet(_ line: String) -> String? {
        for mark in ["- ", "* ", "+ ", "• "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
        return nil
    }

    private static func numbered(_ line: String) -> (Int, String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count < 4, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (number, String(rest.dropFirst(2)))
    }
}

/// A formatted answer. When it is new it types itself out across all its blocks, like `TypingText`; with Reduce
/// Motion, or when it is older, it is simply there.
struct AnswerView: View {
    let text: String
    var typing = false
    var typed: Binding<Bool>? = nil // false while letters are still coming out: sources and buttons wait for it (Ben, 24 Nov)
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let blocks = Markdown.blocks(text)
        let starts = blocks.reduce(into: [0]) { $0.append($0.last! + $1.length) }
        let animate = typing && !reduceMotion && SettingsStore.shared.typewriter // Settings → General can switch the typing off
        let out = animate ? shown : .infinity
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { i in
                block(blocks[i], out: min(out - Double(starts[i]), Double(blocks[i].length) + 20)) // a finished block gets the same number every frame, so it isn't drawn again
                    .opacity(out > Double(starts[i]) ? 1 : 0) // a code block's box waits for its first letter
            }
        }
        .tint(bloubTint) // links
        .task(id: typing ? text : "") {
            typed?.wrappedValue = !typing || reduceMotion || !SettingsStore.shared.typewriter
            guard typing, SettingsStore.shared.typewriter else { return }
            let total = Double(starts.last ?? 0) + 4 // 4 past the end, so the last letters finish fading in
            while !reduceMotion, shown < total, !Task.isCancelled { // about 100 letters a second, faster when far behind
                shown = min(total, shown + max(100, (total - shown) / 3) / 60)
                try? await Task.sleep(for: .milliseconds(16))
            }
            if !Task.isCancelled { typed?.wrappedValue = true }
        }
    }

    @ViewBuilder private func block(_ block: MarkdownBlock, out: Double) -> some View {
        switch block {
        case .heading(let level, let title):
            Text(Markdown.inline(title))
                .font(.system(size: level == 1 ? 22 : level == 2 ? 19 : 17, weight: .semibold))
                .textRenderer(Typewriter(shown: out))
                .padding(.top, 4)
        case .paragraph(let line):
            Text(Markdown.inline(line)).textRenderer(Typewriter(shown: out))
        case .quote(let line):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(bloubTint.opacity(0.6)).frame(width: 3)
                Text(Markdown.inline(line)).foregroundStyle(.secondary).textRenderer(Typewriter(shown: out))
            }
            .fixedSize(horizontal: false, vertical: true)
        case .list(let ordered, let start, let items):
            let starts = items.reduce(into: [0]) { $0.append($0.last! + Markdown.inline($1).characters.count + 2) }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(items.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(start + i)." : "•")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(minWidth: 18, alignment: .trailing)
                        Text(Markdown.inline(items[i])).textRenderer(Typewriter(shown: min(out - Double(starts[i]), Double(starts[i + 1] - starts[i]) + 20)))
                    }
                    .opacity(out > Double(starts[i]) ? 1 : 0)
                }
            }
        case .code(let language, let code):
            CodeBlock(language: language, code: code, out: out)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

/// A code block: its language and Copy on top, the code below, scrolling sideways when a line is long.
private struct CodeBlock: View {
    let language: String
    let code: String
    let out: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: code, small: true)
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.top, 5)
            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(size: 14, design: .monospaced))
                    .lineSpacing(2)
                    .textRenderer(Typewriter(shown: out))
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }
}

/// Copy: puts the text on the clipboard and says "Copied" for a moment.
struct CopyButton: View {
    let text: String
    var small = false
    var iconOnly = false
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            withAnimation(.spring(duration: 0.25)) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.spring(duration: 0.25)) { copied = false }
            }
        } label: {
            if iconOnly {
                InkIcon(copied ? "check" : "copy", size: 14)
            } else {
                Label(copied ? "Copied" : "Copy", ink: copied ? "check" : "copy", size: small ? 12 : 14)
            }
        }
        .buttonStyle(MessageActionStyle(small: small))
        .help("Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
    }
}

/// The quiet buttons under a message: grey text, a soft tile when pointed at.
struct MessageActionStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, small: small) }

    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        let small: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: small ? 12 : 13))
                .foregroundStyle(.secondary)
                .padding(.horizontal, small ? 6 : 8)
                .frame(height: small ? 24 : 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Stop, in the send button's place while Bloub answers. Esc does the same.
struct StopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .frame(width: 10, height: 10)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.primary))
        }
        .buttonStyle(.plain)
        .growsOnHover()
        .keyboardShortcut(.escape, modifiers: [])
        .help("Stop (Esc)")
        .accessibilityLabel("Stop answering")
    }
}
