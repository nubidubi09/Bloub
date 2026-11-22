import AppKit
import os

/// Option and Command, from any app: a quick tap calls `onTap`; holding them calls `onHoldStart`, and letting go
/// after that calls `onHoldEnd`. It checks the held keys 20 times a second. That only works while other apps are
/// in front if the app has Input Monitoring permission (asked for at launch).
final class ModifierShortcut {
    private static let holdAfter = 0.3 // seconds: shorter is a tap, longer is talking
    private var pressedAt: Date?
    private var holding = false
    private var timer: Timer?

    init(onTap: @escaping @MainActor () -> Void, onHoldStart: @escaping @MainActor () -> Void,
         onHoldEnd: @escaping @MainActor () -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let flags = CGEventSource.flagsState(.combinedSessionState)
                let down = flags.contains([.maskCommand, .maskAlternate])
                    && !flags.contains(.maskShift) && !flags.contains(.maskControl)
                if down, self.pressedAt == nil {
                    self.pressedAt = .now
                } else if down, !self.holding, let at = self.pressedAt, Date.now.timeIntervalSince(at) >= Self.holdAfter {
                    self.holding = true
                    notchLog.notice("Option+Cmd held")
                    onHoldStart()
                } else if !down, self.pressedAt != nil {
                    if self.holding { onHoldEnd() } else {
                        notchLog.notice("Option+Cmd pressed")
                        onTap()
                    }
                    self.pressedAt = nil
                    self.holding = false
                }
            }
        }
    }
}
