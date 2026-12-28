import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class CoachingRegressionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func date(_ day: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func session(_ day: Int, _ sets: [(Double, Int)]) -> PerformedSession {
        PerformedSession(date: date(day), sets: sets.map { PerformedSet(weight: $0.0, reps: $0.1) })
    }

    private func makeProgram() throws -> (ModelContext, WorkoutProgram, WorkoutTemplate, TemplateExercise) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let context = ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: config))
        let program = WorkoutProgram(name: "Test", isActive: true)
        context.insert(program)
        let template = WorkoutTemplate(name: "Push", category: "Chest", order: 0)
        context.insert(template)
        template.program = program
        let exercise = TemplateExercise(name: "Dumbbell Press", order: 0, trackingMode: .weightReps, primaryMuscle: .chest)
        context.insert(exercise)
        exercise.template = template
        exercise.prescribedSets = 3
        exercise.minReps = 8
        exercise.maxReps = 12
        exercise.startingWeight = 60
        exercise.weightIncrement = 2.5
        return (context, program, template, exercise)
    }

    @discardableResult
    private func train(_ template: WorkoutTemplate, on day: Int, in context: ModelContext, checkIn: ReadinessCheckIn? = nil,
                       change: ([SetLog]) -> Void = { _ in }) throws -> WorkoutSession {
        let workout = WorkoutSessionService.start(template, in: context, now: date(day), readiness: checkIn, calendar: calendar)
        let sets = workout.orderedLogs[0].orderedSets
        change(sets)
        sets.forEach { $0.isCompleted = true }
        try WorkoutSessionService.finish(workout, in: context, now: date(day, hour: 19))
        return workout
    }

    func testDropSetDoesNotLowerTheNextWorkingLoad() throws {
        let (context, _, template, exercise) = try makeProgram()
        try train(template, on: 1, in: context) { sets in
            sets.forEach { $0.reps = 12 }
            sets[2].setType = .drop
            sets[2].weight = 40
        }
        let next = exercise.snapshot(before: nil, calendar: calendar).recommendation
        XCTAssertEqual(next.kind, .increaseLoad)
        XCTAssertEqual(next.weight, 62.5)
    }

    func testAcceptedExtraSetKeepsAnEarnedIncrease() throws {
        let (context, program, template, exercise) = try makeProgram()
        try train(template, on: 1, in: context) { $0.forEach { $0.reps = 12 } }
        program.weeklySetTargets = ["2026-12-07": [exercise.id.uuidString: 4]]
        let target = exercise.prescription(on: date(8), calendar: calendar)
        XCTAssertEqual(target.sets, 4)
        let next = exercise.snapshot(before: date(8), using: target, calendar: calendar).recommendation
        XCTAssertEqual(next.kind, .increaseLoad)
        XCTAssertEqual(next.weight, 62.5)
        XCTAssertEqual(next.sets, 4)
    }

    func testTiredDayDoesNotCancelAnEarnedIncrease() throws {
        let (context, _, template, exercise) = try makeProgram()
        exercise.isCompoundOverride = true
        try train(template, on: 1, in: context) { $0.forEach { $0.reps = 12 } }
        let tired = try train(template, on: 3, in: context,
                              checkIn: ReadinessCheckIn(sleepHours: 5, energy: 2, soreness: 2))
        XCTAssertEqual(tired.orderedLogs[0].isReadinessAdjusted, true)
        XCTAssertEqual(tired.orderedLogs[0].sets.count, 2)
        let snapshot = exercise.snapshot(before: nil, calendar: calendar)
        XCTAssertEqual(snapshot.recommendation.kind, .increaseLoad)
        XCTAssertEqual(snapshot.recommendation.weight, 62.5)
        XCTAssertEqual(snapshot.previous?.date, date(3), "Last time still shows the most recent workout")
    }

    func testAddingLoadIsNeitherAPlateauNorFatigue() {
        let history = [session(1, [(60, 10)]), session(3, [(60, 11)]), session(5, [(60, 12)]),
                       session(8, [(62.5, 8)]), session(10, [(62.5, 9)]), session(12, [(62.5, 10)])]
        XCTAssertNil(PlateauDetector.detect(in: history, repRange: 8...12))
        XCTAssertNotNil(PlateauDetector.detect(in: (1...6).map { session($0, [(65, 7)]) }, repRange: 8...12))

        let lifts = ["Press", "Row"].map { FatigueMonitor.Lift(name: $0, history: Array(history.prefix(4))) }
        let assessment = FatigueMonitor.assess(readiness: [], lifts: lifts, lastDeloadEnd: nil, firstTraining: nil,
                                               on: date(9), calendar: calendar)
        XCTAssertEqual(assessment.decliningLifts, 0)
    }

    func testReachingFailureHoldsLoadWhenTheTargetAllowsIt() throws {
        let target = SetCoach.Target(mode: .weightReps, weight: 15, repRange: 10...15, rirRange: 0...2, weightIncrement: 2.5)
        let suggestion = try XCTUnwrap(SetCoach.suggest(for: target, after: PerformedSet(weight: 15, reps: 13, rir: 0)))
        XCTAssertEqual(suggestion.weight, 15)
        XCTAssertEqual(suggestion.reps, 13)
    }

    func testVolumeOutsideTheTargetCanMoveBackTowardIt() {
        let chest = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 24)
        let cut = VolumeAdjuster.suggest(for: [chest], feedback: [.chest: [ExerciseFeedback(jointPain: .bad)]])
        XCTAssertEqual(cut.map(\.newSets), [23])
        let light = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 6)
        let easy = ExerciseFeedback(pump: .low, jointPain: ExerciseFeedback.JointPain.none, workload: .easy)
        XCTAssertEqual(VolumeAdjuster.suggest(for: [light], feedback: [.chest: [easy]]).map(\.newSets), [7])
    }

    func testDeloadWeekStartedByMistakeLeavesNoTrace() throws {
        let (context, program, template, _) = try makeProgram()
        try train(template, on: 1, in: context)
        try DeloadService.setWeekActive(true, for: program, at: date(5), calendar: calendar, in: context)
        try DeloadService.setWeekActive(false, for: program, at: date(5).addingTimeInterval(5), calendar: calendar, in: context)
        XCTAssertTrue(program.deloadWeeks.isEmpty)
    }

    func testWorkoutLoggedTodayIsNotSuggestedAgain() throws {
        let (context, program, push, _) = try makeProgram()
        let pull = WorkoutTemplate(name: "Pull", category: "Back", order: 1)
        context.insert(pull)
        pull.program = program
        let plan = try CalendarPlanning.schedule(push, on: date(9), in: context, calendar: calendar)
        let done = try train(push, on: 9, in: context)
        func next(_ plan: PlannedWorkout?) -> String? {
            SplitScheduler.suggestion(for: program, on: date(9, hour: 20), plan: plan, after: done,
                                      calendar: calendar)?.template.name
        }
        XCTAssertEqual(next(plan), "Pull")
        program.scheduleMode = .weekdays
        push.weekdays = [.wednesday]
        XCTAssertEqual(next(nil), "Pull")
    }

    func testChoosingAFolderKeepsTheBackupAlreadyInIt() throws {
        let (context, _, _, _) = try makeProgram()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            AutoBackup.clearFolder()
            try? FileManager.default.removeItem(at: folder)
        }
        let old = Data("old backup".utf8)
        try old.write(to: folder.appendingPathComponent(AutoBackup.latestFileName))
        try AutoBackup.setFolder(folder)
        XCTAssertTrue(try AutoBackup.run(context: context))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(try files.filter { $0.lastPathComponent.contains("(kept ") }.map { try Data(contentsOf: $0) }, [old])
    }

    func testDatedBackupUsesTheLocalDay() {
        let earlyMorning = Calendar.current.startOfDay(for: .now).addingTimeInterval(3600)
        let day = PlanDay.key(for: earlyMorning, calendar: .current)
        XCTAssertEqual(BackupService.datedFileNameStem(on: earlyMorning), "Lift Coach Backup \(day)")
    }
}
