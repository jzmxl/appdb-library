import XCTest

/// Goes through iOS's real file picker, the way a person would.
final class PickerTest: XCTestCase {
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }

    func testOpensAnIpaFromFiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "files"]
        app.launch()
        app.buttons["Add apps"].tap()
        app.buttons["Install from Files"].tap()
        sleep(4); shot("pick1")
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'Sample Notes'")).firstMatch
        if !file.waitForExistence(timeout: 5) {
            for name in ["Browse", "On My iPhone", "App Shelf"] {
                let b = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).allElementsBoundByIndex.last { $0.isHittable }
                print("STEP \(name) \(b != nil)")
                b?.tap(); sleep(2)
            }
        }
        shot("pick2")
        XCTAssertTrue(file.waitForExistence(timeout: 8), "file not listed")
        file.tap(); sleep(1); shot("pick3")
        let open = app.buttons["Open"].firstMatch
        if open.exists && open.isHittable { open.tap() }
        let asked = app.staticTexts["Install this app?"].waitForExistence(timeout: 15)
        shot("pick4")
        XCTAssertTrue(asked, "the file never reached App Shelf")
        XCTAssertTrue(app.staticTexts["sample.notes"].exists)
    }
}
