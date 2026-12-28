import Foundation

enum VolumeAdjuster {
    enum Reason: Equatable {
        case easyWithLowPump, jointPain, lingeringSoreness

        var setChange: Int { self == .easyWithLowPump ? 1 : -1 }

        var label: String {
            switch self {
            case .easyWithLowPump: return "Low pump, easy workload, no joint pain"
            case .jointPain: return "Joint pain reported"
            case .lingeringSoreness: return "High soreness at a repeat workout"
            }
        }
    }

    struct Exercise {
        let id: UUID
        let primary: MuscleGroup?
        var secondary: [MuscleGroup] = []
        let sets: Int

        var fractions: [MuscleGroup: Double] { VolumeCalculator.muscleFractions(primary: primary, secondary: secondary) }
    }

    struct Change: Equatable, Identifiable {
        let id: UUID
        let muscle: MuscleGroup
        let oldSets: Int
        let newSets: Int
        let reason: Reason
    }

    static func reason(for feedback: [ExerciseFeedback], isStillSore: Bool) -> Reason? {
        if feedback.contains(where: { $0.jointPain == .some || $0.jointPain == .bad }) { return .jointPain }
        if isStillSore { return .lingeringSoreness }
        let complete = feedback.filter(\.isComplete)
        // Unanswered questions are neutral. An increase needs one full signal and no conflicting answers.
        guard !complete.isEmpty, feedback.allSatisfy({ answer in
            (answer.pump == nil || answer.pump == .low) && (answer.workload == nil || answer.workload == .easy)
        }) else { return nil }
        return .easyWithLowPump
    }

    static func suggest(for exercises: [Exercise], feedback: [MuscleGroup: [ExerciseFeedback]],
                        soreMuscles: Set<MuscleGroup> = [], bands: [String: ClosedRange<Int>] = [:]) -> [Change] {
        let signals = VolumeCalculator.muscles.compactMap { muscle in
            reason(for: feedback[muscle, default: []], isStillSore: soreMuscles.contains(muscle)).map { (muscle, $0) }
        }.sorted { $0.1.setChange < $1.1.setChange }
        let reducing = Set(signals.filter { $0.1.setChange < 0 }.map(\.0))
        var totals: [MuscleGroup: Double] = [:]
        for exercise in exercises {
            for (muscle, fraction) in exercise.fractions {
                totals[muscle, default: 0] += Double(exercise.sets) * fraction
            }
        }

        var changes: [Change] = []
        for (muscle, reason) in signals {
            let delta = reason.setChange
            let target = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
            let projected = totals[muscle, default: 0] + Double(delta)
            // One template set contributes a full set to its primary muscle. Hold if that
            // step would leave the band; a step from outside back toward the band is always allowed.
            guard delta < 0 ? projected >= Double(target.lowerBound) : projected <= Double(target.upperBound) else { continue }
            let candidates = exercises.filter { exercise in
                guard exercise.primary == muscle, exercise.sets > 0,
                      delta < 0 ? exercise.sets > 1 : exercise.sets < Int.max else { return false }
                return exercise.fractions.allSatisfy { secondary, fraction in
                    if secondary == muscle { return true }
                    if delta > 0 && reducing.contains(secondary) { return false }
                    let current = totals[secondary, default: 0]
                    let secondaryBand = bands[secondary.rawValue] ?? VolumeCalculator.defaultTarget
                    // Allow incidental volume only if it does not push the secondary farther outside its band.
                    return (min(current, Double(secondaryBand.lowerBound))...max(current, Double(secondaryBand.upperBound)))
                        .contains(current + Double(delta) * fraction)
                }
            }
            guard let exercise = candidates.min(by: { $0.fractions.count < $1.fractions.count }) else { continue }
            changes.append(Change(id: exercise.id, muscle: muscle, oldSets: exercise.sets,
                                  newSets: exercise.sets + delta, reason: reason))
            for (affected, fraction) in exercise.fractions {
                totals[affected, default: 0] += Double(delta) * fraction
            }
        }
        return changes
    }
}
