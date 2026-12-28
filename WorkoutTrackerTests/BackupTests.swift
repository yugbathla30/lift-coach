import XCTest
import SwiftData
@testable import WorkoutTracker

@MainActor
final class BackupTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
    }

    func testRoundTripRestoresPlanHistoryAndLinks() throws {
        // Build some real data.
        let source = try makeContext()
        try DefaultPlanSeeder.seedIfNeeded(in: source)
        let day1 = try XCTUnwrap(try source.fetch(FetchDescriptor<WorkoutTemplate>()).first { $0.order == 0 })
        day1.name = "Pull Day"
        let lat = day1.orderedExercises[0]
        lat.isStarredForProgress = true
        lat.isCompoundOverride = false
        lat.isStretchBiased = true
        lat.secondaryMuscles = [.biceps]
        lat.prescribedSets = 3; lat.minReps = 8; lat.maxReps = 12; lat.startingWeight = 15; lat.weightIncrement = 2.5
        let session = WorkoutSessionService.start(day1, in: source)
        for set in session.orderedLogs[0].sets { set.reps = 12; set.rir = 2; set.isCompleted = true }
        session.orderedLogs[0].orderedSets[0].completionOrder = 1
        let bodyweight = BodyweightEntry(day: "2026-12-07", kilograms: 78.5)
        source.insert(bodyweight)
        try WorkoutSessionService.finish(session, in: source)
        lat.isStretchBiased = false
        lat.secondaryMuscles = [.triceps]

        let data = try BackupService.exportData(from: source)

        // Restore into a fresh install (which seeds the default plan first).
        let target = try makeContext()
        try DefaultPlanSeeder.seedIfNeeded(in: target)
        let summary = try BackupService.restore(from: data, into: target)

        XCTAssertEqual(summary.days, 5)
        XCTAssertEqual(summary.workouts, 1)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<WorkoutProgram>()), 1, "Seeded plan replaced, not duplicated")

        let restoredDay = try XCTUnwrap(try target.fetch(FetchDescriptor<WorkoutTemplate>()).first { $0.order == 0 })
        XCTAssertEqual(restoredDay.name, "Pull Day")
        let restoredLat = restoredDay.orderedExercises[0]
        XCTAssertEqual(restoredLat.startingWeight, 15)
        XCTAssertEqual(restoredLat.isStarredForProgress, true)
        XCTAssertEqual(restoredLat.isCompoundOverride, false)
        XCTAssertFalse(restoredLat.isStretchBiased)
        XCTAssertEqual(restoredLat.secondaryMuscles, [.triceps])
        let restoredSession = try XCTUnwrap(try target.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(restoredSession.orderedLogs[0].orderedSets[0].completionOrder, 1)
        let restoredWeight = try XCTUnwrap(try target.fetch(FetchDescriptor<BodyweightEntry>()).first)
        XCTAssertEqual(restoredWeight.id, bodyweight.id)
        XCTAssertEqual(restoredWeight.day, bodyweight.day)
        XCTAssertEqual(restoredWeight.kilograms, bodyweight.kilograms)
        let restoredVolume = try XCTUnwrap(restoredSession.orderedLogs.first).volumeInput
        XCTAssertEqual(restoredVolume.primaryMuscle, .lats)
        XCTAssertEqual(restoredVolume.secondaryMuscles, [.biceps])
        XCTAssertTrue(restoredVolume.isStretchBiased)

        // History is re-linked, so progression continues exactly where it left off.
        let snap = restoredLat.snapshot(before: nil)
        XCTAssertEqual(snap.previous?.completedSets, 3)
        XCTAssertEqual(snap.recommendation.weight, 17.5)

        // Restoring again doesn't reseed or duplicate.
        XCTAssertFalse(try DefaultPlanSeeder.seedIfNeeded(in: target))
        _ = try BackupService.restore(from: data, into: target)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<BodyweightEntry>()), 1)

        var legacy = try BackupService.decoder.decode(BackupFile.self, from: data)
        legacy.bodyweights = nil
        _ = try BackupService.restore(from: BackupService.encoder.encode(legacy), into: target)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<BodyweightEntry>()), 1)
    }

    func testRejectsNonBackupFile() throws {
        let ctx = try makeContext()
        XCTAssertThrowsError(try BackupService.restore(from: Data("hello".utf8), into: ctx))
    }

    func testCoachSettingsAndOpenSetOverridesRoundTrip() throws {
        let source = try makeContext()
        let program = WorkoutProgram(name: "Strength", isActive: true)
        let template = WorkoutTemplate(name: "Push", category: "", order: 0)
        source.insert(program)
        source.insert(template)
        template.program = program
        let press = template.addExercise(named: "Flat Bench Press", context: source)
        press.prescribedSets = 2
        press.minReps = 8
        press.maxReps = 10
        press.startingWeight = 60
        press.minRIR = 3
        press.maxRIR = 4
        press.usesBarbellOverride = false
        let copy = template.duplicate(press, context: source)
        XCTAssertEqual(copy.targetRIRRange, 3...4)
        XCTAssertFalse(copy.usesBarbell)

        let open = WorkoutSessionService.start(template, in: source)
        let log = open.orderedLogs[0]
        log.coachNote = "Drop to 57.5 kg and rebuild."
        log.isDeload = true
        let target = PendingSetTarget(set: log.orderedSets[0], suggestion: nil)
        target.weight = 57.5
        let data = try BackupService.exportData(from: source)

        let destination = try makeContext()
        _ = try BackupService.restore(from: data, into: destination)
        let logs = try destination.fetch(FetchDescriptor<WorkoutSession>()).first?.orderedLogs
        let restored = try XCTUnwrap(logs?.first)
        XCTAssertEqual(restored.coachNote, log.coachNote)
        XCTAssertEqual(restored.isDeload, true)
        XCTAssertEqual(restored.templateExercise?.targetRIRRange, 3...4)
        XCTAssertEqual(restored.templateExercise?.usesBarbellOverride, false)
        XCTAssertEqual(restored.orderedSets.first?.weight, 57.5)
        XCTAssertEqual(restored.orderedSets.first?.overridesCoachTarget, true)
        XCTAssertNil(restored.orderedSets.first?.rir)
    }

    func testSetTypesAndSkippedTargetsRoundTrip() throws {
        let source = try makeContext()
        let session = WorkoutSession(templateName: "Strength", templateOrder: 0)
        source.insert(session)
        let log = ExerciseLog(name: "Bench Press", trackingModeRaw: TrackingMode.weightReps.rawValue,
                              order: 0, date: session.startedAt)
        source.insert(log)
        log.session = session
        for (index, type) in SetType.allCases.enumerated() {
            let set = SetLog(index: index)
            set.setType = type
            set.weight = 20
            set.reps = 10
            set.isCompleted = true
            source.insert(set)
            set.exerciseLog = log
        }
        let skipped = SetLog(index: SetType.allCases.count)
        skipped.isSkipped = true
        source.insert(skipped)
        skipped.exerciseLog = log

        let data = try BackupService.exportData(from: source)
        let backup = try BackupService.decoder.decode(BackupFile.self, from: data)
        let storedSets = backup.sessions[0].logs[0].sets
        XCTAssertEqual(storedSets.compactMap(\.setType), SetType.allCases.map(\.rawValue) + ["working"])

        let destination = try makeContext()
        _ = try BackupService.restore(from: data, into: destination)
        let restored = try XCTUnwrap(try destination.fetch(FetchDescriptor<ExerciseLog>()).first)
        XCTAssertEqual(restored.orderedSets.map(\.setType), SetType.allCases + [.working])
        XCTAssertEqual(restored.orderedSets.filter(\.isWarmup).count, 1)
        XCTAssertEqual(restored.completedWorkingSets.count, 5)
        XCTAssertEqual(restored.totalVolume, 1_000)
        XCTAssertEqual(restored.orderedSets.last?.isSkipped, true)
        XCTAssertTrue(restored.orderedSets.filter(\.isPending).isEmpty)

        let warmup = try XCTUnwrap(restored.orderedSets.first)
        warmup.isWarmup = false
        XCTAssertEqual(warmup.setType, .working)
    }

    func testDeloadWeekFlagAndQueuedMicroDeloadRoundTrip() throws {
        let source = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: source)
        let template = try XCTUnwrap(program.orderedTemplates.first)
        let exercise = try XCTUnwrap(template.orderedExercises.first)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try DeloadService.setMicroDeloadQueued(true, for: exercise, at: start, in: source)
        try DeloadService.setWeekActive(true, for: program, at: start, calendar: .current, in: source)
        let session = WorkoutSessionService.start(template, in: source, now: start)
        XCTAssertEqual(session.isDeload, true)

        let data = try BackupService.exportData(from: source)
        let destination = try makeContext()
        _ = try BackupService.restore(from: data, into: destination)
        let restored = try XCTUnwrap(try destination.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(restored.isDeload, true)
        XCTAssertEqual(restored.template?.program?.deloadWeeks, program.deloadWeeks)
        XCTAssertEqual(restored.orderedLogs.first?.templateExercise?.microDeloadRequestedAt, start)
    }

    func testReadinessFeedbackAndAcceptedWeeklySetTargetsRoundTrip() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = try XCTUnwrap(PlanDay.date(for: "2026-12-09", calendar: calendar))
        let weeks = VolumeCalculator.Weeks(containing: now, calendar: calendar)
        let source = try makeContext()
        let program = WorkoutProgram(name: "Strength", isActive: true)
        let template = WorkoutTemplate(name: "Push", category: "", order: 0)
        source.insert(program)
        source.insert(template)
        template.program = program
        let press = template.addExercise(named: "Bench Press", primary: .chest, context: source)
        press.isCompoundOverride = true
        press.usesBarbellOverride = false
        press.prescribedSets = 3
        press.minReps = 8
        press.maxReps = 10
        press.startingWeight = 60
        press.weightIncrement = 2.5

        let checkIn = ReadinessCheckIn(sleepHours: 6, energy: 4, soreness: 2)
        let session = WorkoutSessionService.start(template, in: source, now: now, readiness: checkIn, calendar: calendar)
        let performed = try XCTUnwrap(session.orderedLogs.first)
        XCTAssertEqual(performed.orderedSets.count, 2)
        let first = try XCTUnwrap(performed.orderedSets.first)
        let pending = try XCTUnwrap(performed.orderedSets.last)
        first.reps = 12
        first.isCompleted = true
        let next = WorkoutSessionService.nextSetSuggestion(for: pending, in: performed, using: PlateCalculator(),
                                                           kilogramsPerUnit: 1)
        XCTAssertEqual(next?.weight, 60)
        XCTAssertEqual(next?.reps, 8)
        let feedback = ExerciseFeedback(pump: .low, jointPain: ExerciseFeedback.JointPain.none, workload: .easy)
        performed.feedback = feedback
        session.readinessBannerDismissed = true
        try WorkoutSessionService.finish(session, in: source, now: now.addingTimeInterval(3600))

        let bands = [MuscleGroup.chest.rawValue: 2...5]
        let changes = VolumeReviewService.suggest(for: program, from: [session], weeks: weeks, bands: bands)
        XCTAssertEqual(changes.map(\.newSets), [4])
        XCTAssertEqual(press.prescription(on: weeks.nextWeek.start, calendar: calendar).sets, 3)
        try VolumeReviewService.accept(changes, for: program, week: weeks.nextWeek, calendar: calendar, in: source, now: now)
        XCTAssertThrowsError(try VolumeReviewService.accept(changes, for: program, week: weeks.nextWeek,
                                                            calendar: calendar, in: source, now: now))

        let target = try makeContext()
        _ = try BackupService.restore(from: BackupService.exportData(from: source), into: target)
        let restored = try XCTUnwrap(try target.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(restored.readiness, checkIn)
        XCTAssertEqual(restored.readinessBannerDismissed, true)
        XCTAssertEqual(restored.orderedLogs.first?.feedback, feedback)
        XCTAssertEqual(restored.orderedLogs.first?.isReadinessAdjusted, true)

        let restoredTemplate = try XCTUnwrap(restored.template)
        let restoredPress = try XCTUnwrap(restoredTemplate.orderedExercises.first)
        XCTAssertEqual(restoredPress.prescription(on: now, calendar: calendar).sets, 3)
        XCTAssertEqual(restoredPress.prescription(on: weeks.nextWeek.end, calendar: calendar).sets, 3)
        let nextWorkout = WorkoutSessionService.start(restoredTemplate, in: target,
                                                      now: weeks.nextWeek.start, calendar: calendar)
        XCTAssertEqual(nextWorkout.orderedLogs.first?.orderedSets.count, 4)
        XCTAssertNil(nextWorkout.readiness)
    }

    func testSupersetAndSetupNotesRoundTripForTemplatesAndOpenWorkouts() throws {
        let source = try makeContext()
        let program = WorkoutProgram(name: "Strength", isActive: true)
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        source.insert(program)
        source.insert(template)
        template.program = program
        let row = template.addExercise(named: "Machine Row", context: source)
        let curl = template.addExercise(named: "Machine Curl", context: source)
        let fly = template.addExercise(named: "Reverse Fly", context: source)
        for exercise in [row, curl, fly] {
            exercise.prescribedSets = 2
            exercise.minReps = 8
            exercise.maxReps = 12
            exercise.startingWeight = 15
        }
        row.setupNote = "seat 4, pin 3"
        row.notes = "Keep elbows low"
        fly.setupNote = "handles wide"
        template.toggleSupersetLink(after: row)
        template.toggleSupersetLink(after: curl)
        let group = try XCTUnwrap(row.supersetGroup)

        let session = WorkoutSessionService.start(template, in: source)
        let log = session.orderedLogs[0]
        log.orderedSets[0].isCompleted = true
        XCTAssertEqual(log.setupNote, "seat 4, pin 3")
        log.machineSetup = "seat 5, pin 4"
        XCTAssertEqual(row.setupNote, "seat 5, pin 4")
        session.orderedLogs[1].machineSetup = "seat 2"
        session.orderedLogs[1].machineSetup = ""
        XCTAssertNil(curl.setupNote)

        template.removeExercise(fly, context: source)
        try source.save()
        let data = try BackupService.exportData(from: source)
        let target = try makeContext()
        _ = try BackupService.restore(from: data, into: target)

        let restoredTemplate = try XCTUnwrap(try target.fetch(FetchDescriptor<WorkoutTemplate>()).first)
        let exercises = restoredTemplate.orderedExercises
        XCTAssertEqual(exercises.map(\.supersetGroup), [group, group])
        XCTAssertEqual(exercises.map(\.setupNote), ["seat 5, pin 4", nil])
        XCTAssertEqual(exercises.first?.notes, "Keep elbows low")

        let restoredSession = try XCTUnwrap(try target.fetch(FetchDescriptor<WorkoutSession>()).first)
        let logs = restoredSession.orderedLogs
        XCTAssertFalse(restoredSession.isCompleted)
        XCTAssertEqual(logs.map(\.supersetGroup), [group, group, group])
        XCTAssertEqual(logs.map(\.setupNote), ["seat 5, pin 4", nil, "handles wide"])
        XCTAssertEqual(logs[0].orderedSets.map(\.isPending), [false, true])
        XCTAssertNil(logs.last?.templateExercise)
        XCTAssertEqual(logs.last?.machineSetup, "handles wide")
    }

    func testVersionTwoRoundTripsCompletedAndUpcomingPlans() throws {
        let source = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: source)
        let dates = [Date(timeIntervalSince1970: 1_765_003_000), Date(timeIntervalSince1970: 1_765_348_600)]
        let days = program.orderedTemplates
        let completedPlan = try CalendarPlanning.schedule(days[2], on: dates[0], in: source)
        let nextPlan = try CalendarPlanning.schedule(days[4], on: dates[1], in: source)
        let session = WorkoutSessionService.start(days[2], in: source, now: dates[0])
        try WorkoutSessionService.finish(session, in: source, now: dates[0].addingTimeInterval(3000))
        let data = try BackupService.exportData(from: source)
        XCTAssertEqual(try BackupService.decoder.decode(BackupFile.self, from: data).formatVersion, 2)

        let target = try makeContext()
        for _ in 0..<2 {
            _ = try BackupService.restore(from: data, into: target)
            let plans = try target.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day)]))
            let sessions = try target.fetch(FetchDescriptor<WorkoutSession>())
            XCTAssertEqual(plans.map(\.day), [completedPlan.day, nextPlan.day])
            XCTAssertEqual(plans.map(\.programID), [program.id, program.id])
            XCTAssertEqual(plans.map(\.templateID), [days[2].id, days[4].id])
            XCTAssertEqual(plans.first?.completedSession(in: sessions, calendar: .current)?.id, session.id)
            XCTAssertNil(plans.last?.completedSession(in: sessions, calendar: .current))
        }
    }

    func testVersionOneRestoresWithAnEmptyCalendar() throws {
        let context = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: context)
        let day = program.orderedTemplates[0]
        let exercise = day.orderedExercises[0]
        exercise.startingWeight = 42.5
        exercise.prescribedSets = 2
        exercise.minReps = 8
        exercise.maxReps = 12
        _ = try CalendarPlanning.schedule(day, on: .now, in: context)
        let session = WorkoutSessionService.start(day, in: context)
        let sets = session.orderedLogs[0].orderedSets
        sets[0].isWarmup = true
        sets.forEach { $0.isCompleted = true }
        try WorkoutSessionService.finish(session, in: context)
        var file = try BackupService.decoder.decode(BackupFile.self, from: BackupService.exportData(from: context))
        file.formatVersion = 1
        file.plans = nil
        for index in file.sessions[0].logs[0].sets.indices {
            file.sessions[0].logs[0].sets[index].setType = nil
        }
        let versionOne = try BackupService.encoder.encode(file)

        _ = try BackupService.restore(from: versionOne, into: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 0)
        let oldSession = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(oldSession.id, file.sessions[0].id)
        XCTAssertNil(oldSession.readiness)
        XCTAssertNil(oldSession.isDeload)
        XCTAssertFalse(oldSession.orderedLogs[0].feedback.hasAnswers)
        XCTAssertEqual(oldSession.orderedLogs[0].orderedSets.map(\.setType), [.warmup, .working])
        XCTAssertEqual(oldSession.totalVolume, 340)
        XCTAssertNil(oldSession.orderedLogs[0].supersetGroup)
        XCTAssertNil(oldSession.orderedLogs[0].setupNote)
        let restored = try context.fetch(FetchDescriptor<WorkoutProgram>()).first
        let restoredExercise = try XCTUnwrap(restored?.orderedTemplates.first?.orderedExercises.first)
        XCTAssertEqual(restoredExercise.startingWeight, 42.5)
        XCTAssertNil(restoredExercise.supersetGroup)
        XCTAssertNil(restoredExercise.setupNote)
    }

    func testInvalidPlansAreRejectedBeforeChangingSavedData() throws {
        let context = try makeContext()
        let program = DefaultPlanSeeder.insertDefaultProgram(into: context)
        let other = DefaultPlanSeeder.insertDefaultProgram(into: context, makeActive: false)
        let day = program.orderedTemplates[0]
        day.name = "Keep this name"
        let plan = try CalendarPlanning.schedule(day, on: .now, in: context)
        let session = WorkoutSessionService.start(day, in: context)
        try WorkoutSessionService.finish(session, in: context)
        var file = try BackupService.decoder.decode(BackupFile.self, from: BackupService.exportData(from: context))
        file.programs[0].templates[0].name = "Replace"
        let valid = try XCTUnwrap(file.plans?.first)

        for invalidPlans in [
            nil,
            [.init(day: "2026-02-30", programID: program.id, templateID: day.id)],
            [.init(day: plan.day, programID: program.id, templateID: UUID())],
            [.init(day: plan.day, programID: other.id, templateID: day.id)],
            [valid, valid]
        ] as [[BackupFile.PlanDTO]?] {
            file.plans = invalidPlans
            let data = try BackupService.encoder.encode(file)
            XCTAssertThrowsError(try BackupService.restore(from: data, into: context)) {
                XCTAssertEqual($0 as? BackupError, .invalidPlans)
            }
            let templates = try context.fetch(FetchDescriptor<WorkoutTemplate>())
            XCTAssertEqual(templates.first(where: { $0.id == day.id })?.name, "Keep this name")
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        }
    }
}
