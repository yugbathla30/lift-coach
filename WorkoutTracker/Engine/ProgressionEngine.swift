import Foundation

// Pure value types + logic: no SwiftData, no UI. Fully unit-testable.

struct Prescription: Equatable {
    var mode: TrackingMode
    var sets: Int?
    var minReps: Int?
    var maxReps: Int?
    var startingWeight: Double?
    var weightIncrement: Double?
    var targetDurationSeconds: Int?
    var durationIncrementSeconds: Int?
    var targetDistance: Double?
    var targetRIRRange: ClosedRange<Int>?

    static let selectableRIR = 0...5

    static func defaultRIRRange(isCompound: Bool) -> ClosedRange<Int> {
        isCompound ? 1...3 : 0...2
    }

    var repRange: ClosedRange<Int>? {
        guard let minReps, let maxReps, minReps > 0, maxReps >= minReps else { return nil }
        return minReps...maxReps
    }

    var isConfigured: Bool {
        // Cardio is a single continuous entry, so it does not need a set count.
        if mode == .cardio { return (targetDurationSeconds ?? 0) > 0 }
        guard let s = sets, s > 0 else { return false }
        switch mode {
        case .weightReps:
            return repRange != nil && startingWeight != nil
        case .bodyweightReps:
            return repRange != nil
        case .duration, .cardio:
            return (targetDurationSeconds ?? 0) > 0
        }
    }
}

struct PerformedSet: Equatable {
    var weight: Double?
    var reps: Int?
    var rir: Int?
    var durationSeconds: Int?
    var distance: Double?
    /// Drop, myo-rep and lengthened-partial sets count as work but don’t set the next working load.
    var isIntensifier = false

    func load(for mode: TrackingMode) -> Double? {
        guard let weight else { return mode == .bodyweightReps ? 0 : nil }
        return weight.isFinite && weight >= 0 ? weight : nil
    }

    var recordedRIR: Int? { rir.flatMap { $0 >= 0 ? $0 : nil } }
}

/// One past performance of an exercise: completed, non-warm-up sets only.
struct PerformedSession: Equatable {
    var date: Date
    var sets: [PerformedSet]
    var isDeload = false
    /// Sets prescribed on that date, when it differs from today’s prescription.
    var setGoal: Int?

    var straightSets: [PerformedSet] {
        let straight = sets.filter { !$0.isIntensifier }
        return straight.isEmpty ? sets : straight
    }

    /// Heaviest load and the most reps done with it.
    var topSet: (load: Double, reps: Int) {
        sets.map { (load: $0.weight ?? 0, reps: $0.reps ?? 0) }.max { ($0.load, $0.reps) < ($1.load, $1.reps) } ?? (0, 0)
    }

    var estimatedOneRepMax: Double? {
        sets.compactMap { ExerciseHistory.estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max()
    }
}

struct Recommendation: Equatable {
    enum Kind: String, Equatable {
        case needsSetup, firstSession, increaseLoad, addReps, repeatTarget, deload,
             topOfRangeNoIncrement, increaseDuration, holdDuration, cardioMatch, cardioProgress
    }
    var kind: Kind
    var sets: Int?
    var weight: Double?
    var targetReps: Int?
    var repRange: ClosedRange<Int>?
    var durationSeconds: Int?
    var distance: Double?
    var message: String
}

enum ProgressionEngine {

    /// - Parameter history: newest first.
    static func recommend(for p: Prescription, history: [PerformedSession], weightUnit: String = "kg",
                          barbell: BarbellLoadRounding? = nil,
                          deload: DeloadWeekGenerator.Scope? = nil) -> Recommendation {
        guard p.isConfigured else {
            return Recommendation(kind: .needsSetup, message: "Set sets, reps and starting values to get recommendations.")
        }
        let regular = history.filter { !$0.isDeload && !$0.sets.isEmpty }
        let target = deload.map {
            DeloadWeekGenerator.prescription(for: p, after: regular.first, scope: $0, barbell: barbell)
        } ?? p
        let training = deload == nil ? regular : []
        var recommendation: Recommendation
        switch p.mode {
        case .weightReps, .bodyweightReps:
            recommendation = strength(target, training, weightUnit: weightUnit, barbell: barbell)
        case .duration:
            recommendation = timed(target, training)
        case .cardio:
            recommendation = cardio(target, training)
        }
        if let deload {
            let label = deload == .week ? "Deload week" : "One-session deload"
            recommendation.kind = .deload
            recommendation.message = target.targetRIRRange.map {
                "\(label) · Aim for RIR \($0.lowerBound)–\($0.upperBound)."
            } ?? "\(label)."
        }
        return recommendation
    }

