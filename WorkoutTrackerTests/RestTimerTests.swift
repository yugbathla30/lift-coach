import XCTest
@testable import WorkoutTracker

final class RestTimerTests: XCTestCase {
    func testDefaultsAndExerciseOverride() {
        XCTAssertEqual(RestExerciseKind.heavyCompound.seconds(overriding: nil), 150)
        XCTAssertEqual(RestExerciseKind.compound.seconds(overriding: nil), 120)
        XCTAssertEqual(RestExerciseKind.isolation.seconds(overriding: nil), 90)
        XCTAssertEqual(RestExerciseKind.heavyCompound.seconds(overriding: 75), 75)
        XCTAssertEqual(RestExerciseKind.compound.seconds(overriding: 0), 0)
    }

    func testExerciseKindInferenceRespectsMovementOverride() {
        XCTAssertEqual(RestExerciseKind.infer(name: "Weighted Squat", mode: .weightReps, compoundOverride: nil),
                       .heavyCompound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Flat Bench Press", mode: .weightReps, compoundOverride: nil),
                       .heavyCompound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Leg Press", mode: .weightReps, compoundOverride: nil),
                       .heavyCompound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Romanian Deadlift", mode: .weightReps, compoundOverride: nil),
                       .heavyCompound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Lat Pulldown", mode: .weightReps, compoundOverride: nil),
                       .compound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Free Squat", mode: .bodyweightReps, compoundOverride: nil),
                       .compound)
        XCTAssertEqual(RestExerciseKind.infer(name: "Straight-Arm Pulldown", mode: .weightReps, compoundOverride: nil),
                       .isolation)
        XCTAssertEqual(RestExerciseKind.infer(name: "Plank", mode: .duration, compoundOverride: nil), .isolation)
        XCTAssertEqual(RestExerciseKind.infer(name: "Leg Press", mode: .weightReps, compoundOverride: false),
                       .isolation)
        XCTAssertEqual(RestExerciseKind.infer(name: "Custom lift", mode: .weightReps, compoundOverride: true),
                       .compound)
    }

    func testRemainingTimeAndAdjustmentsUseDeadlineAcrossElapsedTime() throws {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        let deadline = start.addingTimeInterval(120)
        let period = RestPeriod(sessionID: UUID(), startsAt: start, endsAt: deadline)
        let resume = start.addingTimeInterval(60)
        let data = try JSONEncoder().encode(period)
        let restored = try JSONDecoder().decode(RestPeriod.self, from: data)
        XCTAssertEqual(restored.id, period.id)
        XCTAssertEqual(restored.remaining(at: resume), 60)
        XCTAssertEqual(restored.fractionRemaining(at: resume), 0.5)
        XCTAssertEqual(restored.remaining(at: deadline.addingTimeInterval(15)), 0)

        let extended = try XCTUnwrap(period.adjusted(by: 15, at: resume))
        let shortened = try XCTUnwrap(period.adjusted(by: -15, at: resume))
        XCTAssertEqual(extended.remaining(at: resume), 75)
        XCTAssertEqual(shortened.remaining(at: resume), 45)
        XCTAssertEqual(extended.sessionID, period.sessionID)
        XCTAssertNotEqual(extended.id, period.id)
        XCTAssertNil(period.adjusted(by: -15, at: deadline.addingTimeInterval(-10)))
        XCTAssertNil(period.adjusted(by: 15, at: deadline))
    }
}
