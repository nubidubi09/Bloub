import SwiftUI

/// What a chat and a Code session share in the sidebar (menu mockup approved 25 Nov): pinned, unread, a section, under
/// another one (one level deep), folded and archived.
protocol Listed {
    var id: UUID { get }
    var title: String { get }
    var pinned: Bool { get }
    var unread: Bool { get }
    var section: UUID? { get }
    var parent: UUID? { get }
    var folded: Bool { get }
    var archived: Bool { get }
}

/// The rules of nesting, the same for both lists. One level: a parent is never nested, and a nested one has no children.
enum Nesting {
    /// What stands on its own: not archived, and not under something that is still in the list.
    static func top<T: Listed>(_ items: [T]) -> [T] {
        let shown = Set(items.filter { !$0.archived }.map(\.id))
        return items.filter { item in !item.archived && (item.parent.map { !shown.contains($0) } ?? true) }
    }

    static func children<T: Listed>(of id: UUID, in items: [T]) -> [T] { items.filter { $0.parent == id && !$0.archived } }

    /// What `id` may be put under. Nothing when it has children of its own.
    static func parents<T: Listed>(for id: UUID, in items: [T]) -> [T] {
        guard children(of: id, in: items).isEmpty else { return [] }
        let now = items.first { $0.id == id }?.parent
        return top(items).filter { $0.id != id && $0.id != now }
    }
}

/// Where the rows are on screen, for the self-test that clicks them (`-clickDemo`).
enum RowFrames { nonisolated(unsafe) static var all: [UUID: CGRect] = [:] } // written and read on the main thread only

/// One row of the Chat list or of Code's session list: the same in both.
/// A chat's or session's name in the sidebar: short (Ben, 3 Dec), cut at a word, on one line.
nonisolated enum ShortTitle {
    static let length = 26
    static func of(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard line.count > length else { return line }
        let cut = line.prefix(length)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) // no "…": a long name fades out at the edge
    }
}

/// A group's heading like Claude's sidebar (Ben, 3 Dec): its name and a chevron, in line with the chats; a click folds it.
struct GroupHeader: View {
    let title: String
    @Binding var folded: Bool
    var hover: ((Bool) -> Void)? = nil

    var body: some View {
        Button { folded.toggle() } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color(nsColor: .secondaryLabelColor)).lineLimit(1)
                InkIcon("chevron-right", size: 9).rotationEffect(.degrees(folded ? 0 : 90)).foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                Spacer(minLength: 0)
            }
            .padding(.leading, 10).padding(.top, 16).padding(.bottom, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { hover?($0) }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .accessibilityLabel("\(title), \(folded ? "folded" : "open")")
        .accessibilityHint(folded ? "Shows its chats" : "Hides its chats")
    }
}

/// After the first chats of a group: "See more" / "See less".
struct SeeMoreRow: View {
    let hidden: Int
    @Binding var open: Bool

    var body: some View {
        Button { open.toggle() } label: {
            Text(open ? "See less" : "See more (\(hidden))").font(.system(size: 13.5)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .padding(.leading, 10).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }
}

/// Pressing a row answers at once, like a real button (Ben, 3 Dec: snappy, no wobble).
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct ListRow: View {
    let item: any Listed
    let selected: Bool
    var child = false
    var hasChildren = false
    let overlays: Overlays
    let target: Overlays.Target
    let open: () -> Void
    let toggleFold: () -> Void
    var status: Status? = nil // a sub-session: working, or waiting for you
    enum Status { case working, waiting }

    var body: some View {
        let dots = overlays.hovered == target || overlays.menu?.target == target
        HStack(spacing: 4) {
            if hasChildren {
                Button(action: toggleFold) {
                    InkIcon("chevron-right", size: 10).rotationEffect(.degrees(item.folded ? 0 : 90))
                        .foregroundStyle(.secondary).frame(width: 14, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.folded ? "Show what is under it" : "Hide what is under it")
            }
            Button(action: open) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .lineLimit(1)
                        .fixedSize()
                        .fontWeight(selected ? .medium : .regular)
                        .foregroundStyle(Color(nsColor: child && !selected ? .secondaryLabelColor : .labelColor)) // .primary came out black on black in dark mode
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)) // fades out, like Claude's sidebar (Ben, 3 Dec)
                    if status == .waiting { Text("Waits for you").font(.system(size: 11.5)).foregroundStyle(Color(nsColor: .systemOrange)).fixedSize() }
                    else if status == .working { UnreadDot().accessibilityLabel("Working") }
                    else if item.unread && !dots { UnreadDot() }
                }
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            MoreButton(overlays: overlays, target: target, visible: dots) // always there, so Tab reaches it
        }
        .padding(.leading, child ? 18 : 0)
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 3)
        .background( // pointing at a row lights a soft square around it, the "…" included (Ben, 3 Dec)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? AnyShapeStyle(bloubTint.opacity(0.22)) : AnyShapeStyle(Color(nsColor: .labelColor).opacity(dots ? 0.07 : 0)))
        )
        .contentShape(Rectangle())
        .listRowBackground(Color.clear) // our square, not Apple's
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RowFrames.all[item.id] = $0 } // where it is, for the click self-test
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in // at once: no animation on pointing
            if inside { overlays.hovered = target } else if overlays.hovered == target { overlays.hovered = nil }
        }
    }
}
