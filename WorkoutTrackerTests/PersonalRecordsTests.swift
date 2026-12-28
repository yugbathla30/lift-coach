import Foundation
import SwiftData
import XCTest
@testable import WorkoutTracker

final class PersonalRecordsTests: XCTestCase {
    func testDetectsEstimatedMaxExactRepLoadAndFirstVolumeCrossing() {
        var baseline = PersonalRecords.Baseline()
        baseline.include([attempt(40, 8), attempt(40, 8)])
        baseline.include([attempt(45, 6)])

        let estimate = attempt(50, 6)
        let repLoad = attempt(41, 8)
        let crossing = attempt(30, 8)
        let result = PersonalRecords.detect([estimate, repLoad, crossing, attempt(40, 6)], against: baseline)

        XCTAssertEqual(result.records.map(\.setID), [estimate.id, estimate.id, repLoad.id, crossing.id])
        XCTAssertEqual(result.records.map(\.kind), [.estimatedMax, .loadAtReps(6), .loadAtReps(8), .volume])
        XCTAssertEqual(result.records.map(\.value), [60, 50, 41, 868])
        XCTAssertEqual(result.workoutVolume, 1108)
    }

    func testTiesWarmupsSkippedIncompleteAndInvalidAttemptsAreIgnored() {
        let tied = attempt(50, 10)
        var warmup = attempt(100, 10)
        warmup.isWarmup = true
        var skipped = attempt(100, 10)
        skipped.isSkipped = true
        var pending = attempt(100, 10)
        pending.isCompleted = false
        let ignored = [warmup, skipped, pending, attempt(.infinity, 10), attempt(50, 0), attempt(-50, 10),
                       attempt(nil, 10), attempt(50, nil)]
        var baseline = PersonalRecords.Baseline()
        baseline.include([tied] + ignored)

        let result = PersonalRecords.detect([tied] + ignored, against: baseline)
        XCTAssertTrue(result.records.isEmpty)
        XCTAssertEqual(baseline.loadsByReps, [10: 50])
        XCTAssertEqual(result.workoutVolume, 500)
    }

    func testFirstMeasurementsEstablishBaselinesAndRepAndEstimateRangesDiffer() {
        let first = [attempt(30, 1), attempt(50, 12), attempt(45, 15), attempt(40, 16)]
        var baseline = PersonalRecords.Baseline()
        XCTAssertTrue(PersonalRecords.detect(first, against: baseline).records.isEmpty)
        baseline.include(first)
        XCTAssertEqual(baseline.loadsByReps, [1: 30, 12: 50, 15: 45])
        XCTAssertEqual(baseline.estimatedMax, 70)

        let newRepCount = attempt(30, 14)
        let improved15 = attempt(46, 15)
        let aboveRange = attempt(45, 16)
        let result = PersonalRecords.detect([newRepCount, improved15, aboveRange], against: baseline)
        XCTAssertEqual(result.records.map(\.kind), [.loadAtReps(15)])
        XCTAssertEqual(result.records.first?.setID, improved15.id)
    }

    @MainActor
    func testLatestHighlightUsesEarlierRegularWorkoutsAndUpdatesAfterEdits() throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let context = ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: configuration))
        let template = WorkoutTemplate(name: "Pull", category: "", order: 0)
        context.insert(template)
        let row = template.addExercise(named: "Row", primary: .upperBack, context: context)
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

        func log(_ seconds: TimeInterval, load: Double) -> ExerciseLog {
            let session = WorkoutSession(template: template)
            session.startedAt = start.addingTimeInterval(seconds)
            session.completedAt = session.startedAt.addingTimeInterval(1)
            context.insert(session)
            let effort = ExerciseLog(templateExercise: row, order: 0, date: session.startedAt)
            context.insert(effort)
            effort.session = session
            let set = SetLog(index: 0)
            set.weight = load
            set.reps = 6
            set.isCompleted = true
            context.insert(set)
            set.exerciseLog = effort
            return effort
        }

        _ = log(0, load: 50)
        _ = log(0, load: 60)
        _ = log(10, load: 60)
        let record = log(20, load: 65)
        log(30, load: 100).sets.first?.setType = .warmup
        log(40, load: 100).isReadinessAdjusted = true
        log(50, load: 100).session?.isDeload = true
        log(60, load: 100).session?.completedAt = nil
        log(70, load: 100).libraryExerciseID = "other-movement"
        try context.save()

        XCTAssertNil(PersonalRecords.latest(for: row, before: start.addingTimeInterval(20)))
        let cutoff = start.addingTimeInterval(80)
        let latest = try XCTUnwrap(PersonalRecords.latest(for: row, before: cutoff))
        XCTAssertEqual(latest.session.id, record.session?.id)
        XCTAssertEqual(latest.kind, .estimatedMax)
        XCTAssertEqual(latest.value, 78, accuracy: 0.001)

        record.sets.first?.weight = 60
        try context.save()
        XCTAssertNil(PersonalRecords.latest(for: row, before: cutoff))
    }

    private func attempt(_ load: Double?, _ reps: Int?) -> PersonalRecords.Attempt {
        .init(id: UUID(), load: load, reps: reps)
    }
}
