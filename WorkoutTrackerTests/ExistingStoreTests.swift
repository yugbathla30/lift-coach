import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class ExistingStoreTests: XCTestCase {
    func testExistingStoreOpensWithHistoryAndPrescriptions() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")
        let suiteName = "ExistingStoreTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let history = try writeV1Store(at: storeURL, defaults: defaults)

        let container = try ModelContainer(for: WorkoutTrackerApp.schema, configurations: ModelConfiguration(url: storeURL))
        let context = container.mainContext
        XCTAssertFalse(try DefaultPlanSeeder.seedIfNeeded(in: context))
        XCTAssertEqual(try PlanPreset.applyIfNeeded(in: context, defaults: defaults), 0)
        let saved = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(saved.id, history.id)
        XCTAssertEqual(saved.startedAt, history.date)
        XCTAssertEqual(saved.notes, "Existing history")
        let exercise = try XCTUnwrap(saved.orderedLogs.first?.templateExercise)
        XCTAssertEqual(exercise.startingWeight, 27.5)
        XCTAssertEqual(saved.orderedLogs.first?.completedWorkingSets.first?.reps, 12)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannedWorkout>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyweightEntry>()), 0)
    }

    private func writeV1Store(at url: URL, defaults: UserDefaults) throws -> (id: UUID, date: Date) {
        let v1 = Schema([
            AppState.self, WorkoutProgram.self, WorkoutTemplate.self, TemplateExercise.self,
            WorkoutSession.self, ExerciseLog.self, SetLog.self,
        ])
        let container = try ModelContainer(for: v1, configurations: ModelConfiguration(url: url))
        let context = container.mainContext
        try DefaultPlanSeeder.seedIfNeeded(in: context)
        try PlanPreset.applyIfNeeded(in: context, defaults: defaults)
        let program = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutProgram>()).first)
        let template = program.orderedTemplates[0]
        template.orderedExercises[0].startingWeight = 27.5
        let date = Date(timeIntervalSince1970: 1_765_003_000)
        let session = WorkoutSessionService.start(template, in: context, now: date)
        session.notes = "Existing history"
        let set = session.orderedLogs[0].orderedSets[0]
        set.reps = 12
        set.isCompleted = true
        try WorkoutSessionService.finish(session, in: context, now: date.addingTimeInterval(3600))
        return (session.id, date)
    }
}
