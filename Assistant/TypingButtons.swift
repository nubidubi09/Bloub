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

/// The small rimmed button inside a list: Send now, Stop.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(configuration.isPressed ? 0.14 : 0.07)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
            .fixedSize()
    }
}

/// Your waiting messages, above the typing box: each can be sent now or taken back.
struct QueueTray: View {
    let items: [String]
    let remove: (Int) -> Void
    var sendNow: ((Int) -> Void)? = nil
    var sentNow: [String] = []            // Code: you pressed Send now, he reads them at his next step
    var goesIn = ""                       // when that is
    var takeBack: (Int) -> Void = { _ in }

    var body: some View {
        if !items.isEmpty || !sentNow.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(sentNow.enumerated()), id: \.offset) { index, item in
                    row(item, remove: { takeBack(index) }) { Text(goesIn).font(.system(size: 12.5)).foregroundStyle(bloubTint) }
                }
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    row(item, remove: { remove(index) }) {
                        if let sendNow {
                            Button("Send now") { sendNow(index) }.buttonStyle(PillButtonStyle()).growsOnHover()
                                .accessibilityLabel("Send now: \(item)")
                        }
                    }
                }
                if !items.isEmpty { Text("Sent when he is done").font(.system(size: 12)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
        }
    }

    private func row(_ item: String, remove: @escaping () -> Void, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 8) {
            InkIcon("return", size: 13).foregroundStyle(.secondary)
            Text(item).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            trailing()
            Button(action: remove) { InkIcon("close", size: 10).frame(width: 20, height: 20).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Take back this queued message")
        }
        .font(.system(size: 13.5))
        .frame(minHeight: 24)
    }
}
