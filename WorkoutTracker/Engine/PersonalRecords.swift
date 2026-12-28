import Foundation

enum PersonalRecords {
    static let repCounts = 1...15

    enum Kind: Hashable {
        case estimatedMax
        case loadAtReps(Int)
        case volume

        var title: String {
            switch self {
            case .estimatedMax: return "e1RM PR"
            case .loadAtReps(let reps): return "\(reps)-rep PR"
            case .volume: return "Volume PR"
            }
        }
    }

    struct Record: Equatable {
        let setID: UUID
        let kind: Kind
        let value: Double
    }

    struct Attempt {
        let id: UUID
        let load: Double?
        let reps: Int?
        var isCompleted = true
        var isWarmup = false
        var isSkipped = false

        fileprivate var measurement: Measurement? {
            guard isCompleted, !isWarmup, !isSkipped,
                  let load, load.isFinite, load > 0, let reps, reps > 0 else { return nil }
            return Measurement(load: load, reps: reps)
        }
    }

    fileprivate struct Measurement {
        let load: Double
        let reps: Int

        var estimatedMax: Double? { ExerciseHistory.estimatedOneRepMax(weight: load, reps: reps) }
        var volume: Double { load * Double(reps) }
    }

    struct Baseline {
        private(set) var estimatedMax: Double?
        private(set) var loadsByReps: [Int: Double] = [:]
        private(set) var volume: Double?

        mutating func include(_ attempts: [Attempt]) {
            var workoutVolume = 0.0
            for measurement in attempts.compactMap(\.measurement) {
                if let estimate = measurement.estimatedMax {
                    estimatedMax = max(estimatedMax ?? estimate, estimate)
                }
                if repCounts.contains(measurement.reps) {
                    loadsByReps[measurement.reps] = max(loadsByReps[measurement.reps] ?? measurement.load,
                                                        measurement.load)
                }
                workoutVolume += measurement.volume
            }
            if workoutVolume.isFinite, workoutVolume > 0 {
                volume = max(volume ?? workoutVolume, workoutVolume)
            }
        }
    }

    struct Result {
        let records: [Record]
        let workoutVolume: Double?
    }

    struct Highlight {
        let session: WorkoutSession
        let exerciseName: String
        let kind: Kind
        let value: Double
    }

    fileprivate struct Scope: Hashable {
        let templateID: UUID
        let mode: TrackingMode
        let movement: String?
    }

    /// Visit each eligible log once. Sessions with the same start time share the same earlier baseline.
    static func latest(for exercise: TemplateExercise, before cutoff: Date) -> Highlight? {
        let logsByDate = Dictionary(grouping: exercise.logs.filter {
            $0.participatesInPersonalRecords && $0.session?.isCompleted == true
                && ($0.session?.startedAt ?? .distantFuture) < cutoff
        }, by: { $0.session?.startedAt ?? $0.date })
        var baselines: [Scope: Baseline] = [:]
        var latest: Highlight?

        for date in logsByDate.keys.sorted() {
            var attemptsOnDate: [(Scope, [Attempt])] = []
            for log in logsByDate[date, default: []].sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                guard let scope = log.recordScope, let session = log.session else { continue }
                let attempts = log.recordAttempts
                attemptsOnDate.append((scope, attempts))
                let result = detect(attempts, against: baselines[scope, default: Baseline()])
                if let record = result.records.last(where: { $0.kind == .estimatedMax }) ?? result.records.last {
                    let value = record.kind == .volume ? result.workoutVolume ?? record.value : record.value
                    latest = Highlight(session: session, exerciseName: log.exerciseNameSnapshot,
                                       kind: record.kind, value: value)
                }
            }
            for (scope, attempts) in attemptsOnDate {
                baselines[scope, default: Baseline()].include(attempts)
            }
        }
        return latest
    }

    /// Attempts are in completion order. The first measurement of each kind establishes its baseline.
    static func detect(_ attempts: [Attempt], against baseline: Baseline) -> Result {
        var bestEstimate = baseline.estimatedMax
        var bestLoads = baseline.loadsByReps
        var workoutVolume = 0.0
        var crossedVolumeRecord = false
        var records: [Record] = []

        for attempt in attempts {
            guard let measurement = attempt.measurement else { continue }
            if let estimate = measurement.estimatedMax, let best = bestEstimate, estimate > best {
                records.append(.init(setID: attempt.id, kind: .estimatedMax, value: estimate))
                bestEstimate = estimate
            }
            if let best = bestLoads[measurement.reps], measurement.load > best {
                records.append(.init(setID: attempt.id, kind: .loadAtReps(measurement.reps), value: measurement.load))
                bestLoads[measurement.reps] = measurement.load
            }
            workoutVolume += measurement.volume
            if let best = baseline.volume, workoutVolume.isFinite, workoutVolume > best, !crossedVolumeRecord {
                records.append(.init(setID: attempt.id, kind: .volume, value: workoutVolume))
                crossedVolumeRecord = true
            }
        }
        return Result(records: records, workoutVolume: workoutVolume.isFinite && workoutVolume > 0 ? workoutVolume : nil)
    }
}

extension ExerciseLog {
    var recordMovement: String? { libraryExerciseID ?? libraryEntry?.id }

    var participatesInPersonalRecords: Bool {
        trackingMode.usesLoad && !skipped && !isDeloading && isReadinessAdjusted != true
    }

    var recordAttempts: [PersonalRecords.Attempt] {
        guard participatesInPersonalRecords else { return [] }
        return setsInCompletionOrder.map {
            .init(id: $0.id, load: $0.weight, reps: $0.reps, isCompleted: $0.isCompleted,
                  isWarmup: $0.isWarmup, isSkipped: $0.isSkipped)
        }
    }

    var setsInCompletionOrder: [SetLog] {
        sets.sorted { lhs, rhs in
            let firstOrder = lhs.completionOrder ?? 0
            let secondOrder = rhs.completionOrder ?? 0
            return firstOrder == secondOrder ? lhs.index < rhs.index : firstOrder < secondOrder
        }
    }

    var nextSetCompletionOrder: Int { min(sets.compactMap(\.completionOrder).max() ?? 0, Int.max - 1) + 1 }

    fileprivate var recordScope: PersonalRecords.Scope? {
        guard let templateID = session?.template?.id else { return nil }
        return .init(templateID: templateID, mode: trackingMode, movement: recordMovement)
    }

    func recordBaseline(before date: Date) -> PersonalRecords.Baseline {
        var baseline = PersonalRecords.Baseline()
        guard let exercise = templateExercise, let scope = recordScope else { return baseline }
        for log in exercise.completedLogs(before: date) where log.recordScope == scope {
            baseline.include(log.recordAttempts)
        }
        return baseline
    }
}
