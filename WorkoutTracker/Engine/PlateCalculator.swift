import Foundation

/// Adapts the kilogram plate inventory to the unit used by the workout.
struct BarbellLoadRounding {
    let plates: PlateCalculator
    let kilogramsPerUnit: Double

    func closest(to weight: Double, below upperBound: Double = .infinity) -> Double? {
        guard kilogramsPerUnit.isFinite, kilogramsPerUnit > 0 else { return nil }
        return plates.closest(to: weight * kilogramsPerUnit, below: upperBound * kilogramsPerUnit)
            .map { $0.totalWeight / kilogramsPerUnit }
    }
}

struct PlateCalculator {
    static let defaultBarWeight = 20.0
    static let defaultPlatePairs = [25.0, 20, 15, 10, 5, 2.5, 1.25]

    struct Loading: Equatable {
        let totalWeight: Double
        let platesPerSide: [Double]
    }

    let barWeight: Double
    private let stacksByGrams: [Int: [Int]]

    /// Each entry in `platePairs` is one pair, with the weight of one plate in kilograms.
    init(barWeight: Double = Self.defaultBarWeight, platePairs: [Double] = Self.defaultPlatePairs) {
        self.barWeight = barWeight
        var stacks: [Int: [Int]] = [0: []]
        for plate in platePairs.compactMap(Self.plateGrams).sorted(by: >) {
            let withoutPlate = stacks
            for (weight, stack) in withoutPlate {
                let (loaded, overflow) = weight.addingReportingOverflow(plate)
                guard !overflow else { continue }
                let candidate = stack + [plate]
                if let existing = stacks[loaded],
                   existing.count < candidate.count ||
                   (existing.count == candidate.count && !existing.lexicographicallyPrecedes(candidate)) {
                    continue
                }
                stacks[loaded] = candidate
            }
        }
        stacksByGrams = stacks
    }

    /// Chooses the nearest symmetric load, breaking ties toward the lighter bar.
    func closest(to target: Double, below upperBound: Double = .infinity) -> Loading? {
        guard barWeight.isFinite, barWeight > 0, target.isFinite, target >= 0 else { return nil }
        var best: Loading?
        for (weight, stack) in stacksByGrams {
            let total = barWeight + Double(weight) / 500
            guard total < upperBound else { continue }
            if let best {
                let difference = abs(total - target)
                let bestDifference = abs(best.totalWeight - target)
                guard difference < bestDifference || (difference == bestDifference && total < best.totalWeight) else {
                    continue
                }
            }
            best = Loading(totalWeight: total, platesPerSide: stack.map { Double($0) / 1000 })
        }
        return best
    }

    static func normalizedPlateWeight(_ kilograms: Double) -> Double? {
        plateGrams(kilograms).map { Double($0) / 1000 }
    }

    private static func plateGrams(_ kilograms: Double) -> Int? {
        guard let grams = Int(exactly: (kilograms * 1000).rounded()), grams > 0 else { return nil }
        return grams
    }
}
