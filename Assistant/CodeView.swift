import AppKit
import SwiftUI

/// Which folder Code mode works in, and the task running there. One task at a time for now.
// shortcut: tasks live only while the app runs; keep them in the chat file when Code mode gets its own list
@Observable final class CodeSession {
    var task: CodeTask?

    /// Lets you pick the folder (the Mac's own folder picker) and starts a fresh task there.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Work here"
        panel.message = "Pick the folder Bloub may work in. He can't touch anything outside it."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(in: url)
    }

    func start(in folder: URL, caller: CodeTask.Caller? = nil) {
        let settings = SettingsStore.shared
        task = caller.map { CodeTask(workspace: Workspace(root: folder), mode: settings.approval, model: settings.model, key: "test", caller: $0) }
            ?? CodeTask(workspace: Workspace(root: folder), mode: settings.approval, model: settings.model, key: settings.key)
    }
}

/// Code mode: first the folder, then you and Bloub working in it. Every change shows with an Undo; changes that need
/// your OK show Allow and Don't.
struct CodeView: View {
    @Bindable var session: CodeSession
    let place: WindowPlace
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        if let task = session.task {
            working(task)
        } else {
            VStack(spacing: 14) {
                Bloub(center: place.center, caret: nil, typedAt: .distantPast, entrance: .greet(big: false),
                      maxTravel: 0, maxRight: 0, hidden: 0...0, ink: .primary, eyes: Color(nsColor: .windowBackgroundColor))
                    .frame(width: 90, height: 90)
                Text("Pick a folder to work in")
                    .font(.system(size: 22, weight: .semibold))
                Text("Bloub reads and changes files only in that folder. He keeps a copy before every change, so you can undo it, and asks before deleting anything.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                Button("Choose folder…") { session.chooseFolder() }
                    .buttonStyle(SolidButtonStyle(prominent: true))
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func working(_ task: CodeTask) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(task.workspace.root.lastPathComponent).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text(task.mode.name).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if task.cost > 0 {
                    Text(MessageRow.price(task.cost)).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
                }
                Button("Change folder…") { session.chooseFolder() }
                    .buttonStyle(SolidButtonStyle())
                    .disabled(task.working)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(task.entries) { entry in
                            row(entry, in: task).id(entry.id)
                        }
                        if task.working {
                            ThinkingDots(ink: .primary).id("working")
                        }
                        if task.planWaiting {
                            HStack(spacing: 10) {
                                Text("That's Bloub's plan. Nothing changes until you say yes.")
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                Spacer()
                                Button("Approve plan") { task.approvePlan() }
                                    .buttonStyle(SolidButtonStyle(prominent: true))
                            }
                            .solidCard(padding: 12)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: task.entries.count) {
                    withAnimation(.spring(duration: 0.4)) { scroller.scrollTo(task.entries.last?.id, anchor: .bottom) }
                }
            }
            input(task)
        }
    }

    @ViewBuilder private func row(_ entry: CodeTask.Entry, in task: CodeTask) -> some View {
        switch entry.kind {
        case .you(let said):
            HStack {
                Spacer(minLength: 80)
                Text(said)
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        case .bloub(let said):
            Text(said).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
        case .notice(let said):
            Label(said, systemImage: "exclamationmark.bubble").font(.system(size: 14)).foregroundStyle(.secondary)
        case .action(let action):
            ActionRow(action: action,
                      allow: { task.answer(entry.id, yes: true) },
                      refuse: { task.answer(entry.id, yes: false) },
                      undo: { task.undo(entry.id) })
        }
    }

    private func input(_ task: CodeTask) -> some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || task.working
        return HStack(alignment: .bottom, spacing: 10) {
            TextField("Tell Bloub what to do in this folder", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(1...8)
                .focused($typing)
                .onSubmit { send(task) }
                .padding(.vertical, 6)
            Button { send(task) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(empty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.background))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(empty ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.primary)))
            }
            .buttonStyle(.plain)
            .disabled(empty)
            .help("Send")
            .accessibilityLabel("Send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .haloGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), cornerRadius: 22, glow: typing)
        .frame(maxWidth: 720)
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .padding(.top, 8)
        .onAppear { typing = true }
    }

    private func send(_ task: CodeTask) {
        guard !task.working else { return }
        task.send(text)
        text = ""
    }
}

/// One thing Bloub does to a file: waiting for your OK, done (with Undo), undone, refused or failed.
private struct ActionRow: View {
    let action: CodeTask.Action
    let allow: () -> Void
    let refuse: () -> Void
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            Text(action.words).font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            switch action.state {
            case .asking:
                Button("Don't", action: refuse).buttonStyle(SolidButtonStyle())
                Button(action.words.hasPrefix("Delete") ? "Delete" : "Allow", action: allow)
                    .buttonStyle(SolidButtonStyle(prominent: true, destructive: action.words.hasPrefix("Delete")))
            case .done:
                Button("Undo", action: undo).buttonStyle(SolidButtonStyle())
            case .undone:
                Text("Undone").font(.system(size: 12)).foregroundStyle(.secondary)
            case .refused(let why):
                Text("Not done: \(why)").font(.system(size: 12)).foregroundStyle(.secondary)
            case .failed(let why):
                Text(why).font(.system(size: 12)).foregroundStyle(.red).lineLimit(2)
            }
        }
        .solidCard(padding: 10)
    }

    private var icon: String {
        action.words.hasPrefix("Delete") ? "trash" : action.words.hasPrefix("Write") ? "doc.badge.plus" : "pencil"
    }
}
