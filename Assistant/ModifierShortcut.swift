import AppKit
import os

/// Calls `onPress` when Option and Command are pressed together, from any app.
/// It checks the held keys 20 times a second. That only works while other apps are in front if the app has
/// Input Monitoring permission (asked for at launch).
final class ModifierShortcut {
    private var wasDown = false
    private var timer: Timer?

    init(onPress: @escaping @MainActor () -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let flags = CGEventSource.flagsState(.combinedSessionState)
                let down = flags.contains([.maskCommand, .maskAlternate])
                    && !flags.contains(.maskShift) && !flags.contains(.maskControl)
                if down && !self.wasDown {
                    notchLog.notice("Option+Cmd pressed")
                    onPress()
                }
                self.wasDown = down
            }
        }
    }
}
