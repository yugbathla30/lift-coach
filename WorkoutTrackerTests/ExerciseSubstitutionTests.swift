import SwiftData
import XCTest
@testable import WorkoutTracker

final class ExerciseSubstitutionTests: XCTestCase {
    func testRanksAvailableEquipmentFirstAndRequiresBothMuscleAndPattern() throws {
        let source = try entry("barbell-bench-press")
        let matches = ExerciseSubstitution.candidates(for: source, availableEquipment: [.dumbbell])

        XCTAssertEqual(matches.prefix(2).map(\.id), ["dumbbell-bench-press", "incline-dumbbell-press"])
        XCTAssertTrue(matches.allSatisfy { $0.primaryMuscle == .chest && $0.pattern == .horizontalPress })
        XCTAssertFalse(matches.contains(source))
        XCTAssertFalse(matches.contains { $0.id == "close-grip-bench-press" || $0.id == "dumbbell-fly" })
        XCTAssertTrue(matches.contains { $0.id == "machine-chest-press" })

        let bodyweight = ExerciseSubstitution.candidates(for: source, availableEquipment: [.bodyweight])
        XCTAssertEqual(bodyweight.first?.id, "push-up")
        let triceps = ExerciseSubstitution.candidates(for: source, primaryMuscle: .triceps)
        XCTAssertEqual(Set(triceps.map(\.id)), ["close-grip-bench-press", "bench-dip", "triceps-dip"])
    }

    func testCarriesBarbellLoadToEachDumbbellAndBack() throws {
        let barbell = try entry("barbell-bench-press")
        let dumbbell = try entry("dumbbell-bench-press")
        let incline = try entry("incline-dumbbell-press")
        let machine = try entry("machine-chest-press")

        XCTAssertEqual(ExerciseSubstitution.carryLoad(100, from: barbell, to: dumbbell), 40)
        XCTAssertEqual(ExerciseSubstitution.carryLoad(40, from: dumbbell, to: barbell), 100)
        XCTAssertEqual(ExerciseSubstitution.carryLoad(32.5, from: dumbbell, to: incline), 32.5)
        XCTAssertEqual(ExerciseSubstitution.carryLoad(116.5, from: barbell, to: machine), 93.2)
    }

    func testDoesNotCarryIncompatibleOrInvalidLoads() throws {
        let barbell = try entry("barbell-bench-press")
        let dumbbell = try entry("dumbbell-bench-press")
        let pushUp = try entry("push-up")
        let pullUp = try entry("pull-up")
        let chinUp = try entry("chin-up")

        XCTAssertNil(ExerciseSubstitution.carryLoad(100, from: barbell, to: pushUp))
        XCTAssertNil(ExerciseSubstitution.carryLoad(10, from: pushUp, to: barbell))
        XCTAssertEqual(ExerciseSubstitution.carryLoad(10, from: pullUp, to: chinUp), 10)
        for load in [nil, -.infinity, .nan, -5, .infinity] as [Double?] {
            XCTAssertNil(ExerciseSubstitution.carryLoad(load, from: barbell, to: dumbbell))
        }
        XCTAssertNil(ExerciseSubstitution.carryLoad(.greatestFiniteMagnitude, from: dumbbell, to: barbell))
    }

    func testCatalogSearchAndNameMatching() {
        let entries = ExerciseLibrary.entries
        XCTAssertTrue((90...120).contains(entries.count))
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertTrue(entries.allSatisfy { (2...3).contains($0.cues.count) })
        XCTAssertEqual(ExerciseLibrary.match(name: "  FLAT Bench-Press ", mode: .weightReps)?.id, "barbell-bench-press")
        XCTAssertNil(ExerciseLibrary.match(name: "Flat Bench Press", mode: .duration))
        XCTAssertNil(ExerciseLibrary.match(name: "Cardio", mode: .cardio))
        XCTAssertTrue(ExerciseLibrary.search("chest DB bench").contains { $0.id == "dumbbell-bench-press" })
    }

    private func entry(_ id: String) throws -> ExerciseLibrary.Entry { try XCTUnwrap(ExerciseLibrary.entry(id: id)) }
}

