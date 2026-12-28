import XCTest
@testable import WorkoutTracker

final class ProgressionEngineTests: XCTestCase {

    private let bench = Prescription(mode: .weightReps, sets: 3, minReps: 8, maxReps: 12,
                                     startingWeight: 60, weightIncrement: 2.5)
    private let coachedBench = Prescription(mode: .weightReps, sets: 3, minReps: 8, maxReps: 10,
                                            startingWeight: 60, weightIncrement: 2.5, targetRIRRange: 2...3)

    private func session(_ sets: [(Double?, Int, Int?)], daysAgo: Double = 0) -> PerformedSession {
        PerformedSession(date: Date().addingTimeInterval(-daysAgo * 86_400),
                         sets: sets.map { PerformedSet(weight: $0.0, reps: $0.1, rir: $0.2) })
    }

    func testUnconfiguredNeedsSetup() {
        let p = Prescription(mode: .weightReps)
        XCTAssertEqual(ProgressionEngine.recommend(for: p, history: []).kind, .needsSetup)
    }

    func testFirstSessionUsesUserStartingWeight() {
        let r = ProgressionEngine.recommend(for: bench, history: [])
        XCTAssertEqual(r.kind, .firstSession)
        XCTAssertEqual(r.weight, 60)
        XCTAssertEqual(r.targetReps, 8)
    }

    func testTopOfRangeIncreasesLoad() {
        let r = ProgressionEngine.recommend(for: bench, history: [session([(60, 12, 2), (60, 12, 1), (60, 12, 1)])])
        XCTAssertEqual(r.kind, .increaseLoad)
        XCTAssertEqual(r.weight, 62.5)
        XCTAssertEqual(r.targetReps, 8)
    }

    func testHighRIRDoublesJump() {
        let r = ProgressionEngine.recommend(for: bench, history: [session([(60, 12, 4), (60, 12, 5), (60, 12, 4)])])
        XCTAssertEqual(r.weight, 65)
    }

    func testCoachedProgressionIncreasesOneIncrementWithRecordedEvidence() {
        let last = session([(60, 10, 2), (60, 10, 2), (60, 10, 2)])
        let r = ProgressionEngine.recommend(for: coachedBench, history: [last])
        XCTAssertEqual(r.kind, .increaseLoad)
        XCTAssertEqual(r.weight, 62.5)
        XCTAssertEqual(r.targetReps, 8)
        let step = 2.5.formatted(.number.precision(.fractionLength(0...3)))
        XCTAssertEqual(r.message, "+\(step) kg: 10/10/10 @ RIR 2 last time")

        let easy = session([(60, 10, 5), (60, 10, 4), (60, 10, 5)])
        XCTAssertEqual(ProgressionEngine.recommend(for: coachedBench, history: [easy]).weight, 62.5)
    }

    func testOneSetBelowTargetRIRHoldsAtTopEvenWithHighAverageRIR() {
        let r = ProgressionEngine.recommend(for: coachedBench, history: [
            session([(60, 10, 5), (60, 10, 5), (60, 10, 1)]),
            session([(60, 10, 5), (60, 10, 5), (60, 10, 1)], daysAgo: 7),
        ])
        XCTAssertEqual(r.kind, .repeatTarget)
        XCTAssertEqual(r.weight, 60)
        XCTAssertEqual(r.targetReps, 10)
        XCTAssertTrue(r.message.contains("10/10/10 @ RIR 5/5/1"))
    }

    func testMissingRIRUsesRepsAndKeepsRecordedRIRAlignedWithSets() {
        let unlogged = ProgressionEngine.recommend(for: coachedBench, history: [session([(60, 10, nil), (60, 10, nil), (60, 10, nil)])])
        XCTAssertEqual(unlogged.kind, .increaseLoad)
        XCTAssertTrue(unlogged.message.hasSuffix("10/10/10 last time"))

        let partial = ProgressionEngine.recommend(for: coachedBench, history: [session([(60, 10, 2), (60, 10, nil), (60, 10, 4)])])
        XCTAssertEqual(partial.kind, .increaseLoad)
        XCTAssertTrue(partial.message.hasSuffix("10/10/10 @ RIR 2/—/4 last time"))

        let belowTarget = ProgressionEngine.recommend(for: coachedBench, history: [session([(60, 10, 1), (60, 10, nil), (60, 10, 4)])])
        XCTAssertEqual(belowTarget.kind, .repeatTarget)
    }

