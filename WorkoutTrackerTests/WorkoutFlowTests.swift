import XCTest
@testable import WorkoutTracker

final class WorkoutFlowTests: XCTestCase {
    func testPairAlternatesAndRestsAfterEachRound() throws {
        let group = UUID()
        var exercises = [exercise([0, 1], group: group), exercise([0, 1], group: group)]
        let a = exercises[0].id
        let b = exercises[1].id

        try assertFlow(&exercises, matches: [(a, 0, nil), (b, 0, b), (a, 1, nil), (b, 1, b)])
    }

    func testGiantSetKeepsRoundsAlignedWithSkippedAndMissingSlots() throws {
        let group = UUID()
        var exercises = [exercise([0, 1, 2], group: group), exercise([0, 2], group: group),
                         exercise([0, 1], group: group)]
        let a = exercises[0].id
        let b = exercises[1].id
        let c = exercises[2].id
        exercises[1].sets[1].state = .skipped

        try assertFlow(&exercises, matches: [
            (a, 0, nil), (b, 0, nil), (c, 0, c), (a, 1, nil), (c, 1, c), (a, 2, a)
        ])
    }

    func testSkippingRemainingMemberStartsRestOnlyWhenTheRoundHasCompletedWork() {
        let group = UUID()
        var exercises = [exercise([0, 1], group: group), exercise([0, 1], group: group)]
        exercises[0].sets[0].state = .completed
        exercises[1].sets[0].state = .skipped
        exercises[1].sets[1].state = .skipped

        let skipped = Set(exercises[1].sets.map(\.id))
        XCTAssertEqual(WorkoutFlow.restExercise(afterResolving: skipped, in: exercises), exercises[0].id)
        XCTAssertEqual(WorkoutFlow.next(in: exercises)?.target.id, exercises[0].sets[1].id)

        exercises[0].sets[1].state = .skipped
        XCTAssertNil(WorkoutFlow.restExercise(afterResolving: [exercises[0].sets[1].id], in: exercises))
        XCTAssertNil(WorkoutFlow.next(in: exercises))
    }

    func testWarmupsStayOutsideRoundsAndStandaloneCardioHasNoRest() throws {
        let group = UUID()
        var exercises = [exercise([-1, 0], group: group, warmups: [-1]),
                         exercise([-1, 0], group: group, warmups: [-1]),
                         exercise([0], rests: false)]
        let a = exercises[0].id
        let b = exercises[1].id
        let cardio = exercises[2].id

        try assertFlow(&exercises, matches: [(a, -1, nil), (b, -1, nil), (a, 0, nil), (b, 0, b), (cardio, 0, nil)])
    }

    func testManualSelectionPrioritizesOneSetThenResumesItsBlock() throws {
        let group = UUID()
        var exercises = [exercise([0, 1]), exercise([0], group: group), exercise([0], group: group), exercise([0])]
        let a = exercises[0].id
        let b = exercises[1].id
        let c = exercises[2].id
        let d = exercises[3].id
        XCTAssertEqual(WorkoutFlow.next(in: exercises)?.exerciseID, a)

        let selected = try XCTUnwrap(WorkoutFlow.next(in: exercises, preference: .exercise(c)))
        XCTAssertEqual(selected.exerciseID, c)
        try complete(selected, in: &exercises)
        XCTAssertNil(WorkoutFlow.restExercise(afterResolving: [selected.target.id], in: exercises))

        let remaining = try XCTUnwrap(WorkoutFlow.next(in: exercises, preference: .block(c)))
        XCTAssertEqual(remaining.exerciseID, b)
        try complete(remaining, in: &exercises)
        XCTAssertEqual(WorkoutFlow.restExercise(afterResolving: [remaining.target.id], in: exercises), b)
        XCTAssertEqual(WorkoutFlow.next(in: exercises, preference: .block(c))?.exerciseID, d)
    }

    func testSeparatedGroupIDsBehaveAsIndependentExercises() throws {
        let group = UUID()
        var exercises = [exercise([0, 1], group: group), exercise([0]), exercise([0], group: group)]
        let a = exercises[0].id
        let b = exercises[1].id
        let c = exercises[2].id

        try assertFlow(&exercises, matches: [(a, 0, a), (a, 1, a), (b, 0, b), (c, 0, c)])
        XCTAssertNil(WorkoutFlow.next(in: []))
    }

    private func exercise(_ indices: [Int], group: UUID? = nil, rests: Bool = true,
                          warmups: Set<Int> = []) -> WorkoutFlow.Exercise {
        WorkoutFlow.Exercise(id: UUID(), supersetGroup: group, restsAfterSets: rests, sets: indices.map {
            WorkoutFlow.Target(id: UUID(), index: $0, isWarmup: warmups.contains($0), state: .pending)
        })
    }

    private func complete(_ step: WorkoutFlow.Step, in exercises: inout [WorkoutFlow.Exercise]) throws {
        let exercise = try XCTUnwrap(exercises.firstIndex { $0.id == step.exerciseID })
        let set = try XCTUnwrap(exercises[exercise].sets.firstIndex { $0.id == step.target.id })
        exercises[exercise].sets[set].state = .completed
    }

    private func assertFlow(_ exercises: inout [WorkoutFlow.Exercise], matches expected: [(UUID, Int, UUID?)],
                            file: StaticString = #filePath, line: UInt = #line) throws {
        for (exercise, index, rest) in expected {
            let next = try XCTUnwrap(WorkoutFlow.next(in: exercises), file: file, line: line)
            XCTAssertEqual(next.exerciseID, exercise, file: file, line: line)
            XCTAssertEqual(next.target.index, index, file: file, line: line)
            try complete(next, in: &exercises)
            let source = WorkoutFlow.restExercise(afterResolving: [next.target.id], in: exercises)
            XCTAssertEqual(source, rest, file: file, line: line)
        }
        XCTAssertNil(WorkoutFlow.next(in: exercises), file: file, line: line)
    }
}
