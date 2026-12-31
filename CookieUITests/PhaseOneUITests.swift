import XCTest

final class PhaseOneUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testWorkingTabsMailDetailAndRemoteImageBlocking() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        // All 5 tabs are live in Phase 5: Today, Mail, Plan, Automations, plus Search.
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
        let mailTab = app.tabBars.buttons["Mail"]
        XCTAssertTrue(mailTab.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Plan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Automations"].waitForExistence(timeout: 5))
        mailTab.tap()

        // Needs you shows the sample email row.
        let timesheetRow = app.buttons["email-row-msg-timesheet"]
        XCTAssertTrue(timesheetRow.waitForExistence(timeout: 5))
        timesheetRow.tap()

        // Message detail shows subject and Key points, then opens full email.
        XCTAssertTrue(app.staticTexts["message-detail-subject"].waitForExistence(timeout: 5))
        let readFullButton = app.buttons["read-full-email-button"]
        XCTAssertTrue(readFullButton.waitForExistence(timeout: 5))
        readFullButton.tap()

        // Untrusted remote images are blocked by default until explicit tap.
        let blockedBanner = app.otherElements["remote-images-blocked-banner"]
        XCTAssertTrue(blockedBanner.waitForExistence(timeout: 5))
        let loadImagesButton = app.buttons["load-remote-images-button"]
        XCTAssertTrue(loadImagesButton.exists)
        loadImagesButton.tap()
        XCTAssertFalse(blockedBanner.waitForExistence(timeout: 2))
    }

    @MainActor
    func testEmptyInboxShowsSleepingCookieState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-EmptyInbox"]
        app.launch()

        app.tabBars.buttons["Mail"].tap()
        XCTAssertTrue(app.staticTexts["No emails in your inbox."].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOfflineStateShowsClearOfflineFeedback() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-OfflineMode"]
        app.launch()

        app.tabBars.buttons["Mail"].tap()
        XCTAssertTrue(app.staticTexts["You’re offline"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSignedOutShowsSignInScreen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting", "-SignedOut"]
        app.launch()

        XCTAssertTrue(app.buttons["sign-in-button"].waitForExistence(timeout: 5))
    }
}
