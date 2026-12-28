import XCTest
@testable import WorkoutTracker

final class FatigueMonitorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let rested = ReadinessCheckIn(sleepHours: 8, energy: 4, soreness: 1)
    private let fatigued = ReadinessCheckIn(sleepHours: 5.5, energy: 2, soreness: 4)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func date(daysAgo: Double) -> Date { now.addingTimeInterval(-daysAgo * 86_400) }

    private func sample(_ checkIn: ReadinessCheckIn, daysAgo: Double) -> FatigueMonitor.ReadinessSample {
        .init(date: date(daysAgo: daysAgo), checkIn: checkIn)
    }

    private func lift(_ name: String, current: Double) -> FatigueMonitor.Lift {
        let exposures: [(Double, Double, Bool)] = [
            (1, current, false), (8, 100, false), (15, 98, false), (22, 97, false),
            (3, 200, true), (0, 50, true), (29, 120, false)
        ]
        return .init(name: name, history: exposures.map { days, weight, deload in
            .init(date: date(daysAgo: days), sets: [.init(weight: weight, reps: 6)], isDeload: deload)
        })
    }

    private func assess(readiness: [FatigueMonitor.ReadinessSample] = [], lifts: [FatigueMonitor.Lift] = [],
                        lastDeload: Date? = nil, firstTraining: Date? = nil,
                        interval: Int = FatigueMonitor.defaultIntervalWeeks) -> FatigueMonitor.Assessment {
        FatigueMonitor.assess(readiness: readiness, lifts: lifts, lastDeloadEnd: lastDeload,
                             firstTraining: firstTraining, on: now, calendar: calendar, intervalWeeks: interval)
    }

    func testADecliningSevenDayReadinessTrendAndTwoDropsReachHighFatigue() {
        let checkIns = [sample(rested, daysAgo: 6), sample(rested, daysAgo: 3),
                        sample(.init(sleepHours: 8, energy: 3, soreness: 4), daysAgo: 0)]
        let assessment = assess(readiness: checkIns,
                                lifts: [lift("Bench", current: 95), lift("Row", current: 94), lift("Squat", current: 95.01)])
        XCTAssertEqual(assessment.readinessPoints, 1)
        XCTAssertEqual(assessment.decliningLifts, 2)
        XCTAssertEqual(assessment.score, 3)
        XCTAssertTrue(assessment.recommendsDeload)
    }

    func testDuplicateNamesAndInsufficientHistoryDoNotSatisfyTheTwoLiftSignal() {
        let bench = lift("Bench", current: 90)
        let partial = FatigueMonitor.Lift(name: "Row", history: Array(bench.history.prefix(3)))
        let assessment = assess(lifts: [bench, lift(" bench ", current: 92), partial])
        XCTAssertEqual(assessment.decliningLifts, 1)
        XCTAssertEqual(assessment.score, 0)
        XCTAssertFalse(assessment.recommendsDeload)
    }

    func testReadinessUsesSeparateDaysInTheTrailingWindow() {
        let samples = [sample(fatigued, daysAgo: 7), sample(fatigued, daysAgo: 0.1),
                       sample(rested, daysAgo: 0), sample(fatigued, daysAgo: -1)]
        XCTAssertEqual(assess(readiness: samples).readinessPoints, 0)
        XCTAssertEqual(assess(readiness: [sample(fatigued, daysAgo: 6), sample(fatigued, daysAgo: 0)])
            .readinessPoints, 2)
    }

    func testIntervalAloneCanRecommendAndUsesTheLatestDeloadEnd() {
        XCTAssertFalse(assess().recommendsDeload)
        XCTAssertFalse(assess(firstTraining: date(daysAgo: 41.99)).recommendsDeload)
        let due = assess(firstTraining: date(daysAgo: 42))
        XCTAssertTrue(due.intervalReached)
        XCTAssertTrue(due.recommendsDeload)
        XCTAssertEqual(due.weeksSinceDeload, 6)

        let earlierDeload = date(daysAgo: 21)
        XCTAssertFalse(assess(lastDeload: earlierDeload, firstTraining: date(daysAgo: 91)).recommendsDeload)
        XCTAssertTrue(assess(lastDeload: earlierDeload, interval: 3).recommendsDeload)
    }

    func testACompletedDeloadClearsReadinessAndDropsThatPredateIt() {
        let assessment = assess(readiness: [sample(fatigued, daysAgo: 3), sample(fatigued, daysAgo: 1)],
                                lifts: [lift("Bench", current: 90), lift("Row", current: 90)], lastDeload: now)
        XCTAssertEqual(assessment.score, 0)
        XCTAssertEqual(assessment.weeksSinceDeload, 0)
        XCTAssertFalse(assessment.recommendsDeload)
    }
}
