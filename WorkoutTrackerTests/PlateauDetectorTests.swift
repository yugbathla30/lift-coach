import XCTest
@testable import WorkoutTracker

final class PlateauDetectorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func exposure(daysAgo: Double, weight: Double?, reps: Int = 6, isDeload: Bool = false) -> PerformedSession {
        .init(date: now.addingTimeInterval(-daysAgo * 86_400),
              sets: [.init(weight: weight, reps: reps)], isDeload: isDeload)
    }

    func testThreeExposuresThatMatchOrTrailTheEstablishedBestYieldSuggestions() throws {
        let history = [
            exposure(daysAgo: 30, weight: 100), exposure(daysAgo: 0, weight: 100),
            exposure(daysAgo: 14, weight: 95), exposure(daysAgo: 7, weight: 99),
            exposure(daysAgo: 21, weight: 98)
        ]
        let plateau = try XCTUnwrap(PlateauDetector.detect(in: history, repRange: 6...8, variation: "Dumbbell bench press"))
        XCTAssertEqual(plateau.suggestedRepRange, 10...12)
        XCTAssertEqual(plateau.variation, "Dumbbell bench press")
        XCTAssertEqual(plateau.microDeloadReduction, 0.10)

        let withoutLibrary = try XCTUnwrap(PlateauDetector.detect(in: history, repRange: 10...12))
        XCTAssertEqual(withoutLibrary.suggestedRepRange, 6...8)
        XCTAssertNil(withoutLibrary.variation)
    }

    func testBestSetInAnyOfTheThreeExposuresCanBreakThePlateau() {
        var improved = exposure(daysAgo: 7, weight: 90)
        improved.sets.append(.init(weight: 95, reps: 9))
        let history = [
            exposure(daysAgo: 0, weight: 95), improved,
            exposure(daysAgo: 14, weight: 95), exposure(daysAgo: 21, weight: 100)
        ]
        XCTAssertNil(PlateauDetector.detect(in: history, repRange: 6...8))
    }

    func testDeloadsAndEmptyExposuresDoNotCountTowardTheWindowOrBest() {
        let regular = [0.0, 7, 14, 21].map { exposure(daysAgo: $0, weight: 100) }
        let extras = [
            exposure(daysAgo: 3, weight: 110, isDeload: true),
            PerformedSession(date: now.addingTimeInterval(-86_400), sets: [])
        ]
        XCTAssertNotNil(PlateauDetector.detect(in: regular + extras, repRange: 6...8))
        XCTAssertNil(PlateauDetector.detect(in: Array(regular.prefix(3)) + extras, repRange: 6...8))
    }

    func testAnExposureWithoutAnEstimateCannotEstablishAPlateau() {
        let regular = [7.0, 14, 21, 28].map { exposure(daysAgo: $0, weight: 100) }
        XCTAssertNil(PlateauDetector.detect(in: regular + [exposure(daysAgo: 0, weight: 90, reps: 13)], repRange: 6...8))
        XCTAssertNil(PlateauDetector.detect(in: regular + [exposure(daysAgo: 0, weight: nil)], repRange: 6...8))
    }
}