@MainActor
final class WorkoutSessionSubstitutionTests: XCTestCase {
    func testSessionOnlySwapKeepsCompletedSetsAndPlanAndRoundTrips() throws {
        let (context, template, press) = try makePlan()
        let other = template.addExercise(named: "Triceps", context: context)
        other.isOptional = true
        template.toggleSupersetLink(after: press)
        let benchID = press.id
        let session = WorkoutSessionService.start(template, in: context, now: .init(timeIntervalSince1970: 10_000))
        let original = session.orderedLogs[0]
        let sets = original.orderedSets
        sets[0].isCompleted = true
        sets[1].overridesCoachTarget = true
        sets[2].setType = .drop
        sets[2].weight = 80

        let dumbbell = try XCTUnwrap(ExerciseLibrary.entry(id: "dumbbell-bench-press"))
        let estimate = WorkoutSessionService.estimatedStartingLoad(for: original, to: dumbbell)
        XCTAssertEqual(estimate, 40)
        let swapped = try WorkoutSessionService.swap(original, to: dumbbell, startingLoad: estimate,
                                                      replaceInPlan: false, in: context)

        XCTAssertEqual(session.orderedLogs.map(\.order), [0, 1, 2])
        XCTAssertEqual(session.orderedLogs.map(\.supersetGroup), Array(repeating: press.supersetGroup, count: 3))
        XCTAssertEqual(original.orderedSets.map(\.id), [sets[0].id])
        XCTAssertEqual(original.orderedSets[0].recordedWeight, 100)
        XCTAssertEqual(swapped.orderedSets.map(\.id), [sets[1].id, sets[2].id])
        XCTAssertEqual(swapped.orderedSets.map(\.weight), [40, 32])
        XCTAssertEqual(swapped.orderedSets.map(\.setType), [.working, .drop])
        XCTAssertEqual(swapped.templateExercise?.id, benchID)
        XCTAssertEqual(swapped.weightIncrement, 2)
        XCTAssertEqual(swapped.machineSetup, "")
        swapped.machineSetup = "Bench at notch 2"
        XCTAssertEqual(press.setupNote, "Rack 3")
        XCTAssertEqual(press.name, "Flat Bench Press")
        XCTAssertEqual(press.startingWeight, 100)
        XCTAssertFalse(swapped.usesBarbell)

        swapped.orderedSets[0].isCompleted = true
        try WorkoutSessionService.finish(session, in: context, now: session.startedAt.addingTimeInterval(600))
        XCTAssertEqual(press.progress.sessions.count, 2)
        XCTAssertEqual(press.snapshot(before: nil).previous?.weights, [100])

        let backup = try BackupService.exportData(from: context)
        let restored = try makeContext()
        _ = try BackupService.restore(from: backup, into: restored)
        let workout = try XCTUnwrap(try restored.fetch(FetchDescriptor<WorkoutSession>()).first)
        let restoredSwap = workout.orderedLogs[1]
        XCTAssertEqual(restoredSwap.libraryEntry?.id, dumbbell.id)
        XCTAssertEqual(restoredSwap.templateExercise?.id, benchID)
        XCTAssertEqual(restoredSwap.weightIncrement, 2)
        XCTAssertEqual(restoredSwap.machineSetup, "Bench at notch 2")
        XCTAssertEqual(restoredSwap.templateExercise?.libraryEntry?.id, "barbell-bench-press")
        XCTAssertEqual(restoredSwap.loggedPrimaryMuscle, .chest)
    }

    func testReplaceInPlanKeepsLegacyHistoryAndStartsTheNewLiftAtTheChosenLoad() throws {
        let (context, template, press) = try makePlan()
        let before = WorkoutSessionService.start(template, in: context, now: .init(timeIntervalSince1970: 10_000))
        let legacy = before.orderedLogs[0]
        legacy.orderedSets[0].isCompleted = true
        legacy.libraryExerciseID = nil
        try WorkoutSessionService.finish(before, in: context, now: before.startedAt.addingTimeInterval(600))

        let session = WorkoutSessionService.start(template, in: context, now: .init(timeIntervalSince1970: 100_000))
        let dumbbell = try XCTUnwrap(ExerciseLibrary.entry(id: "dumbbell-bench-press"))
        let original = session.orderedLogs[0]
        let swapped = try WorkoutSessionService.swap(original, to: dumbbell, startingLoad: 45,
                                                      replaceInPlan: true, in: context)

        XCTAssertEqual(swapped.id, original.id)
        XCTAssertEqual(press.name, dumbbell.name)
        XCTAssertEqual(press.libraryExerciseID, dumbbell.id)
        XCTAssertEqual(press.startingWeight, 45)
        XCTAssertEqual(press.weightIncrement, 2)
        XCTAssertTrue(press.notes.contains("Rack 3"))
        XCTAssertEqual(swapped.orderedSets.map(\.weight), [45, 45, 45])
        XCTAssertEqual(legacy.exerciseNameSnapshot, "Flat Bench Press")
        XCTAssertEqual(legacy.libraryExerciseID, "barbell-bench-press")
        XCTAssertEqual(legacy.templateExercise?.id, press.id)
        XCTAssertEqual(press.progress.sessions.first?.exerciseName, "Flat Bench Press")
        XCTAssertNil(press.snapshot(before: nil).previous)
        XCTAssertEqual(press.snapshot(before: nil).recommendation.weight, 45)
    }

