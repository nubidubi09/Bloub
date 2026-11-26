import AppKit
import os

/// What the two keys are doing, judged from what is held right now. Plain logic, so it can be tested.
nonisolated struct ShortcutPress {
    enum Event: Equatable { case pressed, held, tapped, released, other }
    static let holdAfter = 0.3 // seconds: shorter is a tap, longer is talking
    private var since: Double?
    private var holding = false
    private var spoiled = false // another key joined: not ours until you let go

    /// `both`: Option and Command are down. `more`: Shift or Control too. `typed`: a key or click since they went down.
    mutating func step(both: Bool, more: Bool, typed: (_ since: Double) -> Bool, now: Double) -> Event? {
        guard both else {
            defer { self = ShortcutPress() }
            return since == nil || spoiled ? nil : holding ? .released : .tapped
        }
        guard let start = since else {
            since = now
            spoiled = more
            return more ? nil : .pressed
        }
        guard !spoiled, !holding else { return nil }
        if more || typed(now - start) {
            spoiled = true
            return .other
        }
        guard now - start >= Self.holdAfter else { return nil }
        holding = true
        return .held
    }
}

/// Option and Command, from any app: it reports the moment they go down, whether that became a tap or talking, and
/// when another key showed it was a different shortcut. It checks the held keys 33 times a second. That only works
/// while other apps are in front if the app has Input Monitoring permission (asked for at launch).
final class ModifierShortcut {
    private var press = ShortcutPress()
    private var timer: Timer?

    init(on event: @escaping @MainActor (ShortcutPress.Event) -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let flags = CGEventSource.flagsState(.combinedSessionState)
                let got = self.press.step(both: flags.contains([.maskCommand, .maskAlternate]),
                                          more: flags.contains(.maskShift) || flags.contains(.maskControl),
                                          typed: { seconds in [CGEventType.keyDown, .leftMouseDown].contains {
                                              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < seconds } },
                                          now: ProcessInfo.processInfo.systemUptime)
                if let got {
                    notchLog.notice("Option+Cmd \(String(describing: got), privacy: .public)")
                    event(got)
                }
            }
        }
    }
}
