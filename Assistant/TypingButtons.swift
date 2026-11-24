import SwiftUI

/// Talking into the typing box (Ben, 24 Nov): the voice button listens until you press it again, then your words are
/// added to what you typed. The same listening Apple's speech recognition does for the notch, on this Mac when it can.
@MainActor @Observable final class Dictation {
    private(set) var listening = false
    private(set) var problem: String?
    @ObservationIgnored private let listener = Listener()

    func toggle(into text: Binding<String>) {
        if listening { finish(into: text); return }
        listening = true
        problem = nil
        Task {
            if let why = await listener.start(level: { _ in }) {
                problem = why
                listening = false
            }
        }
    }

    private func finish(into text: Binding<String>) {
        listener.stop { [weak self] said, heard in
            Task { @MainActor in
                guard let self else { return }
                self.listening = false
                if !said.isEmpty {
                    text.wrappedValue += (text.wrappedValue.isEmpty || text.wrappedValue.hasSuffix(" ") ? "" : " ") + said
                } else if !heard {
                    self.problem = "I didn't hear anything. Is the microphone allowed?"
                }
            }
        }
    }
}

/// The round buttons at the typing box's right edge grow a little when you point at them.
private struct Grow: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.scaleEffect(hovering ? 1.08 : 1).onHover { hovering = $0 }.animation(.spring(duration: 0.2), value: hovering)
    }
}

extension View { func growsOnHover() -> some View { modifier(Grow()) } }

/// The voice button, left of send. Red while it listens.
struct MicButton: View {
    let dictation: Dictation
    @Binding var text: String

    var body: some View {
        Button { dictation.toggle(into: $text) } label: {
            InkIcon("voice", size: 17)
                .foregroundStyle(dictation.listening ? AnyShapeStyle(Color(red: 0.92, green: 0.27, blue: 0.27)) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 30)
                .background(Circle().fill(dictation.listening ? Color.red.opacity(0.15) : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .growsOnHover()
        .help(dictation.listening ? "Stop listening" : "Talk instead of typing")
        .accessibilityLabel(dictation.listening ? "Stop listening" : "Talk instead of typing")
    }
}

/// While he answers: the ↵ button puts what you wrote in line, to be sent when he is done.
struct QueueButton: View {
    let empty: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            InkIcon("return", size: 16)
                .foregroundStyle(empty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .frame(width: 30, height: 30)
                .background(Circle().strokeBorder(.primary.opacity(empty ? 0.1 : 0.3), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(empty)
        .growsOnHover()
        .help("Send it when he is done (Return)")
        .accessibilityLabel("Queue message")
    }
}

/// Your queued messages, above the typing box: each can be taken back.
struct QueueTray: View {
    let items: [String]
    let remove: (Int) -> Void

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        InkIcon("return", size: 13).foregroundStyle(.secondary)
                        Text(item).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        Button { remove(index) } label: { InkIcon("close", size: 10).frame(width: 20, height: 20).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Take back this queued message")
                    }
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                }
                Text("Sent when he is done").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
        }
    }
}
