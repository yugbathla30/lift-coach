import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class TrainingAnalyticsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
    }

    private func set(weight: Double? = nil, reps: Int? = nil, duration: Int? = nil, distance: Double? = nil,
                     warmup: Bool = false, completed: Bool = true) -> SetLog {
        let set = SetLog(index: 0)
        set.weight = weight
        set.reps = reps
        set.durationSeconds = duration
        set.distance = distance
        set.isWarmup = warmup
        set.isCompleted = completed
        return set
    }

    @discardableResult
    private func log(_ exercise: TemplateExercise, in template: WorkoutTemplate, on date: Date,
                     sets: [SetLog], context: ModelContext, workout: WorkoutSession? = nil,
                     finished: Bool = true) -> WorkoutSession {
        let session = workout ?? WorkoutSession(template: template)
        if workout == nil {
            session.startedAt = date
            if finished { session.completedAt = date.addingTimeInterval(3600) }
            context.insert(session)
        }
        let exerciseLog = ExerciseLog(templateExercise: exercise, order: session.exerciseLogs.count, date: date)
        context.insert(exerciseLog)
        exerciseLog.session = session
        for (index, set) in sets.enumerated() {
            set.index = index
            context.insert(set)
            set.exerciseLog = exerciseLog
        }
        return session
    }

    func testFullWeekBucketsAndComparisonDatesAtYearBoundary() {
        let now = date(2026, 1, 1, 16)
        for (period, weeks, expectedStart, expectedComparisonStart) in [
            (WeeklyTrainingSummary.Period.lastFourWeeks, 4, date(2025, 12, 1), date(2025, 11, 3)),
            (.lastTwelveWeeks, 12, date(2025, 10, 6), date(2025, 7, 14))
        ] {
            let interval = period.interval(around: now, calendar: calendar)
            let comparison = period.comparison(for: interval, calendar: calendar)
            XCTAssertEqual(interval, DateInterval(start: expectedStart, end: date(2025, 12, 29)))
            XCTAssertEqual(comparison, DateInterval(start: expectedComparisonStart, end: expectedStart))

            let summary = WeeklyTrainingSummary(sessions: [], interval: interval, calendar: calendar)
            let buckets = summary.buckets(for: period)
            XCTAssertEqual(buckets.count, weeks)
            XCTAssertTrue(buckets.allSatisfy { calendar.component(.weekday, from: $0.date) == 2 })
            XCTAssertEqual(buckets.last?.interval, DateInterval(start: date(2025, 12, 22), end: date(2025, 12, 29)))
        }
    }

    func testSameDayBackfillsMissingMeasurementsAndUnassignedMuscles() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Row", primary: .upperBack, context: context)
        let chinUp = template.addExercise(named: "Chin-up", mode: .bodyweightReps, context: context)
        let hold = template.addExercise(named: "Hold", mode: .duration, primary: .abs, context: context)
        let cardio = template.addExercise(named: "Bike", mode: .cardio, context: context)

        let earlier = log(row, in: template, on: date(2026, 1, 1), sets: [set(weight: 40, reps: 6)], context: context)
        let start = date(2026, 1, 8, 23, 45)
        let first = log(row, in: template, on: start, sets: [
            set(weight: 45, reps: 8), set(weight: 60, reps: 8, warmup: true), set(weight: 80, reps: 8, completed: false)
        ], context: context)
        log(chinUp, in: template, on: start, sets: [set(reps: 10)], context: context, workout: first)
        log(hold, in: template, on: start, sets: [set(duration: 30)], context: context, workout: first)
        let second = log(cardio, in: template, on: date(2026, 1, 8, 10), sets: [set(distance: 3)], context: context)
        let missingLoad = log(row, in: template, on: date(2026, 1, 9), sets: [set(reps: 8)], context: context)
        let unfinished = log(row, in: template, on: date(2026, 1, 10), sets: [set(weight: 100, reps: 10)],
                             context: context, finished: false)

        try context.save()
        template.removeExercise(hold, context: context)
        try context.save()
        XCTAssertNil(first.orderedLogs.last?.templateExercise)

        let period = WeeklyTrainingSummary.Period.lastSevenDays
        let interval = period.interval(around: date(2026, 1, 10), calendar: calendar)
        let sessions = [earlier, first, second, missingLoad, unfinished]
        let current = WeeklyTrainingSummary(sessions: sessions, interval: interval, calendar: calendar)
        let prior = WeeklyTrainingSummary(sessions: sessions, interval: period.comparison(for: interval, calendar: calendar),
                                          calendar: calendar)

        XCTAssertEqual(current.trainingDays, 2)
        XCTAssertEqual(current.workoutCount, 3)
        XCTAssertEqual(current.total.workingSets, 4)
        XCTAssertEqual(current.total.volume, 360)
        XCTAssertNil(current.total.cardioSeconds)
        XCTAssertEqual(prior.trainingDays, 1)
        XCTAssertEqual(prior.total.volume, 240)

        let backfillDay = try XCTUnwrap(current.days.first { $0.date == date(2026, 1, 8) })
        XCTAssertEqual(backfillDay.sessions.map(\.id), [second.id, first.id])
        XCTAssertNil(current.days.first { $0.date == date(2026, 1, 9) }?.volume)
        XCTAssertEqual(current.days.last?.volume, 0, "An inactive day has zero volume")
        let unassigned = try XCTUnwrap(current.muscleTotals.first { $0.muscle == nil })
        XCTAssertEqual(unassigned.sets, 2)
        XCTAssertEqual(unassigned.exercises.map(\.name), ["Chin-up", "Hold"])
    }

    func testEditingSameEntryUpdatesMetricsAndRecordHistory() throws {
        let context = try makeContext()
        let day = WorkoutTemplate(name: "Pull", category: "", order: 0)
        let otherDay = WorkoutTemplate(name: "Upper", category: "", order: 1)
        context.insert(day)
        context.insert(otherDay)
        let row = day.addExercise(named: "Row", primary: .upperBack, context: context)
        let otherRow = otherDay.addExercise(named: "Row", primary: .upperBack, context: context)
        let first = log(row, in: day, on: date(2026, 1, 5), sets: [set(weight: 40, reps: 7)], context: context)
        log(otherRow, in: otherDay, on: date(2026, 1, 5), sets: [set(weight: 120, reps: 8)], context: context)
        log(row, in: day, on: date(2026, 1, 6), sets: [set(weight: 40, reps: 9)], context: context)
        log(row, in: day, on: date(2026, 1, 7), sets: [set(reps: 10)], context: context)
        let bestSet = set(weight: 50, reps: 6)
        let latest = log(row, in: day, on: date(2026, 1, 8), sets: [
            bestSet, set(weight: 200, reps: 6, warmup: true), set(weight: 150, reps: 6, completed: false)
        ], context: context)
        try context.save()

        let progress = LiftProgress(exercise: row)
        let loads = progress.points(for: .topLoad, mode: .weightReps)
        XCTAssertEqual(loads.map(\.value), [40, 40, nil, 50])
        XCTAssertEqual(loads.map(\.isRecord), [false, false, false, true])
        XCTAssertEqual(loads.last?.recordSetID, bestSet.id)
        XCTAssertEqual(progress.recordedWeights, [50, 40])
        let reps = progress.points(for: .repsAtWeight, mode: .weightReps, weight: 40)
        XCTAssertEqual(reps.map(\.value), [7, 9, nil, nil])
        XCTAssertTrue(reps[1].isRecord)
        let estimates = progress.points(for: .estimatedMax, mode: .weightReps)
        XCTAssertNil(estimates[2].value)
        XCTAssertEqual(estimates.last?.value ?? 0, 60, accuracy: 0.0001)

        let when = latest.startedAt
        let id = latest.id
        let completedAt = latest.completedAt
        let draft = CompletedWorkoutEdit(session: latest)
        draft[latest.orderedLogs[0]][0].weight = 40
        draft[latest.orderedLogs[0]][0].reps = 10
        try WorkoutSessionService.save(draft, to: latest, in: context)

        let updated = LiftProgress(exercise: row)
        let updatedLoads = updated.points(for: .topLoad, mode: .weightReps)
        XCTAssertEqual(updatedLoads.last?.value, 40)
        XCTAssertEqual(updatedLoads.last?.isRecord, false, "Ties are not records")
        XCTAssertEqual(updated.points(for: .repsAtWeight, mode: .weightReps, weight: 40).last?.isRecord, true)
        XCTAssertEqual(latest.id, id)
        XCTAssertEqual(latest.startedAt, when)
        XCTAssertEqual(latest.completedAt, completedAt)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 5)
        let interval = WeeklyTrainingSummary.Period.lastSevenDays.interval(around: when, calendar: calendar)
        let summary = WeeklyTrainingSummary(sessions: [first, latest], interval: interval, calendar: calendar)
        XCTAssertEqual(summary.total.volume, 680)
    }

    func testModeSpecificMetricsAndRecordBaselinesAtIdenticalTimes() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Core", category: "", order: 0)
        context.insert(template)
        let pushup = template.addExercise(named: "Push-up", mode: .bodyweightReps, context: context)
        let plank = template.addExercise(named: "Plank", mode: .duration, context: context)
        let bike = template.addExercise(named: "Bike", mode: .cardio, context: context)
        let began = date(2026, 1, 1)
        let sameTime = date(2026, 1, 2)
        log(pushup, in: template, on: began, sets: [set(reps: 8)], context: context)
        log(pushup, in: template, on: sameTime, sets: [set(reps: 9)], context: context)
        log(pushup, in: template, on: sameTime, sets: [set(reps: 10)], context: context)
        log(plank, in: template, on: began, sets: [set(duration: 40), set(duration: 35)], context: context)
        log(bike, in: template, on: began, sets: [set(duration: 600)], context: context)
        log(bike, in: template, on: sameTime, sets: [set(duration: 750, distance: 3.5)], context: context)

        let bestReps = LiftProgress(exercise: pushup).points(for: .bestReps, mode: .bodyweightReps)
        XCTAssertEqual(bestReps.map(\.isRecord), [false, true, true])
        XCTAssertEqual(LiftProgress(exercise: plank).points(for: .longestHold, mode: .duration).first?.value, 40)

        let cardio = LiftProgress(exercise: bike)
        XCTAssertEqual(cardio.points(for: .cardioTime, mode: .cardio).map(\.value), [600, 750])
        XCTAssertEqual(cardio.points(for: .cardioTime, mode: .cardio).map(\.isRecord), [false, true])
        XCTAssertEqual(cardio.points(for: .distance, mode: .cardio).map(\.value), [nil, 3.5])
        XCTAssertEqual(cardio.points(for: .distance, mode: .cardio).map(\.isRecord), [false, false])
    }

    func testPersonalRecordsUseRegularTrainingForTheSameMovement() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Row", primary: .upperBack, context: context)
        log(row, in: template, on: date(2026, 1, 1), sets: [set(weight: 50, reps: 6)], context: context)
        let readiness = log(row, in: template, on: date(2026, 1, 2), sets: [set(weight: 100, reps: 6)], context: context)
        readiness.orderedLogs[0].isReadinessAdjusted = true
        let deload = log(row, in: template, on: date(2026, 1, 3), sets: [set(weight: 100, reps: 6)], context: context)
        deload.isDeload = true
        let alternate = log(row, in: template, on: date(2026, 1, 4), sets: [set(weight: 100, reps: 6)], context: context)
        alternate.orderedLogs[0].libraryExerciseID = "substituted-movement"
        let winningSet = set(weight: 55, reps: 6)
        let latest = log(row, in: template, on: date(2026, 1, 5), sets: [winningSet], context: context)
        try context.save()

        let latestLog = latest.orderedLogs[0]
        let records = PersonalRecords.detect(latestLog.recordAttempts,
                                            against: latestLog.recordBaseline(before: latest.startedAt)).records
        XCTAssertEqual(records.map(\.kind), [.estimatedMax, .loadAtReps(6), .volume])

        let progress = LiftProgress(exercise: row)
        XCTAssertEqual(progress.repRecords(for: .weightReps), [6: 55])
        let chart = progress.points(for: .estimatedMax, mode: .weightReps)
        XCTAssertEqual(chart.map(\.isRecord), [false, false, false, false, true])
        XCTAssertEqual(chart.last?.recordSetID, winningSet.id)
    }

    func testRelativeStrengthUsesLatestAvailableKolkataDayAndIgnoresWarmups() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Row", context: context)
        let conversion = PlateSettings.kilogramsPerUnit("lb")
        let load = set(weight: 100 / conversion, reps: 5)
        let weighInDay = try XCTUnwrap(PlanDay.date(for: "2026-01-10", calendar: TrainingWeek.calendar))
        log(row, in: template, on: weighInDay.addingTimeInterval(-1),
            sets: [set(weight: 100 / conversion, reps: 5)], context: context)
        let sameDay = log(row, in: template, on: weighInDay, sets: [load], context: context)
        let later = log(row, in: template, on: weighInDay.addingTimeInterval(3 * 86_400), sets: [
            set(weight: 100 / conversion, reps: 5), set(weight: 500, reps: 5, warmup: true)
        ], context: context)
        let bodyweights = [
            BodyweightEntry(day: "2026-01-15", kilograms: 70),
            BodyweightEntry(day: "2026-01-10", kilograms: 100),
            BodyweightEntry(day: "2026-01-12", kilograms: 80),
        ]

        let points = LiftProgress(exercise: row).relativeStrength(bodyweights: bodyweights, kilogramsPerUnit: conversion)
        XCTAssertEqual(points.map(\.date), [sameDay.startedAt, later.startedAt])
        XCTAssertEqual(try XCTUnwrap(points.first).ratio, 1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(points.last).ratio, 1.25, accuracy: 0.0001)
    }
}
