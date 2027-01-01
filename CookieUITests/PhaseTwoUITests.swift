import XCTest

final class PhaseTwoUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testReviewAIDraftEditAndSendOnTap() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        app.tabBars.buttons["Mail"].tap()

        let timesheetRow = app.buttons["email-row-msg-timesheet"]
        XCTAssertTrue(timesheetRow.waitForExistence(timeout: 5))
        timesheetRow.tap()

        // Bottom Reply ready bar shows Review button.
        let replyButton = app.buttons["detail-reply-button"]
        XCTAssertTrue(replyButton.waitForExistence(timeout: 5))
        replyButton.tap()

        // Reply sheet opens with AI notice and editable body; never auto-sends.
        XCTAssertTrue(app.staticTexts["reply-ai-notice"].waitForExistence(timeout: 5))
        let recipient = app.descendants(matching: .any)["reply-to-field"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        XCTAssertEqual(recipient.value as? String, "abhishek@company.example")
        let sendButton = app.buttons["reply-send-button"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 5))
        XCTAssertTrue(sendButton.isEnabled)

        // Tap Send explicitly and verify sheet dismisses.
        sendButton.tap()
        XCTAssertFalse(app.staticTexts["reply-ai-notice"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testArchiveShowsUndoBannerAndRestoresEmail() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        app.tabBars.buttons["Mail"].tap()

        let renewalRow = app.buttons["email-row-msg-renewal"]
        XCTAssertTrue(renewalRow.waitForExistence(timeout: 5))
        renewalRow.tap()

        let archiveButton = app.buttons["detail-archive-button"]
        XCTAssertTrue(archiveButton.waitForExistence(timeout: 5))
        archiveButton.tap()

        // Back on Mail, Undo banner appears and restores the archived email when tapped.
        let undoButton = app.buttons["undo-archive-button"]
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        undoButton.tap()

        XCTAssertTrue(app.buttons["email-row-msg-renewal"].waitForExistence(timeout: 5))
    }
}
