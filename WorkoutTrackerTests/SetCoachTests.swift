import XCTest
@testable import WorkoutTracker

final class SetCoachTests: XCTestCase {
    private let dumbbell = SetCoach.Target(mode: .weightReps, weight: 10, repRange: 8...10,
                                           rirRange: 1...3, weightIncrement: 2)

    func testAboveRangeIncreasesOneDumbbellIncrementFromPerformedLoad() throws {
        let advice = try XCTUnwrap(SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 12, reps: 12, rir: 0)))
        XCTAssertEqual(advice.weight, 14)
        XCTAssertEqual(advice.reps, 8)
        XCTAssertTrue(advice.reason.contains("12 reps exceeded"))
    }

    func testTopRepsWithRIRAtLeastTwoBelowTargetMinimumIncreasesLoad() throws {
        let target = SetCoach.Target(mode: .weightReps, weight: 10, repRange: 8...10,
                                     rirRange: 3...5, weightIncrement: 2)
        let twoBelow = try XCTUnwrap(SetCoach.suggest(for: target, after: PerformedSet(weight: 10, reps: 10, rir: 1)))
        XCTAssertEqual(twoBelow.weight, 12)
        XCTAssertEqual(twoBelow.reps, 8)
        XCTAssertTrue(twoBelow.reason.contains("RIR 1"))

        let oneBelow = SetCoach.suggest(for: target, after: PerformedSet(weight: 10, reps: 10, rir: 2))
        XCTAssertEqual(oneBelow?.weight, 10)
        XCTAssertEqual(oneBelow?.reps, 10)
    }

    func testBelowRangeOrRIRZeroBeforeCeilingReducesLoad() {
        let belowRange = SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, reps: 7, rir: 2))
        XCTAssertEqual(belowRange?.weight, 8)
        XCTAssertEqual(belowRange?.reps, 8)
        XCTAssertTrue(belowRange?.reason.contains("fell short") == true)

        let failedEarly = SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, reps: 9, rir: 0))
        XCTAssertEqual(failedEarly?.weight, 8)
        XCTAssertEqual(failedEarly?.reps, 9)
        XCTAssertTrue(failedEarly?.reason.contains("RIR 0") == true)

        let failedAtTop = SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, reps: 10, rir: 0))
        XCTAssertEqual(failedAtTop?.weight, 10)
        XCTAssertEqual(failedAtTop?.reps, 10)
    }

    func testMissingRIRUsesOnlyReps() {
        let target = SetCoach.Target(mode: .weightReps, weight: 10, repRange: 8...10,
                                     rirRange: 3...5, weightIncrement: 2)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(reps: 11))?.weight, 12)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(reps: 10))?.weight, 10)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(reps: 7))?.weight, 8)
    }

    func testHoldsWhenThereIsNoLighterWeightedDumbbell() {
        let advice = SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 2, reps: 4, rir: 0))
        XCTAssertEqual(advice?.weight, 2)
        XCTAssertEqual(advice?.reps, 8)
        XCTAssertTrue(advice?.reason.contains("Hold load") == true)
    }

    func testBodyweightCanHoldOrUseAnExplicitAddedLoadIncrement() {
        let unweighted = SetCoach.Target(mode: .bodyweightReps, weight: nil, repRange: 8...10,
                                         rirRange: 1...3, weightIncrement: nil)
        let advice = SetCoach.suggest(for: unweighted, after: PerformedSet(reps: 15))
        XCTAssertEqual(advice?.weight, 0)
        XCTAssertEqual(advice?.reps, 10)

        let weighted = SetCoach.Target(mode: .bodyweightReps, weight: 2, repRange: 8...10,
                                       rirRange: 1...3, weightIncrement: 2)
        XCTAssertEqual(SetCoach.suggest(for: weighted, after: PerformedSet(reps: 11))?.weight, 2)
        XCTAssertEqual(SetCoach.suggest(for: weighted, after: PerformedSet(weight: 2, reps: 6))?.weight, 0)
    }

    func testBarbellRoundsBothDirectionsAndHoldsWhenStepIsUnavailable() {
        let barbell = BarbellLoadRounding(plates: PlateCalculator(platePairs: [20, 5, 2.5]), kilogramsPerUnit: 1)
        let target = SetCoach.Target(mode: .weightReps, weight: 70, repRange: 8...10,
                                     rirRange: 1...3, weightIncrement: 3)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(weight: 70, reps: 11), barbell: barbell)?.weight, 75)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(weight: 70, reps: 6), barbell: barbell)?.weight, 65)
        XCTAssertEqual(SetCoach.suggest(for: target, after: PerformedSet(weight: 20, reps: 6), barbell: barbell)?.weight, 20)

        let smallStep = SetCoach.Target(mode: .weightReps, weight: 70, repRange: 8...10,
                                        rirRange: 1...3, weightIncrement: 1)
        let hold = SetCoach.suggest(for: smallStep, after: PerformedSet(weight: 70, reps: 11), barbell: barbell)
        XCTAssertEqual(hold?.weight, 70)
        XCTAssertTrue(hold?.reason.contains("No loadable increase") == true)
    }

    func testBarbellUsesKilogramPlatesWithPoundLogs() throws {
        let kilogramsPerPound = 0.45359237
        let barbell = BarbellLoadRounding(plates: PlateCalculator(platePairs: [1.25]), kilogramsPerUnit: kilogramsPerPound)
        let target = SetCoach.Target(mode: .weightReps, weight: 20 / kilogramsPerPound, repRange: 8...10,
                                     rirRange: 1...3, weightIncrement: 5)
        let advice = try XCTUnwrap(SetCoach.suggest(for: target, after: PerformedSet(reps: 12), barbell: barbell))
        XCTAssertEqual(advice.weight, 22.5 / kilogramsPerPound, accuracy: 0.0001)
    }

    func testBarbellHoldsWhenTheRecordedLoadIsBelowTheConfiguredBar() {
        let barbell = BarbellLoadRounding(plates: PlateCalculator(), kilogramsPerUnit: 1)
        let target = SetCoach.Target(mode: .weightReps, weight: 15, repRange: 8...10,
                                     rirRange: 1...3, weightIncrement: 2.5)
        let advice = SetCoach.suggest(for: target, after: PerformedSet(weight: 15, reps: 7), barbell: barbell)
        XCTAssertEqual(advice?.weight, 15)
        XCTAssertTrue(advice?.reason.contains("Hold load") == true)
    }

    func testDeloadKeepsTargetAfterAnEasySetAndCanStillReduceLoad() {
        let easy = SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, reps: 11), isDeload: true)
        XCTAssertEqual(easy?.weight, 10)
        XCTAssertEqual(easy?.reps, 8)
        XCTAssertTrue(easy?.reason.contains("deload") == true)
        XCTAssertEqual(SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, reps: 7), isDeload: true)?.weight, 8)
    }

    func testBodyweightDeloadCanReduceRepsToReachTargetRIR() {
        let target = SetCoach.Target(mode: .bodyweightReps, weight: 0, repRange: 8...10, rirRange: 3...4,
                                     weightIncrement: nil)
        let advice = SetCoach.suggest(for: target, after: PerformedSet(reps: 8, rir: 2), isDeload: true)
        XCTAssertEqual(advice?.weight, 0)
        XCTAssertEqual(advice?.reps, 7)
    }

    func testSetWithoutRepsDoesNotCoach() {
        XCTAssertNil(SetCoach.suggest(for: dumbbell, after: PerformedSet(weight: 10, rir: 2)))
    }
}
