enum ReadinessAdvisor {
    enum Reason: Equatable {
        case shortSleep, lowEnergy, both

        var banner: String {
            let summary: String
            switch self {
            case .shortSleep: summary = "Short sleep"
            case .lowEnergy: summary = "Low energy"
            case .both: summary = "Low sleep & energy"
            }
            return "\(summary) · Same compound load, up to 1 fewer set, no PRs."
        }
    }

    static func reason(for checkIn: ReadinessCheckIn?) -> Reason? {
        guard let checkIn else { return nil }
        switch (checkIn.sleepHours <= 6, checkIn.energy <= 2) {
        case (true, true): return .both
        case (true, false): return .shortSleep
        case (false, true): return .lowEnergy
        case (false, false): return nil
        }
    }

    /// A nil result leaves the usual progression and coaching in place.
    static func adjust(_ standard: Recommendation, for prescription: Prescription,
                       after previous: PerformedSession?, checkIn: ReadinessCheckIn?,
                       isCompound: Bool) -> Recommendation? {
        guard reason(for: checkIn) != nil, isCompound, prescription.mode != .cardio,
              let sets = standard.sets ?? prescription.sets, sets > 0 else { return nil }

        var result = standard
        result.sets = max(1, sets - 1)
        if prescription.mode.usesLoad {
            result.kind = .repeatTarget
            result.weight = previous.map { ProgressionEngine.workingLoad($0, p: prescription) } ?? standard.weight
            result.targetReps = prescription.repRange?.lowerBound ?? standard.targetReps
            result.message = "Hold load and start at the low end of your rep range."
        } else {
            result.kind = .holdDuration
            result.durationSeconds = previous?.sets.compactMap(\.durationSeconds).min() ?? standard.durationSeconds
            result.message = "Match your hold time."
        }
        return result
    }

    /// Keeps the load the lifter chose, including a manual adjustment on the previous set.
    static func nextSet(for target: SetCoach.Target, after previous: PerformedSet) -> SetCoach.Suggestion? {
        guard let weight = previous.load(for: target.mode) ?? target.weight,
              weight.isFinite, weight >= 0 else { return nil }
        return .init(weight: weight, reps: target.repRange.lowerBound, reason: "Keep today’s load.")
    }
}
