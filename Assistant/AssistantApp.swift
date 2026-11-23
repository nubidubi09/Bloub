//
//  AssistantApp.swift
//  Assistant
//
//  Created by Ben on 22.11.26.
//

import SwiftUI
import os

@main
struct AssistantApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        Settings { SettingsView(settings: .shared) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchPanel?
    private var mainWindow: MainWindow?
    private var shortcut: ModifierShortcut?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS hides which keys are held in other apps unless the app may watch keyboard input
        // (System Settings > Privacy & Security > Input Monitoring). The first time, this shows the request.
        let allowed = CGPreflightListenEventAccess() || CGRequestListenEventAccess()
        notchLog.notice("Input Monitoring allowed: \(allowed)")
        #if DEBUG
        let testing = CommandLine.arguments.contains { ["-cycleNotch", "-sendNotch", "-openApp", "-openSettings"].contains($0) }
        let store = testing ? ChatStore(file: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "test-chats.json"))
                            : ChatStore() // test runs never touch your real chats
        #else
        let store = ChatStore()
        #endif
        let mainWindow = MainWindow(store: store)
        self.mainWindow = mainWindow
        let notch = NotchPanel(store: store, onOpenApp: { mainWindow.show(chat: $0) })
        self.notch = notch
        shortcut = ModifierShortcut(onTap: { notch.toggle() },
                                    onHoldStart: { notch.startListening() },
                                    onHoldEnd: { notch.stopListening() })
        #if DEBUG
        if CommandLine.arguments.contains("-cycleNotch") { // lets a test open and close the notch without a click
            notch.toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { notch.toggle() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { notch.toggle() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { notch.toggle() }
        }
        if CommandLine.arguments.contains("-openApp") { mainWindow.show() } // lets a test open the app window
        if CommandLine.arguments.contains("-openSettings") { openSettings() } // lets a test open the settings
        if CommandLine.arguments.contains("-sendNotch") { // open, ask, think, answer, close, open again
            notch.toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { notch.debugSend("Hi") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { notch.toggle() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { notch.toggle() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { notch.debugSend("Again") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { notch.toggle() }
        }
        #endif
    }

    /// A click on the Dock icon opens the app window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow?.show()
        return false
    }
}