    func testMissingOrExtraWorkingSetsAffectProgression() {
        let partial = session([(60, 10, 3), (60, 10, 3)])
        let incomplete = ProgressionEngine.recommend(for: coachedBench, history: [partial, partial])
        XCTAssertEqual(incomplete.kind, .repeatTarget)
        let extra = ProgressionEngine.recommend(for: coachedBench, history: [session([(60, 10, 3), (60, 10, 3), (60, 10, 3), (60, 9, 3)])])
        XCTAssertEqual(extra.kind, .addReps)
        XCTAssertEqual(extra.weight, 60)
    }

    func testMixedWorkingLoadsProgressFromTheLoadDemonstratedAcrossSets() {
        let last = session([(65, 10, 2), (60, 10, 3), (62.5, 10, 3)])
        let r = ProgressionEngine.recommend(for: coachedBench, history: [last])
        XCTAssertEqual(r.kind, .increaseLoad)
        XCTAssertEqual(r.weight, 62.5)
    }

    func testBodyweightProgressionUsesZeroAddedLoadForUnweightedSets() {
        var pullup = Prescription(mode: .bodyweightReps, sets: 3, minReps: 8, maxReps: 10, targetRIRRange: 1...3)
        let last = session([(nil, 10, 2), (0, 10, 2), (nil, 10, 2)])
        let unweighted = ProgressionEngine.recommend(for: pullup, history: [last])
        XCTAssertEqual(unweighted.kind, .topOfRangeNoIncrement)
        XCTAssertEqual(unweighted.weight, 0)

        pullup.weightIncrement = 2.5
        let weighted = ProgressionEngine.recommend(for: pullup, history: [last])
        XCTAssertEqual(weighted.kind, .increaseLoad)
        XCTAssertEqual(weighted.weight, 2.5)

        let miss = session([(nil, 7, 0), (nil, 6, 0), (nil, 6, 0)])
        XCTAssertEqual(ProgressionEngine.recommend(for: pullup, history: [miss, miss]).kind, .repeatTarget)
    }

    func testIsolationCanProgressFromTheTopOfTheRangeAtRIRZero() {
        let curl = Prescription(mode: .weightReps, sets: 2, minReps: 8, maxReps: 12, startingWeight: 8,
                                weightIncrement: 2, targetRIRRange: 0...2)
        let last = session([(8, 12, 0), (8, 12, 0)])
        let r = ProgressionEngine.recommend(for: curl, history: [last])
        XCTAssertEqual(r.kind, .increaseLoad)
        XCTAssertEqual(r.weight, 10)
    }

    func testBarbellProgressionUsesAvailablePlatesAndReportsActualIncrease() {
        let last = session([(60, 10, 2), (60, 10, 2), (60, 10, 2)])
        let barbell = BarbellLoadRounding(plates: PlateCalculator(platePairs: [20, 2.5]), kilogramsPerUnit: 1)
        let hold = ProgressionEngine.recommend(for: coachedBench, history: [last], barbell: barbell)
        XCTAssertEqual(hold.kind, .repeatTarget, "A tie goes to the lighter bar")
        XCTAssertEqual(hold.weight, 60)

        var p = coachedBench
        p.weightIncrement = 3
        let load = ProgressionEngine.recommend(for: p, history: [last], barbell: barbell)
        XCTAssertEqual(load.weight, 65)
        XCTAssertTrue(load.message.hasPrefix("+5 kg"))
    }

    func testInRangeAddsReps() {
        let r = ProgressionEngine.recommend(for: bench, history: [session([(60, 10, 2), (60, 9, 1), (60, 9, 1)])])
        XCTAssertEqual(r.kind, .addReps)
        XCTAssertEqual(r.weight, 60)
        XCTAssertEqual(r.targetReps, 10)
    }

