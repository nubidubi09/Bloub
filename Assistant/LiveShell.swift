import AppKit
import SwiftTerm
import SwiftUI

/// The terminal in Code mode (P5): a real zsh session in the project folder, like Terminal.app, on SwiftTerm
/// (MIT, Ben approved it 24 Nov). It is yours: cd, colours, Ctrl-C, history and programs like `top` or `vim` work.
/// Bloub's own commands don't go in here; they show in the chat as "Ran 2 commands" and run apart from this shell.
@MainActor @Observable final class LiveShell: NSObject, LocalProcessTerminalViewDelegate {
    private(set) var view: LocalProcessTerminalView
    private(set) var ended: Int32?? = nil // nil: still running; .some(code): the shell ended (you typed exit), code nil = signal
    private(set) var generation = 0       // a new view after "Start again"
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var started = false

    init(folder: URL) {
        self.folder = folder
        view = Self.makeView()
        super.init()
        view.processDelegate = self
    }

    private static func makeView() -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: .zero)
        view.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = NSColor(white: 0.08, alpha: 1) // stays dark in light mode, like Terminal's dark profiles
        view.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
        return view
    }

    /// Starts zsh the first time the terminal is shown, as a login shell so your usual tools are found.
    func startIfNeeded() {
        guard !started else { return }
        started = true
        view.startProcess(executable: "/bin/zsh", args: ["-l"], currentDirectory: folder.path)
    }

    /// The session is gone: its shell goes too.
    func stop() { if started { view.terminate() } }

    /// After the shell ended: a fresh one in the same folder.
    func restart() {
        view.terminate()
        view = Self.makeView()
        view.processDelegate = self
        ended = nil
        generation += 1
        started = false
        startIfNeeded()
    }

    // MARK: LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in self.ended = .some(exitCode) }
    }
}

/// The shell's view, for SwiftUI. It takes the keyboard when it shows.
struct ShellView: NSViewRepresentable {
    let shell: LiveShell

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        shell.startIfNeeded()
        DispatchQueue.main.async { shell.view.window?.makeFirstResponder(shell.view) }
        return shell.view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {}
}
