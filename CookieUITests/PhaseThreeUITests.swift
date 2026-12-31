import XCTest

final class PhaseThreeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTodayNextEventPauseAndCatchUp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        // Today loads with next event hero card and attention list.
        XCTAssertTrue(app.staticTexts["today-availability-heading"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["today-next-event-card"].waitForExistence(timeout: 5))

        // Pause inbox and verify paused banner + Resume button.
        let pauseButton = app.buttons["today-pause-button"]
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 5))
        pauseButton.tap()
        let resumeButton = app.buttons["today-resume-button"]
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 5))
        resumeButton.tap()
        XCTAssertFalse(resumeButton.waitForExistence(timeout: 2))

        // Open Catch up on time away and verify headings + sections.
        let catchUpRow = app.buttons["today-catch-up-row"]
        XCTAssertTrue(catchUpRow.waitForExistence(timeout: 5))
        catchUpRow.tap()

        XCTAssertTrue(app.staticTexts["While you were away."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Decisions made"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Meetings changed"].waitForExistence(timeout: 5))
    }
}
