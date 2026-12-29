import XCTest
@testable import Sprout

final class SproutTests: XCTestCase {
    func testFlowerCountSurvivesReplantingWithoutDoubleCounting() {
        var plant = SproutProgress()
        plant.water()
        plant.reset()
        XCTAssertEqual(plant.flowers, 0)
        for round in 1...2 {
            for _ in 0..<SproutProgress.goal { plant.water() }
            XCTAssertEqual(plant.flowers, round)
            plant.undo()
            XCTAssertEqual(plant.flowers, round - 1)
            plant.water()
            plant.reset()
            XCTAssertEqual(plant.flowers, round)
        }
    }

    func testWateringSequenceAndBounds() {
        enum Action { case start, water, undo, reset }
        let steps: [(Action, Int, Bool)] = [
            (.start, 0, false),
            (.water, 1, false),
            (.undo, 0, false),
            (.water, 1, false),
            (.water, 2, false),
            (.water, 3, true),
            (.water, 3, true),
            (.reset, 0, false),
            (.undo, 0, false)
        ]
        var plant = SproutProgress()
        for (index, step) in steps.enumerated() {
            let (action, count, blooming) = step
            switch action {
            case .start: break
            case .water: plant.water()
            case .undo: plant.undo()
            case .reset: plant.reset()
            }
            XCTAssertEqual(plant.count, count, "Step \(index): \(action)")
            XCTAssertEqual(plant.isBlooming, blooming, "Step \(index): \(action)")
        }
    }

    func testUndoFromFullBloomAndWaterAgain() {
        var plant = SproutProgress()
        for _ in 0..<3 { plant.water() }
        XCTAssertTrue(plant.isBlooming)
        plant.undo()
        XCTAssertEqual(plant.count, 2)
        XCTAssertFalse(plant.isBlooming)
        plant.water()
        XCTAssertTrue(plant.isBlooming)
    }
}