    func testExistingNameMatchKeepsNameAndCustomMuscleTags() throws {
        let context = try makeContext()
        let exercise = TemplateExercise(name: "FLAT Bench Press", order: 0, trackingMode: .weightReps,
                                        primaryMuscle: .triceps, secondaryMuscles: [.chest])
        context.insert(exercise)
        try context.save()
        XCTAssertNil(exercise.libraryExerciseID)

        try ExerciseLibrary.linkExistingExercises(in: context)

        XCTAssertEqual(exercise.libraryExerciseID, "barbell-bench-press")
        XCTAssertEqual(exercise.name, "FLAT Bench Press")
        XCTAssertEqual(exercise.primaryMuscle, .triceps)
        XCTAssertEqual(exercise.secondaryMuscles, [.chest])
        exercise.name = "My flat press"
        XCTAssertEqual(exercise.libraryEntry?.id, "barbell-bench-press")

        let log = ExerciseLog(templateExercise: exercise, order: 0)
        context.insert(log)
        let machine = try XCTUnwrap(ExerciseLibrary.entry(id: "machine-chest-press"))
        exercise.linkLibraryEntry(machine)

        XCTAssertEqual(exercise.name, "My flat press")
        XCTAssertEqual(exercise.libraryEntry?.id, machine.id)
        XCTAssertEqual(log.libraryExerciseID, machine.id)
        XCTAssertEqual(log.exerciseNameSnapshot, "My flat press")
    }

    func testWholeSplitPreviewUsesWorkingSetsAndReactivelyCountsWeekdayAssignments() throws {
        let (context, template, press) = try makePlan()
        press.secondaryMuscles = [.triceps, .triceps]
        let program = try XCTUnwrap(template.program)
        let pullDay = WorkoutTemplate(name: "Pull", category: "Back", order: 1)
        context.insert(pullDay)
        pullDay.program = program
        let row = pullDay.addExercise(named: "Cable Row", primary: .upperBack, context: context)
        row.prescribedSets = 4
        row.secondaryMuscles = [.biceps]
        let cardio = pullDay.addExercise(named: "Treadmill", mode: .cardio, primary: .quads, context: context)
        cardio.prescribedSets = 9

        template.weekdays = [.monday, .friday]
        XCTAssertEqual(VolumeCalculator.plannedWeeklySets(for: template), [.chest: 3, .triceps: 1.5, .upperBack: 4, .biceps: 2])
        program.scheduleMode = .weekdays
        press.prescribedSets = 2
        XCTAssertEqual(VolumeCalculator.plannedWeeklySets(for: pullDay), [.chest: 4, .triceps: 2, .upperBack: 4, .biceps: 2])
    }

    private func makeContext() throws -> ModelContext {
        ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func makePlan() throws -> (ModelContext, WorkoutTemplate, TemplateExercise) {
        let context = try makeContext()
        let program = WorkoutProgram(name: "Split")
        let template = WorkoutTemplate(name: "Push", category: "Chest", order: 0)
        context.insert(program)
        context.insert(template)
        template.program = program
        let press = template.addExercise(named: "Flat Bench Press", primary: .chest, context: context)
        press.prescribedSets = 3
        press.minReps = 8
        press.maxReps = 12
        press.startingWeight = 100
        press.weightIncrement = 5
        press.setupNote = "Rack 3"
        return (context, template, press)
    }
}
