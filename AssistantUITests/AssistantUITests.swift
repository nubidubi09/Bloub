//
//  AssistantUITests.swift
//  AssistantUITests
//
//  Created by Ben on 22.11.26.
//

import AppKit
import XCTest

final class AssistantUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
        // A second copy fails to start, and launching would close the Bloub you have open: skip instead (25 Nov).
        try XCTSkipUnless(NSRunningApplication.runningApplications(withBundleIdentifier: "com.notchassistant.Assistant").isEmpty,
                          "Bloub is already open: quit it to run the UI tests")
    }

    /// Test mode: temporary data and no real Claude.
    @MainActor private func testApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-openApp"]
        return app
    }

    @MainActor
    func testExample() throws {
        testApp().launch()
    }

    @MainActor
    func testLaunchPerformance() throws {
        let app = testApp()
        measure(metrics: [XCTApplicationLaunchMetric()]) { app.launch() }
    }
}
