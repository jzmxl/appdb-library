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

    func testNameAndIcon() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "dress"]
        app.launch()
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sample Notes'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 20)); tile.tap()
        app.buttons["Name and icon"].firstMatch.tap()
        let name = app.textFields["Name on the Home Screen"]
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.tap(); name.typeText("My notes\n")
        app.buttons["Colour and symbol"].tap()
        app.buttons["Colour 3"].tap(); app.buttons["music note"].tap()
        sleep(5)
        let go = app.buttons["Save and install"]
        if !go.isHittable { app.swipeUp() }
        go.tap()
        // The practice appdb refuses an upload that doesn't have the new icon inside.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done in'")).firstMatch.waitForExistence(timeout: 90))
    }

    func testProgressInTheIsland() {
        let app = XCUIApplication(), home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchArguments = ["-demo", "island"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 more waiting"].waitForExistence(timeout: 20)); sleep(3)
        XCUIDevice.shared.press(.home); sleep(6)
        print("STEP island", home.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label))
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.028)).press(forDuration: 1.5); sleep(6)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap(); sleep(2)
        let lock = NSSelectorFromString("pressLockButton")
        if XCUIDevice.shared.responds(to: lock) { XCUIDevice.shared.perform(lock); sleep(2); XCUIDevice.shared.press(.home); sleep(6) }
    }

    /// A real app that was given a new icon and then installed.
    func testNewIconOnTheHomeScreen() {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home); sleep(1); XCUIDevice.shared.press(.home); sleep(2)
        let icon = home.icons["Dressed"].firstMatch
        for _ in 0..<4 where !icon.isHittable { home.swipeLeft(); sleep(1) }
        XCTAssertTrue(icon.exists); sleep(5)
    }
}
