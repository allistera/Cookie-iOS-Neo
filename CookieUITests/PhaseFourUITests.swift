import XCTest

final class PhaseFourUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPlanWeekFindATimeAndProjectsHierarchy() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        let planTab = app.tabBars.buttons["Plan"]
        XCTAssertTrue(planTab.waitForExistence(timeout: 5))
        planTab.tap()

        // Week segment shows 7-day strip and Without a time section.
        XCTAssertTrue(app.otherElements["plan-day-strip"].waitForExistence(timeout: 5))
        let findTimeButton = app.buttons["plan-find-time-pt-renewal"]
        XCTAssertTrue(findTimeButton.waitForExistence(timeout: 5))
        findTimeButton.tap()
        XCTAssertFalse(findTimeButton.waitForExistence(timeout: 3))

        // Switch to Projects segment and verify grouped Work -> Admin tasks & subtasks.
        let projectsSegment = app.segmentedControls["plan-segment-picker"].buttons["Projects"]
        XCTAssertTrue(projectsSegment.waitForExistence(timeout: 5))
        projectsSegment.tap()

        XCTAssertTrue(app.staticTexts["Work"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["project-row-proj-admin"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Add the missing days"].waitForExistence(timeout: 5))
    }
}