    func testTwoMissesKeepTheStandardTargetWithoutAnExplicitDeload() {
        let miss1 = session([(65, 6, 0), (65, 5, 0), (65, 5, 0)], daysAgo: 7)
        let miss2 = session([(65, 6, 0), (65, 5, 0), (65, 5, 0)])   // no more reps than last time = stalled
        let r = ProgressionEngine.recommend(for: bench, history: [miss2, miss1])
        XCTAssertEqual(r.kind, .repeatTarget)
        XCTAssertEqual(r.weight, 65)
    }

    func testExplicitDeloadRespectsAvailablePlatesAndIsExcludedFromProgression() {
        let regular = session([(65, 8, 2), (65, 8, 2), (65, 8, 2)], daysAgo: 7)
        let barbell = BarbellLoadRounding(plates: PlateCalculator(platePairs: [20, 2.5]), kilogramsPerUnit: 1)
        let deload = ProgressionEngine.recommend(for: coachedBench, history: [regular], barbell: barbell, deload: .lift)
        XCTAssertEqual(deload.kind, .deload)
        XCTAssertEqual(deload.weight, 60)

        var lighter = session([(60, 9, 3), (60, 8, 3), (60, 8, 3)])
        lighter.isDeload = true
        let resumed = ProgressionEngine.recommend(for: coachedBench, history: [lighter, regular], barbell: barbell)
        XCTAssertEqual(resumed.kind, .addReps)
        XCTAssertEqual(resumed.weight, 65)
        XCTAssertEqual(resumed.targetReps, 9)
    }

    func testMixedLoadsDoNotCauseAnAutomaticDeload() {
        let miss = session([(65, 5, 0), (60, 7, 0), (60, 7, 0)])
        let older = session([(60, 7, 0), (60, 7, 0), (60, 7, 0)], daysAgo: 7)
        let r = ProgressionEngine.recommend(for: coachedBench, history: [miss, older])
        XCTAssertEqual(r.kind, .repeatTarget)
        XCTAssertEqual(r.weight, 60)
    }

    func testImprovingBelowFloorDoesNotDeload() {
        // Normal set-to-set fatigue (9, 8, 7) that is better than last time (8, 7, 6) must not deload.
        let p = Prescription(mode: .weightReps, sets: 3, minReps: 8, maxReps: 12, startingWeight: 10, weightIncrement: 10)
        let older = session([(10, 8, 1), (10, 7, 1), (10, 6, 1)], daysAgo: 7)
        let newer = session([(10, 9, 1), (10, 8, 1), (10, 7, 1)])
        let r = ProgressionEngine.recommend(for: p, history: [newer, older])
        XCTAssertEqual(r.kind, .repeatTarget)
        XCTAssertEqual(r.weight, 10)
    }

    func testSingleMissRepeats() {
        let r = ProgressionEngine.recommend(for: bench, history: [session([(65, 7, 0), (65, 6, 0), (65, 8, 1)])])
        XCTAssertEqual(r.kind, .repeatTarget)
        XCTAssertEqual(r.weight, 65)
    }

    func testCardioUsesDurationAndDistance() {
        let p = Prescription(mode: .cardio, targetDurationSeconds: 1200, durationIncrementSeconds: 120)
        let last = PerformedSession(date: Date(), sets: [PerformedSet(durationSeconds: 1200, distance: 3.1)])
        let r = ProgressionEngine.recommend(for: p, history: [last])
        XCTAssertEqual(r.kind, .cardioProgress)
        XCTAssertEqual(r.durationSeconds, 1320)
        XCTAssertEqual(r.distance, 3.1)
        XCTAssertNil(r.weight)
    }

    func testPlankProgressesDuration() {
        let p = Prescription(mode: .duration, sets: 3, targetDurationSeconds: 45, durationIncrementSeconds: 5)
        let last = PerformedSession(date: Date(), sets: Array(repeating: PerformedSet(durationSeconds: 45), count: 3))
        XCTAssertEqual(ProgressionEngine.recommend(for: p, history: [last]).durationSeconds, 50)
    }
}
