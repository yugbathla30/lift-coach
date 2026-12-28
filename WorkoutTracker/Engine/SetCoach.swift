import Foundation

enum SetCoach {
    struct Target {
        let mode: TrackingMode
        let weight: Double?
        let repRange: ClosedRange<Int>
        let rirRange: ClosedRange<Int>
        let weightIncrement: Double?
    }

    struct Suggestion: Equatable {
        let weight: Double
        let reps: Int
        let reason: String
    }

    static func suggest(for target: Target, after performed: PerformedSet,
                        barbell: BarbellLoadRounding? = nil, isDeload: Bool = false) -> Suggestion? {
        guard target.mode.usesReps, target.repRange.lowerBound > 0, target.rirRange.lowerBound >= 0,
              let reps = performed.reps, reps >= 0,
              let weight = performed.load(for: target.mode) ?? target.weight,
              weight.isFinite, weight >= 0 else { return nil }

        let floor = target.repRange.lowerBound
        let ceiling = target.repRange.upperBound
        let heldReps = min(ceiling, max(floor, reps))
        // The recorded load anchors the configured step for equipment without a plate inventory.
        let increment = target.weightIncrement.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }

        let belowRIRTarget = performed.recordedRIR.map { $0 <= target.rirRange.lowerBound - 2 } ?? false
        let deloadTooHard = isDeload && (performed.recordedRIR.map { $0 < target.rirRange.lowerBound } ?? false)
        if !deloadTooHard && (reps > ceiling || (reps == ceiling && belowRIRTarget)) {
            if isDeload {
                return Suggestion(weight: weight, reps: floor, reason: "Keep the deload target.")
            }
            let result = reps > ceiling ? "\(reps) reps exceeded the \(ceiling)-rep target."
                : "\(reps) reps at RIR \(performed.rir ?? 0) fell below target RIR."
            if let increment {
                let desired = weight + increment
                let next = barbell?.closest(to: desired) ?? desired
                if next.isFinite, next > weight {
                    return Suggestion(weight: next, reps: floor, reason: "Add load. \(result)")
                }
            }
            let limitation = increment == nil ? "Set a load increment to increase." : "No loadable increase at this increment."
            return Suggestion(weight: weight, reps: heldReps, reason: "\(result) \(limitation)")
        }

        // Reaching RIR 0 is only too hard when the target asks to stop short of it.
        let failedEarly = performed.rir == 0 && target.rirRange.lowerBound > 0 && reps < ceiling
        if reps < floor || failedEarly || deloadTooHard {
            let result: String
            if reps < floor {
                result = "\(reps) reps fell short of the \(floor)-rep target"
            } else if deloadTooHard {
                result = "\(reps) reps at RIR \(performed.rir ?? 0) fell below target RIR"
            } else {
                result = "Reached RIR 0 at \(reps) reps"
            }
            if let increment {
                let desired = max(0, weight - increment)
                let next = barbell?.closest(to: desired) ?? desired
                if next < weight, next > 0 || target.mode == .bodyweightReps {
                    return Suggestion(weight: next, reps: heldReps, reason: "\(result). Reduce load.")
                }
            }
            if deloadTooHard, let rir = performed.recordedRIR {
                let recoveredReps = max(1, min(ceiling, reps - (target.rirRange.lowerBound - rir)))
                return Suggestion(weight: weight, reps: recoveredReps, reason: "Reduce reps to reach your deload RIR.")
            }
            return Suggestion(weight: weight, reps: heldReps, reason: "\(result). Hold load.")
        }

        return Suggestion(weight: weight, reps: heldReps, reason: "Hold load and aim for \(heldReps) reps.")
    }
}
