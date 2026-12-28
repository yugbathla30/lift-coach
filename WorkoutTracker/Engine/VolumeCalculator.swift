import Foundation

enum VolumeCalculator {
    static let defaultTarget = 10...20
    static let sessionLimit = 11.0
    static let muscles = MuscleGroup.allCases.filter { $0 != .cardiovascular }

    struct Weeks: Hashable {
        let thisWeek: DateInterval
        let lastWeek: DateInterval
        let nextWeek: DateInterval

        init(containing date: Date, calendar: Calendar) {
            var calendar = calendar
            calendar.firstWeekday = Weekday.monday.rawValue
            thisWeek = calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: date, duration: 0)
            let lastMonday = calendar.date(byAdding: .day, value: -7, to: thisWeek.start) ?? thisWeek.start
            lastWeek = DateInterval(start: calendar.startOfDay(for: lastMonday), end: thisWeek.start)
            nextWeek = calendar.dateInterval(of: .weekOfYear, for: thisWeek.end)
                ?? DateInterval(start: thisWeek.end, duration: 0)
        }
    }

    struct Session {
        let id: UUID
        let startedAt: Date
        let isCompleted: Bool
        let exercises: [Exercise]
    }

    struct Exercise {
        let primaryMuscle: MuscleGroup?
        var secondaryMuscles: [MuscleGroup] = []
        var isStretchBiased = false
        var isSkipped = false
        var trackingMode: TrackingMode = .weightReps
        let sets: [LoggedSet]
    }

    struct LoggedSet {
        var isCompleted = true
        var isSkipped = false
        var type: SetType = .working
        var rir: Int?

        var countsForVolume: Bool {
            isCompleted && !isSkipped && type != .warmup && (rir ?? 0) <= 4
        }
    }

    enum TargetStatus: Equatable {
        case below, within, above
    }

    struct SessionVolume: Identifiable {
        let id: UUID
        let setsByMuscle: [MuscleGroup: Double]
        let stretchBiasedMuscles: Set<MuscleGroup>

        func sets(for muscle: MuscleGroup) -> Double { setsByMuscle[muscle, default: 0] }

        var aboveSessionLimit: [MuscleGroup: Double] {
            setsByMuscle.filter { $0.value > VolumeCalculator.sessionLimit }
        }
    }

    struct WeekVolume {
        let sessions: [SessionVolume]
        let setsByMuscle: [MuscleGroup: Double]
        let stretchBiasedMuscles: Set<MuscleGroup>

        func sets(for muscle: MuscleGroup) -> Double { setsByMuscle[muscle, default: 0] }

        func targetStatus(for muscle: MuscleGroup, target: ClosedRange<Int> = VolumeCalculator.defaultTarget) -> TargetStatus {
            let sets = sets(for: muscle)
            if sets < Double(target.lowerBound) { return .below }
            if sets > Double(target.upperBound) { return .above }
            return .within
        }

        var musclesWithoutStretchWork: Set<MuscleGroup> {
            Set(VolumeCalculator.muscles).subtracting(stretchBiasedMuscles)
        }
    }

    static func summarize(sessions: [Session], in week: DateInterval) -> WeekVolume {
        var volumes: [SessionVolume] = []
        var totals: [MuscleGroup: Double] = [:]
        var stretchBiasedMuscles: Set<MuscleGroup> = []
        for session in sessions where session.isCompleted && session.startedAt >= week.start && session.startedAt < week.end {
            let volume = summarize(session)
            volumes.append(volume)
            totals.merge(volume.setsByMuscle, uniquingKeysWith: +)
            stretchBiasedMuscles.formUnion(volume.stretchBiasedMuscles)
        }
        return WeekVolume(sessions: volumes, setsByMuscle: totals, stretchBiasedMuscles: stretchBiasedMuscles)
    }

    static func muscleFractions(primary: MuscleGroup?, secondary: [MuscleGroup]) -> [MuscleGroup: Double] {
        var fractions: [MuscleGroup: Double] = [:]
        for muscle in secondary where muscle != .cardiovascular { fractions[muscle] = 0.5 }
        if let primary, primary != .cardiovascular { fractions[primary] = 1 }
        return fractions
    }

    static func plannedWeeklySets(for template: WorkoutTemplate) -> [MuscleGroup: Double] {
        let program = template.program
        var totals: [MuscleGroup: Double] = [:]
        for day in program?.orderedTemplates ?? [template] {
            let frequency = program?.scheduleMode == .weekdays ? max(1, Set(day.weekdays).count) : 1
            for exercise in day.exercises where exercise.trackingMode != .cardio {
                guard let sets = exercise.prescribedSets, sets > 0 else { continue }
                let fractions = muscleFractions(primary: exercise.primaryMuscle, secondary: exercise.secondaryMuscles)
                for (muscle, fraction) in fractions {
                    totals[muscle, default: 0] += Double(sets) * Double(frequency) * fraction
                }
            }
        }
        return totals
    }

    private static func summarize(_ session: Session) -> SessionVolume {
        var totals: [MuscleGroup: Double] = [:]
        var stretchBiasedMuscles: Set<MuscleGroup> = []
        for exercise in session.exercises where !exercise.isSkipped && exercise.trackingMode != .cardio {
            let count = exercise.sets.count(where: \.countsForVolume)
            guard count > 0 else { continue }

            let fractions = muscleFractions(primary: exercise.primaryMuscle, secondary: exercise.secondaryMuscles)
            for (muscle, fraction) in fractions {
                totals[muscle, default: 0] += Double(count) * fraction
            }
            if exercise.isStretchBiased { stretchBiasedMuscles.formUnion(fractions.keys) }
        }
        return SessionVolume(id: session.id, setsByMuscle: totals, stretchBiasedMuscles: stretchBiasedMuscles)
    }
}
