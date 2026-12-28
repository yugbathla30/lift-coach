import Foundation

enum WarmupRamp {
    private static let percentages = [(0.50, 5), (0.70, 3), (0.85, 1)]
    static let maximumStepCount = percentages.count + 1

    struct Step: Equatable {
        let weight: Double
        let reps: Int
    }

    static func generate(for workingWeight: Double, using plates: PlateCalculator = .init()) -> [Step] {
        guard workingWeight.isFinite, plates.barWeight.isFinite, plates.barWeight > 0,
              workingWeight >= plates.barWeight else { return [] }

        var steps = [Step(weight: plates.barWeight, reps: 10)]
        var lastWeight = plates.barWeight
        for (fraction, reps) in percentages {
            guard let loading = plates.closest(to: fraction * workingWeight, below: workingWeight),
                  loading.totalWeight > lastWeight else { continue }
            steps.append(Step(weight: loading.totalWeight, reps: reps))
            lastWeight = loading.totalWeight
        }
        return steps
    }

    static func isCompoundMovement(_ name: String) -> Bool {
        let words = Set(name.lowercased().split { !$0.isLetter })
        if words.contains("curl") || words.isSuperset(of: ["straight", "arm"]) { return false }
        return !words.isDisjoint(with: ["squat", "squats", "deadlift", "press", "row", "pulldown",
                                       "pullup", "pushup", "chinup", "dip", "dips", "lunge", "lunges",
                                       "thrust", "clean", "snatch"])
            || words.isSuperset(of: ["pull", "down"])
            || (words.contains("up") || words.contains("ups")) && !words.isDisjoint(with: ["pull", "push", "chin", "step"])
    }
}
