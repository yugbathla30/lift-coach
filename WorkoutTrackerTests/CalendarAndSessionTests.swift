import XCTest
import SwiftData
@testable import WorkoutTracker

@MainActor
final class CalendarAndSessionTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
    }

    func testMonthGridIsMondayFirst() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let dec = cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let grid = CalendarMath.gridDays(for: dec, calendar: cal)
        XCTAssertNil(grid[0], "1 Dec 2026 is a Tuesday, so Monday is blank")
        XCTAssertNotNil(grid[1])
        XCTAssertEqual(grid.compactMap { $0 }.count, 31)
    }

    func testBackfilledWorkoutStaysOnItsDateAndFeedsProgression() throws {
        let ctx = try makeContext()
        try DefaultPlanSeeder.seedIfNeeded(in: ctx)
        let day1 = try XCTUnwrap(try ctx.fetch(FetchDescriptor<WorkoutTemplate>()).first { $0.order == 0 })
        let lat = day1.orderedExercises[0]
        lat.prescribedSets = 3; lat.minReps = 8; lat.maxReps = 12
        lat.startingWeight = 15; lat.weightIncrement = 2.5

        let tenDaysAgo = Date().addingTimeInterval(-10 * 86_400)
        let session = WorkoutSessionService.start(day1, in: ctx, now: tenDaysAgo)
        let log = session.orderedLogs[0]
        XCTAssertEqual(log.coachNote.isEmpty, false, "Targets are cached on the log at start")
        for set in log.sets { set.reps = 12; set.isCompleted = true }
        try WorkoutSessionService.finish(session, in: ctx)

        XCTAssertEqual(session.completedAt, tenDaysAgo.addingTimeInterval(3600))
        XCTAssertNil(lat.snapshot(before: tenDaysAgo).previous, "Nothing before that date")
        let now = lat.snapshot(before: nil)
        XCTAssertEqual(now.previous?.completedSets, 3)
        XCTAssertEqual(now.recommendation.kind, .increaseLoad)
        XCTAssertEqual(now.recommendation.weight, 17.5)
    }

    func testFinishDropsUntickedSets() throws {
        let ctx = try makeContext()
        try DefaultPlanSeeder.seedIfNeeded(in: ctx)
        let day1 = try XCTUnwrap(try ctx.fetch(FetchDescriptor<WorkoutTemplate>()).first { $0.order == 0 })
        let row = day1.orderedExercises[1]
        row.prescribedSets = 3; row.minReps = 8; row.maxReps = 12; row.startingWeight = 10

        let session = WorkoutSessionService.start(day1, in: ctx)
        let log = session.orderedLogs[1]
        log.orderedSets[0].isCompleted = true
        try WorkoutSessionService.finish(session, in: ctx)

        XCTAssertEqual(log.sets.count, 1)
        XCTAssertFalse(log.skipped)
        XCTAssertTrue(session.orderedLogs[0].skipped, "Unconfigured exercises stay skipped")
    }

    func testNextWorkoutCachesTheRIRReasonAndNewLoad() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Push", category: "", order: 0)
        context.insert(template)
        let chest = template.addExercise(named: "Machine Chest Press", context: context)
        chest.prescribedSets = 3
        chest.minReps = 8
        chest.maxReps = 10
        chest.startingWeight = 60
        chest.weightIncrement = 2.5
        XCTAssertEqual(chest.targetRIRRange, 1...3)
        XCTAssertFalse(chest.usesBarbell)
        chest.minRIR = 2
        chest.maxRIR = 3

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let previous = WorkoutSessionService.start(template, in: context, now: date)
        for set in previous.orderedLogs[0].sets {
            set.reps = 10
            set.rir = 2
            set.isCompleted = true
        }
        try WorkoutSessionService.finish(previous, in: context, now: date.addingTimeInterval(1800))

        let next = WorkoutSessionService.start(template, in: context, now: date.addingTimeInterval(86_400))
        let log = try XCTUnwrap(next.orderedLogs.first)
        let first = try XCTUnwrap(log.orderedSets.first)
        XCTAssertEqual(first.weight, 62.5)
        XCTAssertEqual(first.reps, 8)
        XCTAssertNil(first.rir)
        XCTAssertEqual(log.targetRIRRange(for: first), 2...3)
        XCTAssertTrue(log.coachNote.hasSuffix("10/10/10 @ RIR 2 last time"))
    }

    func testLiveSuggestionAcceptsAndPreservesAnOverrideInTheSameExercise() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Superset", category: "", order: 0)
        context.insert(template)
        let curl = template.addExercise(named: "Dumbbell Curl", context: context)
        let press = template.addExercise(named: "Barbell Press", context: context)
        for exercise in [curl, press] {
            exercise.prescribedSets = 3
            exercise.minReps = 8
            exercise.maxReps = 10
            exercise.startingWeight = 10
            exercise.weightIncrement = 2
        }
        template.toggleSupersetLink(after: curl)
        XCTAssertEqual(curl.targetRIRRange, 0...2)
        XCTAssertFalse(curl.usesBarbell)
        XCTAssertTrue(press.usesBarbell)

        let session = WorkoutSessionService.start(template, in: context)
        let curlLog = session.orderedLogs[0]
        let pressLog = session.orderedLogs[1]
        let sets = curlLog.orderedSets
        let warmup = SetLog(index: -1)
        warmup.setType = .warmup
        warmup.weight = 8
        warmup.reps = 15
        warmup.isCompleted = true
        context.insert(warmup)
        warmup.exerciseLog = curlLog
        let plates = PlateCalculator()

        XCTAssertNil(WorkoutSessionService.nextSetSuggestion(for: sets[0], in: curlLog, using: plates, kilogramsPerUnit: 1))
        sets[0].reps = 11
        sets[0].isCompleted = true
        XCTAssertNil(WorkoutSessionService.nextSetSuggestion(for: pressLog.orderedSets[0], in: pressLog,
                                                            using: plates, kilogramsPerUnit: 1))
        let advice = try XCTUnwrap(WorkoutSessionService.nextSetSuggestion(for: sets[1], in: curlLog, using: plates,
                                                                          kilogramsPerUnit: 1))
        let nextTarget = PendingSetTarget(set: sets[1], suggestion: advice)
        XCTAssertEqual(nextTarget.weight, 12)
        XCTAssertEqual(nextTarget.reps, 8)
        XCTAssertEqual(sets[1].weight, 10, "The suggestion is committed when the set is logged")
        nextTarget.acceptSuggestion()
        sets[1].isCompleted = true
        XCTAssertEqual(sets[1].weight, 12)
        XCTAssertEqual(sets[1].reps, 8)
        XCTAssertNil(sets[1].rir)

        let third = try XCTUnwrap(WorkoutSessionService.nextSetSuggestion(for: sets[2], in: curlLog, using: plates,
                                                                          kilogramsPerUnit: 1))
        let overridden = PendingSetTarget(set: sets[2], suggestion: third)
        overridden.reps = 9
        XCTAssertEqual(sets[2].weight, 12, "Overriding only reps keeps the suggested load")
        XCTAssertEqual(sets[2].reps, 9)
        XCTAssertNil(WorkoutSessionService.nextSetSuggestion(for: sets[2], in: curlLog, using: plates, kilogramsPerUnit: 1))
    }

    func testMicroDeloadAffectsOneLiftAndQueueSurvivesDiscard() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Cable Row", context: context)
        row.prescribedSets = 2
        row.minReps = 8
        row.maxReps = 10
        row.startingWeight = 20
        row.weightIncrement = 2
        let curl = template.duplicate(row, context: context)
        curl.name = "Cable Curl"

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let regular = WorkoutSessionService.start(template, in: context, now: date)
        regular.orderedLogs[0].sets.forEach { $0.isCompleted = true }
        try WorkoutSessionService.finish(regular, in: context, now: date.addingTimeInterval(1800))
        let request = date.addingTimeInterval(86_400)
        try DeloadService.setMicroDeloadQueued(true, for: row, at: request, in: context)
        let abandoned = WorkoutSessionService.start(template, in: context, now: request)
        XCTAssertEqual(abandoned.orderedLogs[0].isDeload, true)
        XCTAssertFalse(DeloadService.hasAvailableMicroDeload(for: row, on: request))
        try WorkoutSessionService.discard(abandoned, in: context)
        XCTAssertEqual(row.microDeloadRequestedAt, request)

        let nextDate = date.addingTimeInterval(7 * 86_400)
        let deload = WorkoutSessionService.start(template, in: context, now: nextDate)
        let log = deload.orderedLogs[0]
        let sets = log.orderedSets
        XCTAssertNil(deload.isDeload)
        XCTAssertEqual(log.isDeload, true)
        XCTAssertNil(deload.orderedLogs[1].isDeload)
        XCTAssertEqual(deload.orderedLogs[1].sets.first?.weight, 20)
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets[0].weight, 18)
        XCTAssertEqual(log.targetRIRRange(for: sets[0]), 3...4)
        sets[0].reps = 11
        sets[0].rir = 4
        sets[0].isCompleted = true
        let advice = WorkoutSessionService.nextSetSuggestion(for: sets[1], in: log, using: PlateCalculator(), kilogramsPerUnit: 1)
        XCTAssertEqual(advice?.weight, 18)
        XCTAssertEqual(advice?.reps, 8)
        try WorkoutSessionService.finish(deload, in: context, now: nextDate.addingTimeInterval(1800))
        XCTAssertNil(row.microDeloadRequestedAt)

        let resumed = WorkoutSessionService.start(template, in: context, now: nextDate.addingTimeInterval(86_400))
        XCTAssertNil(resumed.orderedLogs[0].isDeload)
        XCTAssertEqual(resumed.orderedLogs[0].sets.first?.weight, 20)
        XCTAssertEqual(resumed.orderedLogs[0].sets.first?.reps, 9)
    }

    func testProgramDeloadOverlaysTheSplitAndPreservesRegularHistory() throws {
        let context = try makeContext()
        let program = WorkoutProgram(name: "Strength", isActive: true)
        let template = WorkoutTemplate(name: "Push", category: "", order: 0)
        context.insert(program)
        context.insert(template)
        template.program = program
        let press = template.addExercise(named: "Dumbbell Press", context: context)
        press.isCompoundOverride = true
        press.prescribedSets = 3
        press.minReps = 8
        press.maxReps = 10
        press.startingWeight = 40
        let hold = template.addExercise(named: "Plank", mode: .duration, context: context)
        hold.prescribedSets = 3
        hold.targetDurationSeconds = 45

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = try XCTUnwrap(PlanDay.date(for: "2026-12-07", calendar: calendar))
        let previous = start.addingTimeInterval(-7 * 86_400)
        let regular = WorkoutSessionService.start(template, in: context, now: previous, calendar: calendar)
        for set in regular.orderedLogs[0].sets {
            set.weight = 50
            set.isCompleted = true
        }
        try WorkoutSessionService.finish(regular, in: context, now: previous.addingTimeInterval(1800))
        program.weeklySetTargets = [PlanDay.key(for: start, calendar: calendar): [press.id.uuidString: 5]]
        try DeloadService.setWeekActive(true, for: program, at: start, calendar: calendar, in: context)

        let checkIn = ReadinessCheckIn(sleepHours: 5, energy: 1, soreness: 4)
        let deload = WorkoutSessionService.start(template, in: context, now: start, readiness: checkIn, calendar: calendar)
        let log = deload.orderedLogs[0]
        XCTAssertEqual(deload.isDeload, true)
        XCTAssertEqual(deload.orderedLogs.map(\.exerciseNameSnapshot), ["Dumbbell Press", "Plank"])
        XCTAssertEqual(deload.orderedLogs.map { $0.sets.count }, [3, 2])
        XCTAssertEqual(log.orderedSets.map(\.weight), [45, 45, 45])
        XCTAssertEqual(log.isReadinessAdjusted, false)
        let first = try XCTUnwrap(log.orderedSets.first)
        XCTAssertEqual(log.targetRIRRange(for: first), 3...4)
        XCTAssertNil(first.rir)
        first.isCompleted = true
        try WorkoutSessionService.finish(deload, in: context, now: start.addingTimeInterval(1800))
        XCTAssertEqual(log.performedSession?.isDeload, true)

        let end = start.addingTimeInterval(3 * 86_400)
        try DeloadService.setWeekActive(false, for: program, at: end, calendar: calendar, in: context)
        let backfilled = WorkoutSessionService.start(template, in: context, now: start.addingTimeInterval(86_400),
                                                     calendar: calendar)
        XCTAssertEqual(backfilled.isDeload, true)
        XCTAssertEqual(backfilled.orderedLogs[0].sets.first?.weight, 45, "The earlier deload does not compound the reduction")
        try WorkoutSessionService.discard(backfilled, in: context)

        let resumed = WorkoutSessionService.start(template, in: context, now: end, calendar: calendar)
        XCTAssertNil(resumed.isDeload)
        XCTAssertEqual(resumed.orderedLogs[0].sets.count, 5)
        XCTAssertEqual(resumed.orderedLogs[0].sets.first?.weight, 50)
        XCTAssertEqual(press.liftPerformances(before: end).map(\.date), [previous])
        XCTAssertEqual(press.progress.sessions.count, 2, "Deload workouts are still visible in history")
    }

    func testAdjacentLinksMergeAndSplitAndReorderingClearsSingletons() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Circuit", category: "", order: 0)
        context.insert(template)
        let exercises = ["A", "B", "C", "D", "E"].map { template.addExercise(named: $0, context: context) }
        let a = exercises[0], b = exercises[1], c = exercises[2], d = exercises[3], e = exercises[4]

        template.toggleSupersetLink(after: a)
        template.toggleSupersetLink(after: c)
        template.toggleSupersetLink(after: b)
        let firstGroup = try XCTUnwrap(a.supersetGroup)
        XCTAssertEqual(exercises.map(\.supersetGroup), [firstGroup, firstGroup, firstGroup, firstGroup, nil])

        template.toggleSupersetLink(after: b)
        let secondGroup = try XCTUnwrap(c.supersetGroup)
        XCTAssertNotEqual(firstGroup, secondGroup)
        XCTAssertEqual(exercises.map(\.supersetGroup), [firstGroup, firstGroup, secondGroup, secondGroup, nil])

        template.moveExercises(from: IndexSet(integer: 4), to: 1)
        XCTAssertEqual(template.orderedExercises.map(\.id), [a.id, e.id, b.id, c.id, d.id])
        XCTAssertNil(a.supersetGroup)
        XCTAssertNil(b.supersetGroup)

        c.setupNote = "seat 4"
        let copy = template.duplicate(c, context: context)
        XCTAssertEqual(template.orderedExercises.map(\.id), [a.id, e.id, b.id, c.id, copy.id, d.id])
        XCTAssertEqual(copy.supersetGroup, secondGroup)
        XCTAssertEqual(copy.setupNote, "seat 4")
        template.removeExercise(c, context: context)
        template.removeExercise(copy, context: context)
        XCTAssertNil(d.supersetGroup)
    }

    func testContinueCompletedWorkoutKeepsItsDateAndUpdatesTheSameSession() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Back", category: "Back", order: 0)
        context.insert(template)
        let pulldown = template.addExercise(named: "Pulldown", context: context)
        let row = template.addExercise(named: "Row", context: context)
        for exercise in [pulldown, row] {
            exercise.prescribedSets = 2
            exercise.minReps = 8
            exercise.maxReps = 12
            exercise.startingWeight = 15
        }
        let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let completedAt = startedAt.addingTimeInterval(1200)
        let session = WorkoutSessionService.start(template, in: context, now: startedAt)
        let originalID = session.id
        let firstLog = session.orderedLogs[0]
        let remainingLog = session.orderedLogs[1]
        let firstSet = firstLog.orderedSets[0]
        firstSet.isCompleted = true
        firstSet.rir = 2
        try WorkoutSessionService.finish(session, in: context, now: completedAt)
        XCTAssertTrue(remainingLog.skipped)

        var edit = CompletedWorkoutEdit(session: session)
        edit[firstLog][0].reps = 11
        edit[remainingLog] = WorkoutSessionService.suggestedSets(for: remainingLog)
        XCTAssertEqual(edit[remainingLog].map(\.weight), [15, 15])
        edit[remainingLog][0].isCompleted = true
        edit[remainingLog][0].setType = .lengthenedPartial
        edit.notes = "Finished rows after a break."
        try WorkoutSessionService.save(edit, to: session, in: context)

        let savedContext = ModelContext(context.container)
        let workouts = try savedContext.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(workouts.count, 1)
        let updated = try XCTUnwrap(workouts.first)
        XCTAssertEqual(updated.id, originalID)
        XCTAssertEqual(updated.startedAt, startedAt)
        XCTAssertEqual(updated.completedAt, completedAt)
        XCTAssertEqual(updated.notes, edit.notes)
        XCTAssertEqual(updated.orderedLogs[0].orderedSets.map(\.id), [firstSet.id])
        XCTAssertEqual(updated.orderedLogs[0].orderedSets.first?.reps, 11)
        XCTAssertEqual(updated.orderedLogs[0].orderedSets.first?.rir, 2)
        XCTAssertFalse(updated.orderedLogs[1].skipped)
        XCTAssertEqual(updated.orderedLogs[1].orderedSets.count, 1)
        XCTAssertEqual(updated.orderedLogs[1].orderedSets.first?.setType, .lengthenedPartial)
        XCTAssertEqual(row.snapshot(before: nil).previous?.reps, [8])
    }

    func testCompletedWorkoutEditsAreStagedAndCanRemoveASavedSet() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Core", category: "Core", order: 0)
        context.insert(template)
        let exercise = template.addExercise(named: "Plank", mode: .duration, context: context)
        exercise.prescribedSets = 2
        exercise.targetDurationSeconds = 45
        let session = WorkoutSessionService.start(template, in: context)
        let log = session.orderedLogs[0]
        log.sets.forEach { $0.isCompleted = true }
        try WorkoutSessionService.finish(session, in: context)

        var edit = CompletedWorkoutEdit(session: session)
        edit[log][0].durationSeconds = 60
        edit[log][1].isCompleted = false
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(log.orderedSets.map(\.durationSeconds), [45, 45])
        XCTAssertTrue(log.orderedSets.allSatisfy(\.isCompleted))

        edit[log][0].isCompleted = false
        XCTAssertThrowsError(try WorkoutSessionService.save(edit, to: session, in: context))
        XCTAssertEqual(log.orderedSets.count, 2)

        edit[log][0].isCompleted = true
        edit[log][0].isWarmup = true
        edit[log].removeLast()
        try WorkoutSessionService.save(edit, to: session, in: context)
        XCTAssertEqual(log.orderedSets.map(\.durationSeconds), [60])
        XCTAssertTrue(log.completedWorkingSets.isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetLog>()), 1)
    }

    func testWarmupsAreInsertedBeforeWorkingSetsOncePerMuscle() throws {
        let context = try makeContext()
        let template = WorkoutTemplate(name: "Push", category: "Chest", order: 0)
        context.insert(template)
        for name in ["Flat Bench Press", "Incline Bench Press", "Pec Deck Fly"] {
            let exercise = template.addExercise(named: name, primary: .chest, context: context)
            exercise.prescribedSets = 2
            exercise.minReps = 8
            exercise.maxReps = 12
            exercise.startingWeight = 100
        }
        let session = WorkoutSessionService.start(template, in: context)
        let bench = session.orderedLogs[0]
        let incline = session.orderedLogs[1]
        let fly = session.orderedLogs[2]
        let workingIDs = bench.orderedSets.map(\.id)
        let plates = PlateCalculator()

        XCTAssertTrue(WorkoutSessionService.canAddWarmups(to: bench, barWeight: 20))
        XCTAssertFalse(WorkoutSessionService.canAddWarmups(to: fly, barWeight: 20))
        WorkoutSessionService.addWarmups(to: bench, using: plates, kilogramsPerUnit: 1, in: context)
        WorkoutSessionService.addWarmups(to: bench, using: plates, kilogramsPerUnit: 1, in: context)
        let sets = bench.orderedSets
        XCTAssertFalse(WorkoutSessionService.canAddWarmups(to: incline, barWeight: 20))
        XCTAssertEqual(sets.map(\.index), Array(-4..<2))
        XCTAssertEqual(sets.map(\.number), [1, 2, 3, 4, 1, 2])
        XCTAssertEqual(sets.prefix(4).map(\.setType), Array(repeating: .warmup, count: 4))
        XCTAssertEqual(sets.suffix(2).map(\.id), workingIDs)

        sets[0].isCompleted = true
        XCTAssertFalse(WorkoutSessionService.canAddWarmups(to: incline, barWeight: 20))
        sets[4].isSkipped = true
        XCTAssertFalse(sets[4].isPending)
        sets[5].isCompleted = true
        try WorkoutSessionService.finish(session, in: context)
        XCTAssertEqual(bench.orderedSets.map(\.id), [sets[0].id, workingIDs[1]])
        XCTAssertEqual(bench.completedWorkingSets.map(\.id), [workingIDs[1]])
        XCTAssertEqual(session.totalVolume, 800)
    }
}

