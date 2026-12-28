import Foundation

enum FatigueMonitor {
    struct ReadinessSample {
        let date: Date
        let checkIn: ReadinessCheckIn
    }

    struct Lift {
        let name: String
        let history: [PerformedSession]
    }

    struct Assessment {
        let readinessPoints: Int
        let decliningLifts: Int
        let weeksSinceDeload: Int?
        let intervalWeeks: Int

        var intervalReached: Bool { weeksSinceDeload.map { $0 >= intervalWeeks } ?? false }

        var score: Int {
            let performancePoints = decliningLifts >= 2 ? 2 : 0
            let approachingInterval = weeksSinceDeload.map { $0 > 0 && $0 >= intervalWeeks - 2 } ?? false
            let timePoints = intervalReached ? 2 : (approachingInterval ? 1 : 0)
            return readinessPoints + performancePoints + timePoints
        }

        var recommendsDeload: Bool { intervalReached || score >= 3 }
    }

    static let defaultIntervalWeeks = 6
    static let referenceExposureCount = 3
    static let readinessDays = 7

    static func assess(readiness: [ReadinessSample], lifts: [Lift], lastDeloadEnd: Date?,
                       firstTraining: Date?, on date: Date, calendar: Calendar,
                       intervalWeeks: Int = defaultIntervalWeeks) -> Assessment {
        let recovery = lastDeloadEnd.flatMap { $0 <= date ? $0 : nil }
        let baseline = recovery ?? firstTraining.flatMap { $0 <= date ? $0 : nil }
        let weeks = baseline.flatMap {
            calendar.dateComponents([.day], from: $0, to: date).day.map { $0 / 7 }
        }
        let decliningLifts = Set(lifts.filter {
            isDeclining($0.history, since: recovery, on: date)
        }.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }).count
        return Assessment(
            readinessPoints: readinessPoints(readiness, since: recovery, on: date, calendar: calendar),
            decliningLifts: decliningLifts,
            weeksSinceDeload: weeks,
            intervalWeeks: max(1, intervalWeeks)
        )
    }

    private static func readinessPoints(_ samples: [ReadinessSample], since recovery: Date?,
                                        on date: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: date)
        let start = calendar.date(byAdding: .day, value: 1 - readinessDays, to: today) ?? today
        var seenDays: Set<Date> = []
        let symptoms = samples.sorted { $0.date > $1.date }.compactMap { sample -> Int? in
            guard sample.date >= start, sample.date <= date,
                  recovery.map({ sample.date >= $0 }) ?? true,
                  seenDays.insert(calendar.startOfDay(for: sample.date)).inserted else { return nil }
            let sleepAndEnergy: Int
            switch ReadinessAdvisor.reason(for: sample.checkIn) {
            case .both: sleepAndEnergy = 2
            case .shortSleep, .lowEnergy: sleepAndEnergy = 1
            case nil: sleepAndEnergy = 0
            }
            return sleepAndEnergy + (sample.checkIn.soreness >= 4 ? 1 : 0)
        }
        guard symptoms.count >= 2, let latest = symptoms.first else { return 0 }
        let mean = Double(symptoms.reduce(0, +)) / Double(symptoms.count)
        if mean >= 2 { return 2 }
        return mean >= 1 || Double(latest) > mean ? 1 : 0
    }

    private static func isDeclining(_ history: [PerformedSession], since recovery: Date?, on date: Date) -> Bool {
        let recent = history.filter { !$0.isDeload && !$0.sets.isEmpty && $0.date <= date }
            .sorted { $0.date > $1.date }.prefix(referenceExposureCount + 1)
        guard let latest = recent.first, recovery.map({ latest.date >= $0 }) ?? true,
              let estimate = latest.estimatedOneRepMax else { return false }
        let baseline = recent.dropFirst().compactMap(\.estimatedOneRepMax)
        guard baseline.count == referenceExposureCount, let best = baseline.max() else { return false }
        // Fewer reps right after a load increase are expected, not a sign of fatigue.
        let earlierTopLoad = recent.dropFirst().map(\.topSet.load).max() ?? 0
        return latest.topSet.load <= earlierTopLoad && estimate <= (best * 0.95).nextUp
    }
}
