import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class CalendarPlanningTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
    }

    func testSavedDatesOverrideWeekdaysAndRotationWithoutAdvancingIt() throws {
        let context = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: context)
        let days = program.orderedTemplates
        program.scheduleMode = .weekdays
        days[1].weekdays = [.wednesday]
        let wednesday = date(9)
        let thursday = date(10)

        func suggest(_ date: Date, plan: PlannedWorkout? = nil) -> SplitScheduler.Suggestion? {
            SplitScheduler.suggestion(for: program, on: date, plan: plan, after: nil, calendar: calendar)
        }
        XCTAssertEqual(suggest(wednesday)?.source, .weekday)
        XCTAssertEqual(suggest(wednesday)?.template.id, days[1].id)
        XCTAssertEqual(suggest(thursday)?.template.id, days[0].id)

        let plan = try CalendarPlanning.schedule(days[3], on: wednesday, in: context, calendar: calendar)
        XCTAssertEqual(suggest(wednesday, plan: plan)?.source, .plan)
        XCTAssertEqual(suggest(wednesday, plan: plan)?.template.id, days[3].id)
        XCTAssertEqual(suggest(thursday, plan: plan)?.source, .rotation)
        XCTAssertEqual(suggest(thursday, plan: plan)?.template.id, days[0].id)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
    }

    func testMoveConflictKeepsOriginalAndDatesAreScopedToProgram() throws {
        let context = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: context)
        let other = DefaultPlanSeeder.insertDefaultProgram(into: context, makeActive: false)
        let templates = program.orderedTemplates
        let plan = try CalendarPlanning.schedule(templates[0], on: date(9), in: context, calendar: calendar)
        _ = try CalendarPlanning.schedule(templates[1], on: date(10), in: context, calendar: calendar)
        _ = try CalendarPlanning.schedule(other.orderedTemplates[0], on: date(11), in: context, calendar: calendar)
        XCTAssertThrowsError(try CalendarPlanning.schedule(templates[2], on: date(10), in: context, calendar: calendar))
        XCTAssertThrowsError(try CalendarPlanning.move(plan, to: date(10), in: context, calendar: calendar)) {
            XCTAssertEqual($0 as? CalendarPlanning.PlanningError, .occupied)
        }
        XCTAssertEqual(plan.day, "2026-12-09")

        try CalendarPlanning.move(plan, to: date(11), in: context, calendar: calendar)
        XCTAssertEqual(plan.day, "2026-12-11")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 3)
        try CalendarPlanning.remove(plan, in: context, calendar: calendar)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 2)
        try CalendarPlanning.deleteTemplates([templates[1]], from: program, in: context)
        let remaining = try context.fetch(FetchDescriptor<PlannedWorkout>())
        XCTAssertEqual(remaining.map(\.programID), [other.id])
    }

    func testOnlyMatchingCompletedWorkoutOnItsStartDateCompletesAPlan() throws {
        let context = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: context)
        let days = program.orderedTemplates
        let plan = try CalendarPlanning.schedule(days[2], on: date(9), in: context, calendar: calendar)
        let differentWorkout = WorkoutSessionService.start(days[1], in: context, now: date(9, hour: 8))
        try WorkoutSessionService.finish(differentWorkout, in: context, now: date(9, hour: 9))
        let wrongDate = WorkoutSessionService.start(days[2], in: context, now: date(8, hour: 8))
        try WorkoutSessionService.finish(wrongDate, in: context, now: date(8, hour: 9))
        let matching = WorkoutSessionService.start(days[2], in: context, now: date(9, hour: 23))
        let sessions = [differentWorkout, wrongDate, matching]
        XCTAssertNil(plan.completedSession(in: sessions, calendar: calendar))

        let log = matching.orderedLogs[0]
        WorkoutSessionService.addSet(to: log, in: context)
        log.orderedSets[0].isCompleted = true
        try WorkoutSessionService.finish(matching, in: context, now: date(10, hour: 1))
        XCTAssertEqual(plan.completedSession(in: sessions, calendar: calendar)?.id, matching.id)
        XCTAssertEqual(matching.completedAt, date(10, hour: 1))
        XCTAssertThrowsError(try CalendarPlanning.move(plan, to: date(11), in: context, calendar: calendar)) {
            XCTAssertEqual($0 as? CalendarPlanning.PlanningError, .completed)
        }
        XCTAssertThrowsError(try CalendarPlanning.remove(plan, in: context, calendar: calendar))

        var edit = CompletedWorkoutEdit(session: matching)
        edit.notes = "Edited from the calendar"
        try WorkoutSessionService.save(edit, to: matching, in: context)
        XCTAssertEqual(plan.completedSession(in: sessions, calendar: calendar)?.notes, edit.notes)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 3)
    }

    func testCivilDateValidationAndTimeZoneIndependence() throws {
        XCTAssertTrue(PlanDay.isValid("2024-02-29"))
        for invalid in ["2025-02-29", "2026-13-01", "2026-12-00", "2026-1-04", "2026-12-09T00:00:00Z"] {
            XCTAssertFalse(PlanDay.isValid(invalid), invalid)
        }
        let key = PlanDay.key(for: date(9), calendar: calendar)
        var anotherZone = calendar
        anotherZone.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let local = try XCTUnwrap(PlanDay.date(for: key, calendar: anotherZone))
        XCTAssertNotEqual(local, date(9))
        XCTAssertEqual(PlanDay.key(for: local, calendar: anotherZone), key)
    }
}
