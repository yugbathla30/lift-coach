import XCTest
@testable import WorkoutTracker

final class PlateCalculatorTests: XCTestCase {
    func testExactLoadUsesFewestPlates() {
        XCTAssertEqual(PlateCalculator().closest(to: 102.5),
                       .init(totalWeight: 102.5, platesPerSide: [25, 15, 1.25]))
        XCTAssertEqual(PlateCalculator(platePairs: [10, 5, 5]).closest(to: 40),
                       .init(totalWeight: 40, platesPerSide: [10]))
    }

    func testSearchUsesEachAvailablePairAtMostOnce() {
        let plates = PlateCalculator(platePairs: [10, 6, 5])
        XCTAssertEqual(plates.closest(to: 42), .init(totalWeight: 42, platesPerSide: [6, 5]))
        XCTAssertEqual(plates.closest(to: 100), .init(totalWeight: 62, platesPerSide: [10, 6, 5]))
    }

    func testInexactLoadsRoundToNearestAndTiesFavorTheLighterBar() {
        let plates = PlateCalculator(barWeight: 15, platePairs: [1.25])
        XCTAssertEqual(plates.closest(to: 10), .init(totalWeight: 15, platesPerSide: []))
        XCTAssertEqual(plates.closest(to: 16.25), .init(totalWeight: 15, platesPerSide: []))
        XCTAssertEqual(plates.closest(to: 16.5), .init(totalWeight: 17.5, platesPerSide: [1.25]))
        XCTAssertEqual(PlateCalculator(platePairs: []).closest(to: 80),
                       .init(totalWeight: 20, platesPerSide: []))
    }

    func testInvalidInputsAndMicroplates() {
        let plates = PlateCalculator(platePairs: [0, -1, .infinity, 0.125])
        XCTAssertEqual(plates.closest(to: 20.25), .init(totalWeight: 20.25, platesPerSide: [0.125]))
        XCTAssertNil(plates.closest(to: .nan))
        XCTAssertNil(plates.closest(to: -1))
        XCTAssertNil(PlateCalculator(barWeight: 0).closest(to: 40))
    }
}
