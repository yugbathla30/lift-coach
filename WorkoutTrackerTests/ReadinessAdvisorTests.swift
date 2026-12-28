import XCTest
@testable import WorkoutTracker

final class ReadinessAdvisorTests: XCTestCase {
    private let lift = Prescription(mode: .weightReps, sets: 3, minReps: 8, maxReps: 10,
                                    startingWeight: 50, weightIncrement: 2.5, targetRIRRange: 1...3)
    private let shortSleep = ReadinessCheckIn(sleepHours: 6, energy: 3, soreness: 1)
    private let lowEnergy = ReadinessCheckIn(sleepHours: 7, energy: 2, soreness: 1)

    func testEitherThresholdTriggersAtTheBoundary() {
        XCTAssertEqual(ReadinessAdvisor.reason(for: shortSleep), .shortSleep)
        XCTAssertEqual(ReadinessAdvisor.reason(for: lowEnergy), .lowEnergy)
        XCTAssertEqual(ReadinessAdvisor.reason(for: .init(sleepHours: 6, energy: 2, soreness: 1)), .both)
        XCTAssertNil(ReadinessAdvisor.reason(for: .init(sleepHours: 6.5, energy: 3, soreness: 5)))
        XCTAssertNil(ReadinessAdvisor.reason(for: nil))
    }

    func testCompoundKeepsLastWorkingLoadAndDropsOneSet() throws {
        let previous = PerformedSession(date: .now, sets: [
            .init(weight: 60, reps: 10, rir: 2), .init(weight: 57.5, reps: 10, rir: 2),
            .init(weight: 57.5, reps: 10, rir: 2),
        ])
        let standard = ProgressionEngine.recommend(for: lift, history: [previous])
        XCTAssertEqual(standard.kind, .increaseLoad)
        let advice = try XCTUnwrap(ReadinessAdvisor.adjust(standard, for: lift, after: previous,
                                                          checkIn: shortSleep, isCompound: true))
        XCTAssertEqual(advice.kind, .repeatTarget)
        XCTAssertEqual(advice.sets, 2)
        XCTAssertEqual(advice.weight, 57.5)
        XCTAssertEqual(advice.targetReps, 8)
    }

    func testKeepsFirstWorkoutLoadAndAtLeastOneSet() {
        var single = lift
        single.sets = 1
        let standard = ProgressionEngine.recommend(for: single, history: [])
        let advice = ReadinessAdvisor.adjust(standard, for: single, after: nil, checkIn: lowEnergy, isCompound: true)
        XCTAssertEqual(advice?.sets, 1)
        XCTAssertEqual(advice?.weight, 50)
    }

    func testIsolationCardioAndSkippedCheckInKeepTheirNormalCoaching() {
        let standard = ProgressionEngine.recommend(for: lift, history: [])
        XCTAssertNil(ReadinessAdvisor.adjust(standard, for: lift, after: nil, checkIn: shortSleep, isCompound: false))
        XCTAssertNil(ReadinessAdvisor.adjust(standard, for: lift, after: nil, checkIn: nil, isCompound: true))
        let cardio = Prescription(mode: .cardio, targetDurationSeconds: 600)
        let cardioTarget = ProgressionEngine.recommend(for: cardio, history: [])
        XCTAssertNil(ReadinessAdvisor.adjust(cardioTarget, for: cardio, after: nil, checkIn: shortSleep, isCompound: true))
    }

    func testTimedCompoundRepeatsItsPreviousHoldEvenWhenReadyToProgress() {
        let hold = Prescription(mode: .duration, sets: 2, targetDurationSeconds: 30, durationIncrementSeconds: 5)
        let previous = PerformedSession(date: .now, sets: [.init(durationSeconds: 30), .init(durationSeconds: 30)])
        let standard = ProgressionEngine.recommend(for: hold, history: [previous])
        XCTAssertEqual(standard.durationSeconds, 35)
        let advice = ReadinessAdvisor.adjust(standard, for: hold, after: previous, checkIn: lowEnergy, isCompound: true)
        XCTAssertEqual(advice?.durationSeconds, 30)
        XCTAssertEqual(advice?.sets, 1)
    }

    func testNextSetUsesTheLoadActuallyPerformedAndDoesNotChaseMoreReps() {
        let target = SetCoach.Target(mode: .weightReps, weight: 50, repRange: 8...10, rirRange: 1...3, weightIncrement: 2.5)
        let performed = PerformedSet(weight: 55, reps: 12, rir: 2)
        XCTAssertEqual(SetCoach.suggest(for: target, after: performed)?.weight, 57.5)
        let advice = ReadinessAdvisor.nextSet(for: target, after: performed)
        XCTAssertEqual(advice?.weight, 55)
        XCTAssertEqual(advice?.reps, 8)
    }
}