    // MARK: Strength – double progression with RIR awareness

    private enum Outcome { case hitTop, inRange, missed }

    private static func outcome(_ working: [PerformedSet], of session: PerformedSession, p: Prescription) -> Outcome {
        // Judge the session by the sets asked for that day, which may differ from today’s.
        let done = p.targetRIRRange == nil ? working.count : session.sets.count
        guard done >= session.setGoal ?? p.sets!, working.allSatisfy({
            ($0.reps ?? 0) >= p.minReps! && $0.load(for: p.mode) != nil
        }) else { return .missed }
        return working.allSatisfy { ($0.reps ?? 0) >= p.maxReps! } ? .hitTop : .inRange
    }

    static func workingLoad(_ session: PerformedSession, p: Prescription) -> Double {
        let loads = session.straightSets.compactMap { $0.load(for: p.mode) }
        // With live adjustments, the lightest load is the one demonstrated across all sets.
        return (p.targetRIRRange == nil ? loads.max() : loads.min()) ?? p.startingWeight ?? 0
    }

    private static func workingSets(_ session: PerformedSession, p: Prescription, at load: Double) -> [PerformedSet] {
        if p.targetRIRRange != nil { return session.straightSets }
        return Array(session.sets.lazy.filter { $0.load(for: p.mode) == load && $0.reps != nil }.prefix(p.sets!))
    }

    private static func strength(_ p: Prescription, _ history: [PerformedSession], weightUnit: String,
                                 barbell: BarbellLoadRounding?) -> Recommendation {
        let lo = p.minReps!, hi = p.maxReps!, sets = p.sets!
        let range = lo...hi
        let inc = p.weightIncrement.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        guard let last = history.first else {
            // Bodyweight moves start with 0 added load unless the user set one.
            let start: Double? = p.mode == .weightReps ? p.startingWeight : Optional(p.startingWeight ?? 0)
            return Recommendation(kind: .firstSession, sets: sets, weight: start, targetReps: lo,
                                  repRange: range,
                                  message: "First session: \(sets) sets of \(lo)–\(hi) reps.")
        }

        let load = workingLoad(last, p: p)
        let working = workingSets(last, p: p, at: load)
        let rirs = (p.targetRIRRange == nil ? last.sets : working).compactMap(\.recordedRIR)

        switch outcome(working, of: last, p: p) {
        case .hitTop:
            let lastTime = performanceText(working)
            if let target = p.targetRIRRange, rirs.contains(where: { $0 < target.lowerBound }) {
                return Recommendation(kind: .repeatTarget, sets: sets, weight: load, targetReps: hi,
                                      repRange: range,
                                      message: "Hold the load after \(lastTime). Aim for RIR \(target.lowerBound)–\(target.upperBound) on every set.")
            }
            guard let inc else {
                let msg = p.mode == .bodyweightReps
                    ? "All sets at \(hi) reps. Add a weight increment to progress with load, or raise the rep range."
                    : "All sets at \(hi) reps. Set a weight increment to enable load progression."
                return Recommendation(kind: .topOfRangeNoIncrement, sets: sets, weight: load, targetReps: hi,
                                      repRange: range, message: msg)
            }
            // Keep the earlier high-RIR jump for prescriptions without a target.
            let averageRIR = rirs.reduce(0.0) { $0 + Double($1) } / Double(max(1, rirs.count))
            let desired = load + (p.targetRIRRange == nil && averageRIR >= 4 ? inc * 2 : inc)
            let next = barbell?.closest(to: desired) ?? desired
            guard next.isFinite, next > load else {
                return Recommendation(kind: .repeatTarget, sets: sets, weight: load, targetReps: hi,
                                      repRange: range, message: "Hold the load after \(lastTime). No loadable increase at this increment.")
            }
            let step = next - load
            var msg = "+\(fmt(step)) \(weightUnit): \(lastTime)"
            if load > 0, step > load * 0.25 {
                msg += ". That's a large jump of \((step / load).formatted(.percent.precision(.fractionLength(0))))."
            }
            return Recommendation(kind: .increaseLoad, sets: sets, weight: next, targetReps: lo, repRange: range,
                                  message: msg)

        case .inRange:
            let minDone = working.compactMap(\.reps).min() ?? lo
            // RIR 0 on every set → hold reps rather than chase another one.
            let allToFailure = !rirs.isEmpty && rirs.allSatisfy { $0 == 0 }
                && (p.targetRIRRange == nil || rirs.count == working.count)
            let target = allToFailure ? minDone : minDone + 1
            return Recommendation(kind: .addReps, sets: sets, weight: load, targetReps: target, repRange: range,
                                  message: allToFailure
                                    ? "Same load – sets were to failure, aim to match \(target) reps with cleaner form."
                                    : "Same load – aim for \(target)+ reps on every set.")

        case .missed:
            let comparable = history.dropFirst().first.flatMap { prior -> PerformedSession? in
                guard workingLoad(prior, p: p) == load,
                      p.targetRIRRange == nil || (last.sets + prior.sets).allSatisfy({ $0.load(for: p.mode) == load })
                else { return nil }
                return prior
            }
            let improving = comparable.map { prior in
                totalReps(last, p: p, at: load) > totalReps(prior, p: p, at: load)
            } ?? false
            return Recommendation(kind: .repeatTarget, sets: sets, weight: load, targetReps: lo, repRange: range,
                                  message: improving
                                    ? "Reps are climbing at \(fmt(load)) \(weightUnit). Stay here until all \(sets) sets reach \(lo)."
                                    : "Repeat \(fmt(load)) \(weightUnit) and reach \(lo) reps on all \(sets) sets.")
        }
    }

