import Foundation

enum DeloadWeekGenerator {
    enum Scope {
        case week, lift
    }

    struct Week: Codable, Equatable {
        let start: Date
        let end: Date

        func contains(_ date: Date) -> Bool { start <= date && date < end }
    }

    static let loadReduction = 0.10
    static let targetRIRRange = 3...4

    static func week(startingAt date: Date, calendar: Calendar) -> Week? {
        calendar.date(byAdding: .day, value: 7, to: date).map { Week(start: date, end: $0) }
    }

    static func prescription(for regular: Prescription, after previous: PerformedSession?,
                             scope: Scope, barbell: BarbellLoadRounding? = nil) -> Prescription {
        var target = regular
        if scope == .week {
            target.sets = regular.sets.map { $0 / 2 + $0 % 2 }
        }
        if regular.mode.usesReps {
            let load = previous.map { ProgressionEngine.workingLoad($0, p: regular) } ?? regular.startingWeight ?? 0
            if load.isFinite, load >= 0 {
                let reduced = load * (1 - loadReduction)
                target.startingWeight = barbell.map { $0.closest(to: reduced, below: load) ?? load } ?? reduced
            }
            target.targetRIRRange = targetRIRRange
        }
        return target
    }
}
