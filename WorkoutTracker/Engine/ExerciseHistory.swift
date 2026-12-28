import Foundation

/// Per-session summary used for history lists and charts.
struct SessionSummary: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let exerciseName: String?
    let mode: TrackingMode
    let completedSets: Int
    let weights: [Double]
    let reps: [Int]
    let rirs: [Int]
    let topWeight: Double?
    let totalReps: Int
    let averageRIR: Double?
    let volume: Double
    let estimatedOneRepMax: Double?
    let totalDurationSeconds: Int
    let totalDistance: Double
    /// False when another movement was done in this slot, so its loads don’t count as this lift’s best.
    var isCurrentMovement = true

    var setsDescription: String {
        switch mode {
        case .weightReps, .bodyweightReps:
            return zip(weights, reps)
                .map { w, r in w > 0 ? "\(w.formatted())×\(r)" : "\(r)" }
                .joined(separator: ", ")
        case .duration:
            return "\(completedSets) × \(DurationFormat.string(totalDurationSeconds / max(1, completedSets)))"
        case .cardio:
            var s = DurationFormat.string(totalDurationSeconds)
            if totalDistance > 0 { s += " · \(totalDistance.formatted()) km" }
            return s
        }
    }
}

/// Everything the UI needs about one exercise slot: history, totals, last performance, next target.
struct ExerciseProgress {
    let sessions: [SessionSummary]          // newest first
    let recommendation: Recommendation

    private var currentMovement: [SessionSummary] { sessions.filter(\.isCurrentMovement) }
    var previous: SessionSummary? { sessions.first }
    var totalCompletedSets: Int { sessions.reduce(0) { $0 + $1.completedSets } }
    var totalVolume: Double { sessions.reduce(0) { $0 + $1.volume } }
    var heaviestWeight: Double? { currentMovement.compactMap(\.topWeight).max() }
    var bestEstimated1RM: Double? { currentMovement.compactMap(\.estimatedOneRepMax).max() }
    var weightHistory: [(Date, Double)] { currentMovement.reversed().compactMap { s in s.topWeight.map { (s.date, $0) } } }
    var repHistory: [(Date, Int)] { sessions.reversed().map { ($0.date, $0.totalReps) } }
    var rirHistory: [(Date, Double)] { sessions.reversed().compactMap { s in s.averageRIR.map { (s.date, $0) } } }
}

enum ExerciseHistory {

    static func summarize(_ session: PerformedSession, id: UUID = UUID(), mode: TrackingMode,
                          exerciseName: String? = nil) -> SessionSummary {
        let sets = session.sets
        let weights = sets.map { $0.weight ?? 0 }
        let reps = sets.map { $0.reps ?? 0 }   // aligned with weights
        let rirs = sets.compactMap(\.rir)
        let volume = sets.reduce(0.0) { $0 + ($1.weight ?? 0) * Double($1.reps ?? 0) }

        return SessionSummary(
            id: id, date: session.date, exerciseName: exerciseName, mode: mode,
            completedSets: sets.count,
            weights: weights, reps: reps, rirs: rirs,
            topWeight: mode.usesLoad ? weights.max().flatMap { $0 > 0 ? $0 : nil } : nil,
            totalReps: reps.reduce(0, +),
            averageRIR: rirs.isEmpty ? nil : Double(rirs.reduce(0, +)) / Double(rirs.count),
            volume: volume,
            estimatedOneRepMax: session.estimatedOneRepMax,
            totalDurationSeconds: sets.compactMap(\.durationSeconds).reduce(0, +),
            totalDistance: sets.compactMap(\.distance).reduce(0, +)
        )
    }

    // Epley estimate, limited to loaded sets of 1–12 reps.
    static func estimatedOneRepMax(weight: Double?, reps: Int?) -> Double? {
        guard let weight, weight > 0, let reps, (1...12).contains(reps) else { return nil }
        let estimate = weight * (1 + Double(reps) / 30)
        return estimate.isFinite ? estimate : nil
    }
}

// MARK: - SwiftData adapters

extension SetLog {
    var performedSet: PerformedSet {
        PerformedSet(weight: weight, reps: reps, rir: rir, durationSeconds: durationSeconds, distance: distance,
                     isIntensifier: [.drop, .myoRep, .lengthenedPartial].contains(setType))
    }
}

extension ExerciseLog {
    /// Completed working sets as an engine value. Returns nil for skipped/empty logs.
    var performedSession: PerformedSession? {
        guard !skipped else { return nil }
        let sets = completedWorkingSets.map(\.performedSet)
        return sets.isEmpty ? nil : PerformedSession(date: session?.startedAt ?? date, sets: sets, isDeload: isDeloading)
    }
}

extension TemplateExercise {
    /// Logs from completed sessions only, newest first. With `cutoff`, only sessions that started before it
    /// (used when viewing or back-filling a past date in the calendar).
    func completedLogs(before cutoff: Date?) -> [ExerciseLog] {
        logs.filter { log in
            guard let s = log.session, s.isCompleted, !log.skipped else { return false }
            if let cutoff { return s.startedAt < cutoff }
            return true
        }
        .sorted {
            let first = $0.session?.startedAt ?? $0.date
            let second = $1.session?.startedAt ?? $1.date
            return first == second ? $0.order > $1.order : first > second
        }
    }

