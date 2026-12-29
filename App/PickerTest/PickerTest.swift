import XCTest

/// Goes through iOS's real file picker, the way a person would.
final class PickerTest: XCTestCase {
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }

    func testOpensAnIpaFromFiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "files", "-forcefix"]
        app.launch()
        app.buttons["Add apps"].tap()
        app.buttons["Install from Files"].tap()
        let browse = app.buttons["Browse"].firstMatch
        if browse.waitForExistence(timeout: 60) { browse.tap() }
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'Sample Notes' OR identifier CONTAINS 'Sample Notes'")).firstMatch
        let there = file.waitForExistence(timeout: 60)
        shot("pick2")
        if !there { print("STEP cells", app.cells.allElementsBoundByIndex.map { $0.label + "|" + $0.identifier }) }
        XCTAssertTrue(there, "file not listed")
        file.tap(); sleep(1); shot("pick3")
        let open = app.buttons["Open"].firstMatch
        if open.exists && open.isHittable { open.tap() }
        print("STEP open tapped, picker still up:", { sleep(4); return open.exists }())
        let asked = app.staticTexts["Install this app?"].waitForExistence(timeout: 15)
        shot("pick4")
        XCTAssertTrue(asked, "the file never reached App Installer")
        XCTAssertTrue(app.staticTexts["sample.notes"].exists)
    }

    func testInstallsFromItsOwnFolder() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "files"]
        app.launch()
        XCTAssertTrue(app.staticTexts["In your App Installer folder"].waitForExistence(timeout: 20))
        app.buttons["Install"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Install this app?"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["sample.notes"].exists)
        shot("pick5")
    }

    func testQueueOpensAndPauses() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "signing"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 more waiting"].waitForExistence(timeout: 20))
        app.buttons["Pause"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Paused, 1 waiting"].waitForExistence(timeout: 5))
        app.staticTexts["Paused, 1 waiting"].tap()
        XCTAssertTrue(app.navigationBars["Waiting"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["NAS Downloads"].exists)
    }

    func testStatisticsAndCollections() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "shelf"]
        app.launch()
        app.buttons["Statistics"].tap()
        XCTAssertTrue(app.staticTexts["Installs each week"].waitForExistence(timeout: 10))
        app.buttons["Year"].tap()
        XCTAssertTrue(app.staticTexts["Installs each month"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Add apps"].tap()
        app.buttons["New collection"].tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Tools"); app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Tools"].waitForExistence(timeout: 5))
    }
}
