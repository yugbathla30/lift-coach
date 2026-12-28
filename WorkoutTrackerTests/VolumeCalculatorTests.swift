import XCTest
@testable import WorkoutTracker

final class VolumeCalculatorTests: XCTestCase {
    private typealias Exercise = VolumeCalculator.Exercise
    private typealias Session = VolumeCalculator.Session
    private typealias LoggedSet = VolumeCalculator.LoggedSet

    private let interval = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 7 * 86_400)

    func testFractionalSetsBySessionAndWeekDeduplicateMuscleTags() {
        let push = session([
            Exercise(primaryMuscle: .chest, secondaryMuscles: [.triceps, .triceps, .frontDelts, .chest],
                     sets: Array(repeating: LoggedSet(), count: 3)),
            Exercise(primaryMuscle: .triceps, secondaryMuscles: [.chest], sets: [LoggedSet()]),
        ])
        let other = session([Exercise(primaryMuscle: nil, secondaryMuscles: [.triceps], sets: [LoggedSet()])])

        let week = VolumeCalculator.summarize(sessions: [push, other], in: interval)

        XCTAssertEqual(week.sessions.map(\.id), [push.id, other.id])
        XCTAssertEqual(week.sessions[0].setsByMuscle, [.chest: 3.5, .triceps: 2.5, .frontDelts: 1.5])
        XCTAssertEqual(week.sessions[1].setsByMuscle, [.triceps: 0.5])
        XCTAssertEqual(week.setsByMuscle, [.chest: 3.5, .triceps: 3, .frontDelts: 1.5])
    }

    func testOnlyCompletedHardWorkingSetsCountTowardVolumeAndStretchCoverage() {
        let workout = session([
            Exercise(primaryMuscle: .biceps, secondaryMuscles: [.forearms], isStretchBiased: true, sets: [
                LoggedSet(type: .warmup, rir: 0),
                LoggedSet(isCompleted: false, rir: 1),
                LoggedSet(isSkipped: true),
                LoggedSet(rir: 5),
                LoggedSet(rir: 4),
                LoggedSet(),
                LoggedSet(type: .drop, rir: 1),
                LoggedSet(type: .lengthenedPartial, rir: 2),
            ]),
            Exercise(primaryMuscle: .quads, isStretchBiased: true, sets: [LoggedSet(type: .warmup)]),
            Exercise(primaryMuscle: .chest, isStretchBiased: true, sets: [LoggedSet(rir: 5)]),
            Exercise(primaryMuscle: .triceps, isStretchBiased: true, isSkipped: true, sets: [LoggedSet()]),
            Exercise(primaryMuscle: .calves, trackingMode: .cardio, sets: [LoggedSet()]),
            Exercise(primaryMuscle: .abs, trackingMode: .duration, sets: [LoggedSet()]),
        ])
        let open = session([Exercise(primaryMuscle: .lats, isStretchBiased: true, sets: [LoggedSet()])], completed: false)

        let week = VolumeCalculator.summarize(sessions: [workout, open], in: interval)

        XCTAssertEqual(week.sessions.map(\.id), [workout.id])
        XCTAssertEqual(week.setsByMuscle, [.biceps: 4, .forearms: 2, .abs: 1])
        XCTAssertEqual(week.stretchBiasedMuscles, [.biceps, .forearms])
        XCTAssertTrue(week.musclesWithoutStretchWork.isSuperset(of: [.quads, .chest, .triceps, .abs]))
        XCTAssertFalse(week.musclesWithoutStretchWork.contains(.biceps))
    }

    func testTargetBandIsInclusiveAndSessionLimitIsStrict() {
        let eleven = Exercise(primaryMuscle: .chest, secondaryMuscles: [.biceps],
                              sets: Array(repeating: LoggedSet(), count: 11))
        let nine = Exercise(primaryMuscle: .chest, secondaryMuscles: [.biceps],
                            sets: Array(repeating: LoggedSet(), count: 9))
        let atLimit = VolumeCalculator.summarize(sessions: [session([eleven]), session([nine])], in: interval)

        XCTAssertEqual(atLimit.sets(for: .chest), 20)
        XCTAssertEqual(atLimit.sets(for: .biceps), 10)
        XCTAssertEqual(atLimit.targetStatus(for: .chest), .within)
        XCTAssertEqual(atLimit.targetStatus(for: .biceps), .within)
        XCTAssertEqual(atLimit.targetStatus(for: .abs), .below)
        XCTAssertTrue(atLimit.sessions.allSatisfy { $0.aboveSessionLimit.isEmpty })

        let extra = Exercise(primaryMuscle: .triceps, secondaryMuscles: [.chest], sets: [LoggedSet()])
        let overLimit = VolumeCalculator.summarize(sessions: [session([eleven, extra]), session([nine])], in: interval)

        XCTAssertEqual(overLimit.sessions[0].aboveSessionLimit, [.chest: 11.5])
        XCTAssertTrue(overLimit.sessions[1].aboveSessionLimit.isEmpty)
        XCTAssertEqual(overLimit.sets(for: .chest), 20.5)
        XCTAssertEqual(overLimit.targetStatus(for: .chest), .above)
        XCTAssertEqual(overLimit.targetStatus(for: .chest, target: 20...21), .within)
        XCTAssertEqual(overLimit.targetStatus(for: .triceps, target: 1...3), .within)
    }

    func testKolkataWeeksStartAtMondayMidnightAndUseHalfOpenIntervals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        calendar.firstWeekday = Weekday.sunday.rawValue
        let iso = ISO8601DateFormatter()
        let lastMonday = try XCTUnwrap(iso.date(from: "2026-11-29T18:30:00Z"))
        let thisMonday = try XCTUnwrap(iso.date(from: "2026-12-06T18:30:00Z"))
        let nextMonday = try XCTUnwrap(iso.date(from: "2026-12-13T18:30:00Z"))
        let weeks = VolumeCalculator.Weeks(containing: thisMonday, calendar: calendar)
        XCTAssertEqual(weeks.lastWeek, DateInterval(start: lastMonday, end: thisMonday))
        XCTAssertEqual(weeks.thisWeek, DateInterval(start: thisMonday, end: nextMonday))

        let exercises = [Exercise(primaryMuscle: .quads, sets: [LoggedSet()])]
        let tooEarly = session(exercises, date: lastMonday.addingTimeInterval(-1))
        let previousStart = session(exercises, date: lastMonday)
        let previousEnd = session(exercises, date: thisMonday.addingTimeInterval(-1))
        let currentStart = session(exercises, date: thisMonday)
        let currentEnd = session(exercises, date: nextMonday.addingTimeInterval(-1))
        let tooLate = session(exercises, date: nextMonday)
        let sessions = [tooEarly, previousStart, previousEnd, currentStart, currentEnd, tooLate]

        let last = VolumeCalculator.summarize(sessions: sessions, in: weeks.lastWeek)
        let current = VolumeCalculator.summarize(sessions: sessions, in: weeks.thisWeek)
        XCTAssertEqual(last.sessions.map(\.id), [previousStart.id, previousEnd.id])
        XCTAssertEqual(current.sessions.map(\.id), [currentStart.id, currentEnd.id])
        XCTAssertEqual(last.sets(for: .quads), 2)
        XCTAssertEqual(current.sets(for: .quads), 2)
    }

    private func session(_ exercises: [Exercise], date: Date = Date(timeIntervalSince1970: 1),
                         completed: Bool = true) -> Session {
        Session(id: UUID(), startedAt: date, isCompleted: completed, exercises: exercises)
    }
}
