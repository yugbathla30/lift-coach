import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class VersionOneBackupTests: XCTestCase {
    func testVersionOneBackupRestoresAndSupportsCoaching() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "sample-v1-backup", withExtension: "json"
        ))
        let data = try Data(contentsOf: fixture)
        XCTAssertEqual(try BackupService.decoder.decode(BackupFile.self, from: data).formatVersion, 1)

        let suite = "VersionOneBackupTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let container = try makeContainer()
        let freshContext = container.mainContext
        XCTAssertTrue(try runLaunchSetup(in: freshContext, defaults: defaults))
        let seededProgramID = try XCTUnwrap(freshContext.fetch(FetchDescriptor<WorkoutProgram>()).first).id

        let restored = try BackupService.restore(from: data, into: freshContext)
        XCTAssertEqual(restored.days, 5)
        XCTAssertEqual(restored.workouts, 6)

        let relaunched = ModelContext(container)
        XCTAssertFalse(try runLaunchSetup(in: relaunched, defaults: defaults))
        let sessions = try assertRestoredCounts(in: relaunched)
        let program = try XCTUnwrap(relaunched.fetch(FetchDescriptor<WorkoutProgram>()).first)
        XCTAssertEqual(program.name, "My 5-Day Split")
        XCTAssertEqual(program.templates.count, 5)
        XCTAssertNotEqual(program.id, seededProgramID)

        let calendar = TrainingWeek.calendar
        let pulldown = try loggedExercise("Lat Pulldown", on: "2026-12-07", in: sessions, calendar: calendar)
        XCTAssertEqual(pulldown.orderedSets.map(\.weight), [40, 45, 50])
        XCTAssertEqual(pulldown.orderedSets.map(\.reps), [13, 12, 8])
        let squat = try loggedExercise("Weighted Squat", on: "2026-12-08", in: sessions, calendar: calendar)
        XCTAssertEqual(squat.orderedSets.map(\.weight), [40, 50, 60])
        XCTAssertEqual(squat.orderedSets.map(\.reps), [12, 8, 8])
        let cardio = sessions.flatMap(\.orderedLogs).filter { $0.trackingMode == .cardio }.flatMap(\.orderedSets)
        XCTAssertEqual(cardio.compactMap(\.durationSeconds).sorted(), [720, 900])

        let plans = try relaunched.fetch(FetchDescriptor<PlannedWorkout>())
        try assertTrainingEngines(program: program, sessions: sessions, plans: plans, pulldownLog: pulldown,
                                  calendar: calendar)

        let exported = try BackupService.exportData(from: relaunched)
        let copy = try makeContainer()
        let roundTrip = try BackupService.restore(from: exported, into: copy.mainContext)
        XCTAssertEqual(roundTrip.days, restored.days)
        XCTAssertEqual(roundTrip.workouts, restored.workouts)
        _ = try assertRestoredCounts(in: copy.mainContext)
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: WorkoutTrackerApp.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func runLaunchSetup(in context: ModelContext, defaults: UserDefaults) throws -> Bool {
        let seeded = try DefaultPlanSeeder.seedIfNeeded(in: context)
        try DefaultPlanSeeder.upgradeVolumeMetadata(in: context)
        try PlanPreset.applyIfNeeded(in: context, defaults: defaults)
        try ExerciseLibrary.linkExistingExercises(in: context)
        return seeded
    }

    private func assertRestoredCounts(in context: ModelContext) throws -> [WorkoutSession] {
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutProgram>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutTemplate>()), 5)
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessions.count, 6)
        XCTAssertTrue(sessions.allSatisfy(\.isCompleted))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetLog>()), 45)
        XCTAssertEqual(sessions.flatMap(\.orderedLogs).flatMap(\.orderedSets).filter(\.isCompleted).count, 45)
        return sessions
    }

    private func loggedExercise(_ name: String, on day: String, in sessions: [WorkoutSession],
                                calendar: Calendar) throws -> ExerciseLog {
        let logs = sessions.filter { PlanDay.key(for: $0.startedAt, calendar: calendar) == day }.flatMap(\.orderedLogs)
        return try XCTUnwrap(logs.first { $0.exerciseNameSnapshot == name && !$0.sets.isEmpty })
    }

    private func assertTrainingEngines(program: WorkoutProgram, sessions: [WorkoutSession], plans: [PlannedWorkout],
                                       pulldownLog: ExerciseLog, calendar: Calendar) throws {
        let date = try XCTUnwrap(PlanDay.date(for: "2026-12-09", calendar: calendar))
        let pulldown = try XCTUnwrap(pulldownLog.templateExercise)
        let prescription = pulldown.prescription(on: date, calendar: calendar)
        let next = pulldown.snapshot(before: date, using: prescription).recommendation
        XCTAssertEqual(next.kind, .addReps)
        XCTAssertEqual(next.sets, 3)
        XCTAssertEqual(next.weight, 40)
        XCTAssertEqual(next.targetReps, 9)

        let repRange = try XCTUnwrap(prescription.repRange)
        let firstSet = try XCTUnwrap(pulldownLog.orderedSets.first)
        let target = SetCoach.Target(mode: prescription.mode, weight: next.weight, repRange: repRange,
                                     rirRange: pulldown.targetRIRRange, weightIncrement: prescription.weightIncrement)
        let suggestion = try XCTUnwrap(SetCoach.suggest(for: target, after: firstSet.performedSet))
        XCTAssertEqual(suggestion.weight, 42.5)
        XCTAssertEqual(suggestion.reps, 8)

        let weeks = VolumeCalculator.Weeks(containing: date, calendar: calendar)
        XCTAssertEqual(PlanDay.key(for: weeks.thisWeek.start, calendar: calendar), "2026-12-07")
        let volume = VolumeCalculator.summarize(sessions: sessions.map(\.volumeInput), in: weeks.thisWeek)
        XCTAssertEqual(volume.sessions.count, 6)
        XCTAssertGreaterThanOrEqual(volume.sets(for: .lats), 3)
        XCTAssertEqual(volume.sets(for: .cardiovascular), 0)

        let curlLog = try loggedExercise("Cable Bicep Curl", on: "2026-12-07", in: sessions, calendar: calendar)
        let curl = try XCTUnwrap(curlLog.templateExercise)
        let record = try XCTUnwrap(PersonalRecords.latest(for: curl, before: date))
        XCTAssertEqual(record.kind, .volume)
        XCTAssertEqual(record.value, 600)

        let history = pulldown.liftPerformances(before: date)
        XCTAssertEqual(history.count, 1)
        XCTAssertNil(PlateauDetector.detect(in: history, repRange: repRange))

        let interval = FatigueMonitor.defaultIntervalWeeks
        let fatigue = DeloadService.assess(program, on: date, calendar: calendar, intervalWeeks: interval)
        XCTAssertEqual(fatigue.weeksSinceDeload, 0)
        XCTAssertEqual(fatigue.score, 0)
        XCTAssertFalse(fatigue.recommendsDeload)

        let report = WeeklyReport(weeks: weeks, asOf: date, sessions: sessions, plans: plans, program: program,
                                  bands: [:], deloadIntervalWeeks: interval)
        XCTAssertEqual(report.attendance, .init(completed: 6, planned: 0, completedAsPlanned: 0))
        XCTAssertEqual(report.volume.first { $0.muscle == .lats }?.sets, volume.sets(for: .lats))
        XCTAssertTrue(report.records.contains { $0.id.exerciseID == curl.id && $0.id.kind == .volume && $0.value == 600 })
        XCTAssertFalse(report.recommendations.isEmpty)
    }
}