@MainActor
final class PlanPresetTests: XCTestCase {
    func testPresetConfiguresEveryDayOnceAndKeepsLaterEdits() throws {
        let ctx = ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        try DefaultPlanSeeder.seedIfNeeded(in: ctx)
        let defaults = UserDefaults(suiteName: "PlanPresetTests-\(UUID())")!

        XCTAssertEqual(try PlanPreset.applyIfNeeded(in: ctx, defaults: defaults), 31)
        let templates = try ctx.fetch(FetchDescriptor<WorkoutTemplate>())
        XCTAssertTrue(templates.allSatisfy(\.isReadyToLog), "Every day can be started")

        let legs = try XCTUnwrap(templates.first { $0.order == 1 })
        let squat = try XCTUnwrap(legs.orderedExercises.first { $0.name == "Weighted Squat" })
        XCTAssertEqual(squat.startingWeight, 20)
        squat.startingWeight = 40                        // user edit

        XCTAssertEqual(try PlanPreset.applyIfNeeded(in: ctx, defaults: defaults), 0, "Applied only once")
        XCTAssertEqual(squat.startingWeight, 40)
    }
}

@MainActor
final class DeleteCompletedWorkoutTests: XCTestCase {
    func testDeletingAFinishedWorkoutRemovesItsHistory() throws {
        let ctx = ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        try DefaultPlanSeeder.seedIfNeeded(in: ctx)
        let day1 = try XCTUnwrap(try ctx.fetch(FetchDescriptor<WorkoutTemplate>()).first { $0.order == 0 })
        let row = day1.orderedExercises[1]
        row.prescribedSets = 3; row.minReps = 8; row.maxReps = 12; row.startingWeight = 10

        let session = WorkoutSessionService.start(day1, in: ctx)
        session.orderedLogs[1].orderedSets.forEach { $0.isCompleted = true }
        try WorkoutSessionService.finish(session, in: ctx)
        XCTAssertNotNil(row.snapshot(before: nil).previous)

        try WorkoutSessionService.discard(session, in: ctx)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ExerciseLog>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<SetLog>()), 0)
        XCTAssertNil(row.snapshot(before: nil).previous, "Progression no longer sees the deleted workout")
    }
}
