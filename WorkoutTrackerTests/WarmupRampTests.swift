import XCTest
@testable import WorkoutTracker

final class WarmupRampTests: XCTestCase {
    func testDefaultBarAndPercentageSteps() {
        XCTAssertEqual(WarmupRamp.generate(for: 100), [
            .init(weight: 20, reps: 10), .init(weight: 50, reps: 5),
            .init(weight: 70, reps: 3), .init(weight: 85, reps: 1),
        ])
    }

    func testRoundsPercentagesToAvailablePairs() {
        let plates = PlateCalculator(barWeight: 15, platePairs: [10, 5, 2.5])
        XCTAssertEqual(WarmupRamp.generate(for: 55, using: plates), [
            .init(weight: 15, reps: 10), .init(weight: 25, reps: 5),
            .init(weight: 40, reps: 3), .init(weight: 45, reps: 1),
        ])
    }

    func testLightTargetsOnlyUseDistinctWarmupLoadsBelowTheWorkingWeight() {
        XCTAssertEqual(WarmupRamp.generate(for: 22.5), [.init(weight: 20, reps: 10)])
        XCTAssertEqual(WarmupRamp.generate(for: 20), [.init(weight: 20, reps: 10)])
        XCTAssertTrue(WarmupRamp.generate(for: 19).isEmpty)
        XCTAssertTrue(WarmupRamp.generate(for: .infinity).isEmpty)
    }

    func testCompoundInferenceDistinguishesSeededExercisesWithSecondaryMuscles() {
        XCTAssertTrue(WarmupRamp.isCompoundMovement("Flat Bench Press"))
        XCTAssertTrue(WarmupRamp.isCompoundMovement("Lat Pulldown"))
        XCTAssertFalse(WarmupRamp.isCompoundMovement("Straight-Arm Pulldown"))
        XCTAssertFalse(WarmupRamp.isCompoundMovement("Pec Deck Fly"))
    }
}
