import XCTest
@testable import WorkoutTracker

final class DeloadWeekGeneratorTests: XCTestCase {
    private let squat = Prescription(mode: .weightReps, sets: 5, minReps: 6, maxReps: 8, startingWeight: 50,
                                     weightIncrement: 10, targetRIRRange: 1...2)

    func testWeekRoundsUpSetsAndUsesNinetyPercentOfTheWorkingLoad() {
        let last = PerformedSession(date: .now, sets: [.init(weight: 70, reps: 8), .init(weight: 60, reps: 7)])
        let target = DeloadWeekGenerator.prescription(for: squat, after: last, scope: .week)
        XCTAssertEqual(target.sets, 3)
        XCTAssertEqual(target.startingWeight, 54)
        XCTAssertEqual(target.repRange, 6...8)
        XCTAssertEqual(target.targetRIRRange, 3...4)
        XCTAssertEqual(squat.sets, 5)
        XCTAssertEqual(squat.startingWeight, 50)
    }

    func testMicroDeloadKeepsSetCountAndVeryLightLoadsStayPositive() throws {
        var light = squat
        light.startingWeight = 0.5
        let target = DeloadWeekGenerator.prescription(for: light, after: nil, scope: .lift)
        XCTAssertEqual(target.sets, 5)
        XCTAssertEqual(try XCTUnwrap(target.startingWeight), 0.45, accuracy: 0.0001)
        XCTAssertEqual(target.targetRIRRange, 3...4)
    }

    func testBarbellUsesAnAvailableLighterLoadOrTheEmptyBar() {
        let barbell = BarbellLoadRounding(plates: PlateCalculator(platePairs: [20, 2.5]), kilogramsPerUnit: 1)
        let last = PerformedSession(date: .now, sets: [.init(weight: 65, reps: 7)])
        XCTAssertEqual(DeloadWeekGenerator.prescription(for: squat, after: last, scope: .week, barbell: barbell)
            .startingWeight, 60)
        let emptyBar = PerformedSession(date: .now, sets: [.init(weight: 20, reps: 7)])
        XCTAssertEqual(DeloadWeekGenerator.prescription(for: squat, after: emptyBar, scope: .week, barbell: barbell)
            .startingWeight, 20)
    }

    func testBodyweightTimedAndCardioTargetsKeepTheirTrackingMode() {
        let bodyweight = Prescription(mode: .bodyweightReps, sets: 1, minReps: 6, maxReps: 8)
        let lift = ProgressionEngine.recommend(for: bodyweight, history: [], deload: .week)
        XCTAssertEqual(lift.sets, 1)
        XCTAssertEqual(lift.weight, 0)
        XCTAssertEqual(lift.targetReps, 6)

        let hold = Prescription(mode: .duration, sets: 4, targetDurationSeconds: 45)
        let timed = ProgressionEngine.recommend(for: hold, history: [], deload: .week)
        XCTAssertEqual(timed.sets, 2)
        XCTAssertEqual(timed.durationSeconds, 45)
        XCTAssertNil(timed.weight)

        let run = Prescription(mode: .cardio, targetDurationSeconds: 1_200, targetDistance: 4)
        let cardio = ProgressionEngine.recommend(for: run, history: [], deload: .week)
        XCTAssertEqual(cardio.sets, 1)
        XCTAssertEqual(cardio.durationSeconds, 1_200)
        XCTAssertEqual(cardio.distance, 4)
    }

    func testWeekEndsAtTheSameLocalTimeSevenDaysLaterAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 3, day: 4, hour: 8)))
        let end = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 3, day: 11, hour: 8)))
        let week = try XCTUnwrap(DeloadWeekGenerator.week(startingAt: start, calendar: calendar))
        XCTAssertEqual(week.end, end)
        XCTAssertFalse(week.contains(start.addingTimeInterval(-1)))
        XCTAssertTrue(week.contains(start))
        XCTAssertTrue(week.contains(end.addingTimeInterval(-1)))
        XCTAssertFalse(week.contains(end))
    }
}