    var completedLogs: [ExerciseLog] { completedLogs(before: nil) }

    func liftPerformances(before cutoff: Date, limit: Int = .max) -> [PerformedSession] {
        guard trackingMode.usesReps else { return [] }
        let regular = completedLogs(before: cutoff).filter {
            $0.matchesMovement(of: self) && !$0.isDeloading && $0.isReadinessAdjusted != true
        }
        let workouts = Dictionary(grouping: regular) { $0.session?.id }
        var seen: Set<UUID?> = []
        var performances: [PerformedSession] = []
        // Logs are newest first, so a limited request reads the sets of only the workouts it needs.
        for log in regular where performances.count < limit && seen.insert(log.session?.id).inserted {
            let logs = workouts[log.session?.id] ?? []
            let sets = logs.sorted { $0.order < $1.order }.flatMap { $0.completedWorkingSets.map(\.performedSet) }
            guard !sets.isEmpty, let date = log.session?.startedAt else { continue }
            performances.append(PerformedSession(date: date, sets: sets))
        }
        return performances
    }

    func progress(before cutoff: Date?) -> ExerciseProgress {
        let sessions = completedLogs(before: cutoff).compactMap { log in
            log.performedSession.map { performed -> SessionSummary in
                var summary = ExerciseHistory.summarize(performed, id: log.id, mode: log.trackingMode,
                                                        exerciseName: log.exerciseNameSnapshot)
                summary.isCurrentMovement = log.matchesMovement(of: self)
                return summary
            }
        }
        return ExerciseProgress(sessions: sessions, recommendation: snapshot(before: cutoff).recommendation)
    }

    var progress: ExerciseProgress { progress(before: nil) }

    /// Picks the last two regular exposures in one pass for progression and readiness.
    func snapshot(before cutoff: Date?, using target: Prescription? = nil,
                  deload: DeloadWeekGenerator.Scope? = nil, calendar: Calendar = .current) -> ExerciseSnapshot {
        // A session made easier by a check-in says little about progress, so use it only when there is nothing else.
        let unadjusted = logs.filter { $0.isReadinessAdjusted != true }
        let hasUnadjusted = unadjusted.contains { log in
            guard let s = log.session, s.isCompleted, !log.isDeloading, log.matchesMovement(of: self),
                  log.performedSession != nil else { return false }
            return cutoff.map { s.startedAt < $0 } ?? true
        }
        var recent: [(id: UUID, performance: PerformedSession)] = []
        for log in hasUnadjusted ? unadjusted : logs {
            guard let s = log.session, s.isCompleted, !log.skipped, !log.isDeloading,
                  log.matchesMovement(of: self) else { continue }
            if let cutoff, s.startedAt >= cutoff { continue }
            if recent.count == 2, let oldest = recent.last, s.startedAt < oldest.performance.date { continue }
            guard let performed = log.performedSession else { continue }
            if let index = recent.firstIndex(where: { $0.id == s.id }) {
                recent[index].performance.sets += performed.sets
            } else {
                recent.append((s.id, performed))
                recent.sort { $0.performance.date > $1.performance.date }
                if recent.count > 2 { recent.removeLast() }
            }
        }
        var history = recent.map(\.performance)
        for index in history.indices {
            history[index].setGoal = prescription(on: history[index].date, calendar: calendar).sets
        }
        return ExerciseSnapshot(
            previous: latestPerformance(before: cutoff).map { ExerciseHistory.summarize($0, mode: trackingMode) },
            previousPerformance: history.first,
            recommendation: recommendation(from: history, for: target ?? prescription, deload: deload)
        )
    }

    /// What was actually done last time, including a session made easier by a check-in.
    private func latestPerformance(before cutoff: Date?) -> PerformedSession? {
        let regular = completedLogs(before: cutoff).filter { !$0.isDeloading && $0.matchesMovement(of: self) }
        guard let latest = regular.first(where: { $0.performedSession != nil }),
              var performed = latest.performedSession else { return nil }
        performed.sets = regular.filter { $0.session?.id == latest.session?.id }
            .sorted { $0.order < $1.order }.flatMap { $0.performedSession?.sets ?? [] }
        return performed
    }

    private func recommendation(from history: [PerformedSession], for prescription: Prescription,
                                deload: DeloadWeekGenerator.Scope? = nil) -> Recommendation {
        let unit = WeightFormat.unit
        let barbell = usesBarbell && (!history.isEmpty || deload != nil)
            ? BarbellLoadRounding(plates: PlateSettings().calculator, kilogramsPerUnit: PlateSettings.kilogramsPerUnit(unit))
            : nil
        return ProgressionEngine.recommend(for: prescription, history: history, weightUnit: unit,
                                           barbell: barbell, deload: deload)
    }
}

struct ExerciseSnapshot {
    let previous: SessionSummary?
    let previousPerformance: PerformedSession?
    let recommendation: Recommendation
}
