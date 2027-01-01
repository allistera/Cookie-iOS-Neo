import XCTest

final class PhaseFiveUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAutomationsTabTogglesAndAddsNaturalLanguageRule() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        let automationsTab = app.tabBars.buttons["Automations"]
        XCTAssertTrue(automationsTab.waitForExistence(timeout: 5))
        automationsTab.tap()

        XCTAssertTrue(app.staticTexts["4 running"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["When a message has a deadline"].waitForExistence(timeout: 5))

        let promptField = app.textFields["automation-prompt-field"]
        if !promptField.waitForExistence(timeout: 2) || !promptField.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(promptField.waitForExistence(timeout: 5))
        promptField.tap()
        promptField.typeText("When a parcel arrives, file in Paper trail")

        let addButton = app.buttons["automation-prompt-add-button"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        XCTAssertTrue(app.staticTexts["5 running"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDocumentsListAndAddDocumentSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITesting"]
        app.launch()

        // Navigate to Search tab -> Go to Documents.
        let searchTab = app.tabBars.buttons["Search"]
        XCTAssertTrue(searchTab.waitForExistence(timeout: 5))
        searchTab.tap()

        let docsRow = app.buttons["search-go-to-documents"]
        XCTAssertTrue(docsRow.waitForExistence(timeout: 5))
        docsRow.tap()

        XCTAssertTrue(app.staticTexts["1 saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Reliability review notes"].waitForExistence(timeout: 5))

        // Open medium-detent Add a document sheet and verify all actions + Keep in menu.
        let addButton = app.buttons["documents-add-button"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        XCTAssertTrue(app.buttons["add-doc-scan-button"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-doc-file-button"].exists)
        XCTAssertTrue(app.buttons["add-doc-link-button"].exists)
        XCTAssertTrue(app.buttons["add-doc-folder-menu"].exists)
    }
}
