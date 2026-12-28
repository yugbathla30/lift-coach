import Foundation

enum PlateauDetector {
    struct Plateau: Equatable {
        let suggestedRepRange: ClosedRange<Int>
        let variation: String?
        var microDeloadReduction: Double { DeloadWeekGenerator.loadReduction }
    }

    static let exposureCount = 3

    static func detect(in history: [PerformedSession], repRange: ClosedRange<Int>?,
                       variation: String? = nil) -> Plateau? {
        let training = history.filter { !$0.isDeload && !$0.sets.isEmpty }
            .sorted { $0.date > $1.date }
        let recent = training.prefix(exposureCount).compactMap(\.estimatedOneRepMax)
        guard recent.count == exposureCount, let recentBest = recent.max(),
              let earlierBest = training.dropFirst(exposureCount).compactMap(\.estimatedOneRepMax).max(),
              recentBest <= earlierBest else { return nil }

        // Adding load and restarting at the bottom of the rep range lowers the estimate but is progress.
        let tops = training.map(\.topSet)
        if let recentTop = tops.prefix(exposureCount).max(by: { ($0.load, $0.reps) < ($1.load, $1.reps) }),
           let earlierTop = tops.dropFirst(exposureCount).max(by: { ($0.load, $0.reps) < ($1.load, $1.reps) }),
           (recentTop.load, recentTop.reps) > (earlierTop.load, earlierTop.reps) { return nil }

        let alternateRange = (repRange?.upperBound ?? 8) < 10 ? 10...12 : 6...8
        return Plateau(suggestedRepRange: alternateRange, variation: variation)
    }
}
