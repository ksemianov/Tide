import XCTest

final class FlowTests: XCTestCase {
    func testEdit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-seedPhoto"]
        app.launch()
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = spring.alerts.containing(NSPredicate(format: "label CONTAINS[c] 'Tide'")).firstMatch
        if alert.waitForExistence(timeout: 5) {
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "OK", "Allow Access", "Allow Adding Photos Only", "Zezwól"])).firstMatch
            guard allow.exists else { XCTFail("Check Photos permission"); return }
            allow.tap()
        }
        let seeded = app.staticTexts["Fixture ready"]
        guard seeded.waitForExistence(timeout: 15) else { XCTFail("Seed failed"); return }
        app.buttons["pick"].tap()
        let first = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        guard first.waitForExistence(timeout: 10) else { XCTFail("No picker cell"); return }
        let frame = first.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        let canvas = app.descendants(matching: .any)["canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.53))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 35)))
        app.buttons["erase"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["preview"].waitForExistence(timeout: 15))
        guard app.staticTexts["status"].label.contains("4242 × 2828") else {
            XCTFail("Unexpected photo size")
            return
        }
        app.buttons["preview"].press(forDuration: 0.6)
        app.buttons["save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["saved"].waitForExistence(timeout: 15))
    }
}
