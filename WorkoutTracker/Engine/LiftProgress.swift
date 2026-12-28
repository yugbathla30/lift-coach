import Foundation

struct LiftProgress {
    enum Metric: String, Identifiable {
        case topLoad = "Top load"
        case repsAtWeight = "Reps at weight"
        case estimatedMax = "Estimated 1RM"
        case bestReps = "Best reps"
        case longestHold = "Longest hold"
        case cardioTime = "Cardio time"
        case distance = "Distance"

        var id: Self { self }

        static func options(for mode: TrackingMode) -> [Self] {
            switch mode {
            case .weightReps: return [.estimatedMax, .topLoad, .repsAtWeight]
            case .bodyweightReps: return [.bestReps, .estimatedMax]
            case .duration: return [.longestHold]
            case .cardio: return [.cardioTime, .distance]
            }
        }

        func value(in set: SetLog, at weight: Double?) -> Double? {
            switch self {
            case .topLoad: return set.recordedWeight
            case .repsAtWeight:
                guard let weight, set.recordedWeight == weight else { return nil }
                return set.recordedReps.map(Double.init)
            case .estimatedMax:
                return ExerciseHistory.estimatedOneRepMax(weight: set.recordedWeight, reps: set.recordedReps)
            case .bestReps: return set.recordedReps.map(Double.init)
            case .longestHold, .cardioTime: return set.recordedDuration.map(Double.init)
            case .distance: return set.recordedDistance
            }
        }
    }

    private struct Entry {
        let session: WorkoutSession
        let log: ExerciseLog
    }

    struct Point: Identifiable {
        let id: UUID
        let session: WorkoutSession
        let exerciseName: String
        let movement: String?
        let sets: [SetLog]
        let value: Double?
        let recordSetID: UUID?

        var date: Date { session.startedAt }
        var isRecord: Bool { recordSetID != nil }
    }

    private let entries: [Entry]
    private let movement: String?
    private let currentMode: TrackingMode
    let modes: [TrackingMode]

    init(exercise: TemplateExercise) {
        movement = exercise.libraryExerciseID ?? exercise.libraryEntry?.id
        currentMode = exercise.trackingMode
        let templateID = exercise.template?.id
        let entries = exercise.logs.compactMap { log -> Entry? in
            guard let templateID, let session = log.session, session.isCompleted,
                  session.template?.id == templateID else { return nil }
            return Entry(session: session, log: log)
        }
        self.entries = entries
        let loggedModes = Set(entries.map { $0.log.trackingMode })
        modes = [exercise.trackingMode] + TrackingMode.allCases.filter {
            $0 != exercise.trackingMode && loggedModes.contains($0)
        }
    }

    var recordedWeights: [Double] {
        let loads = entries.lazy.filter { $0.log.trackingMode == .weightReps && !$0.log.skipped }
            .flatMap { $0.log.completedWorkingSets }
            .compactMap(\.recordedWeight)
        return Set(loads).sorted(by: >)
    }

    var workoutDates: ClosedRange<Date>? {
        let dates = entries.map { $0.session.startedAt }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        return first...last
    }

    func repRecords(for mode: TrackingMode) -> [Int: Double] {
        var best = PersonalRecords.Baseline()
        for entry in entries where entry.log.trackingMode == mode && entry.log.recordMovement == movement {
            best.include(entry.log.recordAttempts)
        }
        return best.loadsByReps
    }

    struct RelativeStrengthPoint: Identifiable {
        let id: UUID
        let date: Date
        let ratio: Double
    }

    func relativeStrength(bodyweights: [BodyweightEntry], kilogramsPerUnit: Double) -> [RelativeStrengthPoint] {
        let weights = bodyweights.filter { $0.kilograms.isFinite && $0.kilograms > 0 }.sorted { $0.day < $1.day }
        guard !weights.isEmpty else { return [] }
        var latest: BodyweightEntry?
        var index = weights.startIndex
        return points(for: .topLoad, mode: currentMode).compactMap { point in
            guard point.movement == movement else { return nil }
            let day = PlanDay.key(for: point.date, calendar: TrainingWeek.calendar)
            while index < weights.endIndex && weights[index].day <= day {
                latest = weights[index]
                index += 1
            }
            let load = point.sets.lazy.filter { !$0.isWarmup && !$0.isSkipped && ($0.recordedReps ?? 0) > 0 }
                .compactMap(\.recordedWeight).max()
            guard let load, load > 0, let latest else { return nil }
            let ratio = load * kilogramsPerUnit / latest.kilograms
            guard ratio.isFinite, ratio > 0 else { return nil }
            return RelativeStrengthPoint(id: point.id, date: point.date, ratio: ratio)
        }
    }

    func points(for metric: Metric, mode: TrackingMode, weight: Double? = nil) -> [Point] {
        let matching = entries.filter { $0.log.trackingMode == mode }
        let grouped = Dictionary(grouping: matching) { $0.session.startedAt }
        var points: [Point] = []
        var earlierBest: [String: Double] = [:]
        for date in grouped.keys.sorted() {
            // Workouts with the same start timestamp share the same earlier baseline.
            var bestThroughDate = earlierBest
            let ordered = (grouped[date] ?? []).sorted {
                if $0.session.id == $1.session.id { return $0.log.order < $1.log.order }
                return $0.session.id.uuidString < $1.session.id.uuidString
            }
            for entry in ordered {
                let movement = entry.log.recordMovement
                let movementKey = movement ?? ""
                let orderedSets = metric == .estimatedMax ? entry.log.setsInCompletionOrder : entry.log.orderedSets
                let sets = entry.log.skipped ? [] : orderedSets.filter { $0.isCompleted && !$0.isSkipped }
                var bestSet: (id: UUID, value: Double)?
                for set in sets where !set.isWarmup {
                    if let value = metric.value(in: set, at: weight),
                       bestSet.map({ value > $0.value }) ?? true {
                        bestSet = (set.id, value)
                    }
                }
                let recordSetID: UUID?
                if let bestSet, metric != .estimatedMax || entry.log.participatesInPersonalRecords {
                    recordSetID = earlierBest[movementKey].map { bestSet.value > $0 } == true ? bestSet.id : nil
                    bestThroughDate[movementKey] = max(bestThroughDate[movementKey] ?? bestSet.value, bestSet.value)
                } else {
                    recordSetID = nil
                }
                points.append(Point(id: entry.log.id, session: entry.session, exerciseName: entry.log.exerciseNameSnapshot,
                                    movement: movement, sets: sets.sorted { $0.index < $1.index },
                                    value: bestSet?.value, recordSetID: recordSetID))
            }
            earlierBest = bestThroughDate
        }
        return points
    }
}
