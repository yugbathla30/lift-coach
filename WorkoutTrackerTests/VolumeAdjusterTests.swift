import XCTest
@testable import WorkoutTracker

final class VolumeAdjusterTests: XCTestCase {
    private let easy = ExerciseFeedback(pump: .low, jointPain: ExerciseFeedback.JointPain.none, workload: .easy)
    private let pain = ExerciseFeedback(jointPain: .some)

    func testOneSetAddedAcrossSeveralFeedbackEntriesForOneMuscle() throws {
        let exercise = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 12)
        let other = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 3)
        let result = VolumeAdjuster.suggest(for: [exercise, other], feedback: [.chest: [easy, easy]])
        XCTAssertEqual(result.count, 1)
        let change = try XCTUnwrap(result.first)
        XCTAssertEqual(change.id, exercise.id)
        XCTAssertEqual(change.oldSets, 12)
        XCTAssertEqual(change.newSets, 13)
        XCTAssertEqual(change.reason, .easyWithLowPump)
    }

    func testPainAndUnresolvedSorenessTakePriority() {
        XCTAssertEqual(VolumeAdjuster.reason(for: [easy, pain], isStillSore: true), .jointPain)
        XCTAssertEqual(VolumeAdjuster.reason(for: [easy], isStillSore: true), .lingeringSoreness)
        let exercise = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 11)
        XCTAssertEqual(VolumeAdjuster.suggest(for: [exercise], feedback: [.chest: [pain]]).first?.newSets, 10)
        let sore = VolumeAdjuster.suggest(for: [exercise], feedback: [:], soreMuscles: [.chest])
        XCTAssertEqual(sore.first?.newSets, 10)
        XCTAssertEqual(sore.first?.reason, .lingeringSoreness)
    }

    func testIncompleteAbsentAndConflictingFeedbackHoldVolume() {
        let incomplete = ExerciseFeedback(pump: .low, workload: .easy)
        let conflicting = ExerciseFeedback(workload: .tooMuch)
        XCTAssertNil(VolumeAdjuster.reason(for: [], isStillSore: false))
        XCTAssertNil(VolumeAdjuster.reason(for: [incomplete], isStillSore: false))
        XCTAssertNil(VolumeAdjuster.reason(for: [easy, conflicting], isStillSore: false))
    }

    func testBandBoundsAndSingleSetFloor() {
        let floor = VolumeAdjuster.Exercise(id: UUID(), primary: .lats, sets: 10)
        let ceiling = VolumeAdjuster.Exercise(id: UUID(), primary: .lats, sets: 20)
        XCTAssertTrue(VolumeAdjuster.suggest(for: [floor], feedback: [.lats: [pain]]).isEmpty)
        XCTAssertTrue(VolumeAdjuster.suggest(for: [ceiling], feedback: [.lats: [easy]]).isEmpty)

        let one = VolumeAdjuster.Exercise(id: UUID(), primary: .lats, sets: 1)
        let two = VolumeAdjuster.Exercise(id: UUID(), primary: .lats, sets: 2)
        let band = [MuscleGroup.lats.rawValue: 0...2]
        XCTAssertTrue(VolumeAdjuster.suggest(for: [one], feedback: [.lats: [pain]], bands: band).isEmpty)
        XCTAssertEqual(VolumeAdjuster.suggest(for: [two], feedback: [.lats: [pain]], bands: band).first?.newSets, 1)
    }

    func testFractionalSetsCanClipAChangeBeforeCrossingTheBand() {
        let press = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, secondary: [.triceps, .triceps], sets: 3)
        let extensionSlot = VolumeAdjuster.Exercise(id: UUID(), primary: .triceps, sets: 18)
        let changes = VolumeAdjuster.suggest(for: [press, extensionSlot], feedback: [.triceps: [easy]])
        XCTAssertTrue(changes.isEmpty, "19.5 fractional triceps sets cannot fit another primary set in a 10–20 band")
    }

    func testChoosesAnExerciseThatFitsItsSecondaryBands() {
        let press = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, secondary: [.triceps], sets: 3)
        let fly = VolumeAdjuster.Exercise(id: UUID(), primary: .chest, sets: 8)
        let extensionSlot = VolumeAdjuster.Exercise(id: UUID(), primary: .triceps, sets: 18)
        let bands = [MuscleGroup.triceps.rawValue: 10...19]
        let changes = VolumeAdjuster.suggest(for: [press, fly, extensionSlot], feedback: [.chest: [easy]], bands: bands)
        XCTAssertEqual(changes.map(\.id), [fly.id])
        XCTAssertEqual(changes.first?.newSets, 9)
    }
}
