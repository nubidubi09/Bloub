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
                        .fontWeight(selected ? .medium : .regular)
                        .foregroundStyle(Color(nsColor: child && !selected ? .secondaryLabelColor : .labelColor)) // .primary came out black on black in dark mode
                    Spacer(minLength: 4)
                    if status == .waiting { Text("Waits for you").font(.system(size: 11.5)).foregroundStyle(Color(nsColor: .systemOrange)).fixedSize() }
                    else if status == .working { UnreadDot().accessibilityLabel("Working") }
                    else if item.unread && !dots { UnreadDot() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            MoreButton(overlays: overlays, target: target, visible: dots) // always there, so Tab reaches it
        }
        .padding(.leading, child ? 18 : 0)
        .listRowBackground( // our own calm highlight instead of Apple's selection colour; pointing at a row lights it a little
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? bloubTint.opacity(0.22) : Color(nsColor: .labelColor).opacity(dots ? 0.07 : 0))
                .padding(.horizontal, 8)
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RowFrames.all[item.id] = $0 } // where it is, for the click self-test
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { overlays.hovered = target } else if overlays.hovered == target { overlays.hovered = nil }
        }
    }
}