    private static func performanceText(_ sets: [PerformedSet]) -> String {
        let reps = sets.compactMap(\.reps).map(String.init).joined(separator: "/")
        let rirs = sets.map(\.recordedRIR)
        guard let first = rirs.compactMap({ $0 }).first else { return "\(reps) last time" }
        let text = rirs.allSatisfy { $0 == first }
            ? String(first) : rirs.map { $0.map(String.init) ?? "—" }.joined(separator: "/")
        return "\(reps) @ RIR \(text) last time"
    }

    private static func totalReps(_ s: PerformedSession, p: Prescription, at load: Double) -> Double {
        s.sets.filter { $0.load(for: p.mode) == load }.reduce(0) { $0 + Double($1.reps ?? 0) }
    }

    // MARK: Timed

    private static func timed(_ p: Prescription, _ history: [PerformedSession]) -> Recommendation {
        let sets = p.sets!, target = p.targetDurationSeconds!
        guard let last = history.first else {
            return Recommendation(kind: .firstSession, sets: sets, durationSeconds: target,
                                  message: "First session: \(sets) × \(DurationFormat.string(target)).")
        }
        let durations = last.sets.compactMap(\.durationSeconds)
        let shortest = durations.min() ?? 0
        let completedAll = durations.count >= last.setGoal ?? sets && shortest >= target
        if completedAll {
            if let inc = p.durationIncrementSeconds, inc > 0 {
                let next = shortest + inc
                return Recommendation(kind: .increaseDuration, sets: sets, durationSeconds: next,
                                      message: "All sets held – go for \(DurationFormat.string(next)).")
            }
            return Recommendation(kind: .holdDuration, sets: sets, durationSeconds: shortest,
                                  message: "All sets held. Set a duration increment to progress automatically.")
        }
        return Recommendation(kind: .holdDuration, sets: sets, durationSeconds: max(target, shortest),
                              message: "Hold \(DurationFormat.string(max(target, shortest))) on all \(sets) sets.")
    }

    // MARK: Cardio

    private static func cardio(_ p: Prescription, _ history: [PerformedSession]) -> Recommendation {
        let target = p.targetDurationSeconds!
        guard let last = history.first else {
            return Recommendation(kind: .firstSession, sets: 1, durationSeconds: target, distance: p.targetDistance,
                                  message: "First session: \(DurationFormat.string(target))"
                                    + (p.targetDistance.map { ", \($0.formatted()) km" } ?? "") + ".")
        }
        let totalDuration = last.sets.compactMap(\.durationSeconds).reduce(0, +)
        let totalDistance = last.sets.compactMap(\.distance).reduce(0, +)
        let lastDistance: Double? = totalDistance > 0 ? totalDistance : nil

        if totalDuration >= target, let inc = p.durationIncrementSeconds, inc > 0 {
            let next = totalDuration + inc
            return Recommendation(kind: .cardioProgress, sets: 1, durationSeconds: next,
                                  distance: lastDistance ?? p.targetDistance,
                                  message: "Target met – extend to \(DurationFormat.string(next)).")
        }
        let duration = max(target, totalDuration)
        var msg = "Match \(DurationFormat.string(duration))"
        if let d = lastDistance { msg += " and beat \(d.formatted()) km" }
        return Recommendation(kind: .cardioMatch, sets: 1, durationSeconds: duration,
                              distance: lastDistance ?? p.targetDistance, message: msg + ".")
    }

    // MARK: Utils

    private static func fmt(_ w: Double) -> String { w.formatted(.number.precision(.fractionLength(0...3))) }
}
