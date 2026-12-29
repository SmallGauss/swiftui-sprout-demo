import XCTest

final class SproutUITests: XCTestCase {
    @MainActor
    func testWaterUndoBloomAndRestart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-UITesting")
        app.launch()

        let meter = app.staticTexts["water-count"]
        let water = app.buttons["water"]
        let undo = app.buttons["undo"]
        let reset = app.buttons["reset"]

        @MainActor func expectStage(_ count: Int, _ title: String) {
            let check = NSPredicate(format: "label == %@", "已浇水 \(count) 次")
            let updated = XCTNSPredicateExpectation(predicate: check, object: meter)
            wait(for: [updated], timeout: 8)
            XCTAssertEqual(app.staticTexts["stage-title"].label, title)
            XCTAssertEqual(undo.isEnabled, count > 0)
            XCTAssertTrue((count == 3 ? reset : water).isHittable)
        }

        @MainActor func capture(_ name: String) {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            XCTAssertFalse(png.isEmpty)
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        XCTAssertTrue(meter.waitForExistence(timeout: 15))
        expectStage(0, "等一场小雨")
        capture("01-start")
        water.tap()
        expectStage(1, "小芽长高了")
        capture("02-watered")
        undo.tap()
        expectStage(0, "等一场小雨")
        water.tap()
        expectStage(1, "小芽长高了")
        water.tap()
        expectStage(2, "冒出花苞了")
        water.tap()
        expectStage(3, "开花啦！")
        XCTAssertEqual(app.staticTexts["flowers"].label, "已开花 1 朵")
        capture("03-grown")
        reset.tap()
        expectStage(0, "等一场小雨")
        XCTAssertEqual(app.staticTexts["flowers"].label, "已开花 1 朵")
    }
}
