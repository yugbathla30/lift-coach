import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class WeeklyTrainingSummaryTests: XCTestCase {
    func testPreviousWeekStartsOnMondayAndGroupsWorkoutsByStartDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        calendar.firstWeekday = Weekday.sunday.rawValue
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 3, day: 10)))
        let interval = WeeklyTrainingSummary.Period.previousWeek.interval(around: monday, calendar: calendar)
        let previousMonday = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: monday))
        XCTAssertEqual(interval.start, previousMonday)
        XCTAssertEqual(interval.end, monday)
        let rolling = WeeklyTrainingSummary.Period.lastSevenDays.interval(around: monday, calendar: calendar)
        XCTAssertEqual(rolling.start, calendar.date(byAdding: .day, value: 1, to: previousMonday))
        XCTAssertEqual(rolling.end, calendar.date(byAdding: .day, value: 1, to: monday))

        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let context = ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
        let template = WorkoutTemplate(name: "Back", category: "Back", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Row", primary: .upperBack, context: context)
        row.prescribedSets = 3
        row.minReps = 8
        row.maxReps = 12
        row.startingWeight = 15
        let cardio = template.addExercise(named: "Cardio", mode: .cardio, context: context)
        cardio.targetDurationSeconds = 600

        let startedAt = monday.addingTimeInterval(-900)
        let session = WorkoutSessionService.start(template, in: context, now: startedAt)
        let rowSets = session.orderedLogs[0].orderedSets
        rowSets[0].isCompleted = true
        rowSets[0].isWarmup = true
        rowSets[1].isCompleted = true
        let cardioSet = session.orderedLogs[1].orderedSets[0]
        cardioSet.durationSeconds = 750
        cardioSet.isCompleted = true
        try WorkoutSessionService.finish(session, in: context, now: monday.addingTimeInterval(900))

        let open = WorkoutSessionService.start(template, in: context, now: previousMonday)
        open.orderedLogs[0].orderedSets[0].isCompleted = true
        let outside = WorkoutSessionService.start(template, in: context, now: monday)
        outside.orderedLogs[0].orderedSets[0].isCompleted = true
        try WorkoutSessionService.finish(outside, in: context, now: monday.addingTimeInterval(1800))

        let summary = WeeklyTrainingSummary(sessions: [open, session, outside], interval: interval, calendar: calendar)
        XCTAssertEqual(summary.days.count, 7)
        XCTAssertEqual(summary.days.first?.date, previousMonday)
        XCTAssertEqual(summary.workoutCount, 1)
        XCTAssertEqual(summary.days.dropLast().map(\.workouts), [0, 0, 0, 0, 0, 0])
        let sunday = try XCTUnwrap(summary.days.last)
        XCTAssertEqual(sunday.date, calendar.startOfDay(for: startedAt))
        XCTAssertEqual(sunday.workingSets, 1)
        XCTAssertEqual(sunday.volume, 120)
        XCTAssertEqual(sunday.cardioSeconds, 750)
        XCTAssertEqual(summary.muscleTotals.map(\.muscle), [.upperBack])
        XCTAssertEqual(summary.muscleTotals.map(\.sets), [1])
    }
}
