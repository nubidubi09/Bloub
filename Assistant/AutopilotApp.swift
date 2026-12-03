import AppKit
import EventKit
import UserNotifications

/// Bloub on his own in the running app: the real calendar, messages, files and key, and when to wake him.
extension Autopilot {
    static let shared: Autopilot = {
        var world = AutopilotWorld(caller: AI.call, key: { SettingsStore.shared.key }, connectors: .shared, chats: { [] },
                                   memory: { Brain.shared.pages.map { "- \($0.title): \($0.summary)" } },
                                   messages: MacMessages(), mail: MacMail(), home: URL.homeDirectory,
                                   versions: URL.applicationSupportDirectory.appending(path: "Assistant/Versions"),
                                   budget: .shared, announce: { _ in })
        var file = URL.applicationSupportDirectory.appending(path: "Assistant/autonomy.json")
        #if DEBUG
        if isTestRun { // never your messages, mail or files, and never Claude
            let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-autonomy-\(UUID().uuidString)")
            (world.caller, world.messages, world.mail, world.home, world.versions) = ({ _, _, _ in throw Claude.Failure.noKey }, DemoMessages(), DemoMail(), temp, temp.appending(path: "versions"))
            file = temp.appending(path: "autonomy.json")
        }
        #endif
        let (caller, key) = (world.caller, world.key)
        world.judge = { await Judge.check($0, helper: Helper(caller: caller, key: key)) } // Auto's separate safety check
        return Autopilot(file: file, world: world)
    }()

    /// The triggers: every 15 minutes, a change in your calendar, the Mac waking, and a first look soon after start.
    func start() {
        schedule()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Autopilot.shared.changed() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Autopilot.shared.changed(after: .seconds(60)) }
        }
        changed(after: .seconds(30))
    }
}

/// Mac banners for what he brings you.
final class Banners: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Banners()
    var open: () -> Void = {}

    func start() { UNUserNotificationCenter.current().delegate = self }

    func ask() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }

    func post(_ item: ActivityItem) {
        let content = UNMutableNotificationContent()
        content.title = item.title
        let first = item.report.split(separator: "\n").first.map { String($0).replacingOccurrences(of: "**", with: "") } ?? ""
        content.body = item.asking ? "I have a question: " + String((item.question ?? "").prefix(200))
            : (item.needsYou ? "Waits for your OK. " : "") + String(first.prefix(200))
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { Banners.shared.open() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
