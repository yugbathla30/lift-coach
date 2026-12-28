import Foundation

struct WeeklyTrainingSummary {
    enum Period: String, CaseIterable, Identifiable {
        case lastSevenDays = "Last 7 days"
        case previousWeek = "Last week"
        case lastFourWeeks = "Last 4 full weeks"
        case lastTwelveWeeks = "Last 12 full weeks"

        var id: Self { self }

        var daysPerBucket: Int {
            switch self {
            case .lastSevenDays, .previousWeek: return 1
            case .lastFourWeeks, .lastTwelveWeeks: return 7
            }
        }

        private var days: Int {
            switch self {
            case .lastSevenDays, .previousWeek: return 7
            case .lastFourWeeks: return 28
            case .lastTwelveWeeks: return 84
            }
        }

        func interval(around date: Date, calendar: Calendar) -> DateInterval {
            let today = calendar.startOfDay(for: date)
            let end: Date
            if self == .lastSevenDays {
                end = calendar.dateInterval(of: .day, for: date)?.end ?? today
            } else {
                let weekday = calendar.component(.weekday, from: date)
                let sinceMonday = (weekday + 5) % 7
                end = calendar.date(byAdding: .day, value: -sinceMonday, to: today) ?? today
            }
            let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
            return DateInterval(start: calendar.startOfDay(for: start), end: calendar.startOfDay(for: end))
        }

        func comparison(for interval: DateInterval, calendar: Calendar) -> DateInterval {
            let end = interval.start
            let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
            return DateInterval(start: calendar.startOfDay(for: start), end: end)
        }
    }

    enum Metric: String, CaseIterable, Identifiable {
        case workouts = "Workouts"
        case sets = "Working sets"
        case volume = "Lifting volume"
        case cardio = "Cardio time"

        var id: Self { self }

        func value(in bucket: Bucket) -> Double? {
            switch self {
            case .workouts: return Double(bucket.workouts)
            case .sets: return Double(bucket.workingSets)
            case .volume: return bucket.volume
            case .cardio: return bucket.cardioSeconds
            }
        }
    }

    struct Bucket: Identifiable {
        let interval: DateInterval
        var sessions: [WorkoutSession] = []
        var workingSets = 0
        fileprivate var liftingVolume = Measurement()
        fileprivate var cardioTime = Measurement()

        var id: Date { date }
        var date: Date { interval.start }
        var workouts: Int { sessions.count }
        var volume: Double? { liftingVolume.value }
        var cardioSeconds: Double? { cardioTime.value }

        mutating func append(_ bucket: Bucket) {
            sessions.append(contentsOf: bucket.sessions)
            workingSets += bucket.workingSets
            liftingVolume.merge(bucket.liftingVolume)
            cardioTime.merge(bucket.cardioTime)
        }
    }

    // An inactive measure totals zero. If there were sets for the measure and
    // all are missing data, there is no value to plot.
    fileprivate struct Measurement {
        private var hasSets = false
        private var recordedTotal: Double?
        var value: Double? { hasSets ? recordedTotal : 0 }

        mutating func record(_ value: Double?) {
            hasSets = true
            if let value, value.isFinite {
                recordedTotal = (recordedTotal ?? 0) + value
            }
        }

        mutating func merge(_ other: Measurement) {
            if other.hasSets { record(other.recordedTotal) }
        }
    }

    struct MuscleTotal: Identifiable {
        struct Contribution: Identifiable {
            let name: String
            let sets: Int
            var id: String { name }
        }

        let muscle: MuscleGroup?
        let exercises: [Contribution]
        var id: MuscleGroup? { muscle }
        var name: String { muscle?.displayName ?? "Unassigned" }
        var sets: Int { exercises.reduce(0) { $0 + $1.sets } }
    }

    let days: [Bucket]
    let total: Bucket
    let muscleTotals: [MuscleTotal]

    var trainingDays: Int { days.filter { $0.workouts > 0 }.count }
    var workoutCount: Int { total.workouts }

    init(sessions: [WorkoutSession], interval: DateInterval, calendar: Calendar) {
        let completed = sessions.filter {
            $0.isCompleted && $0.startedAt >= interval.start && $0.startedAt < interval.end
        }.sorted { $0.startedAt < $1.startedAt }
        let workoutsByDay = Dictionary(grouping: completed) { calendar.startOfDay(for: $0.startedAt) }
        var setsByMuscle: [MuscleGroup?: [String: Int]] = [:]
        var daily: [Bucket] = []
        var sum = Bucket(interval: interval)
        var date = interval.start
        while date < interval.end, let end = calendar.dateInterval(of: .day, for: date)?.end {
            var day = Bucket(interval: DateInterval(start: date, end: end), sessions: workoutsByDay[date] ?? [])
            for workout in day.sessions {
                for exercise in workout.exerciseLogs where !exercise.skipped {
                    let sets = exercise.completedWorkingSets
                    guard !sets.isEmpty else { continue }
                    if exercise.trackingMode == .cardio {
                        for set in sets {
                            day.cardioTime.record(set.recordedDuration.map(Double.init))
                        }
                        continue
                    }
                    day.workingSets += sets.count
                    let tag = exercise.templateExercise
                    let muscle = workout.template.flatMap { template in
                        tag?.template?.id == template.id ? tag?.primaryMuscle : nil
                    }
                    setsByMuscle[muscle, default: [:]][exercise.exerciseNameSnapshot, default: 0] += sets.count
                    for set in sets where exercise.trackingMode == .weightReps
                        || (exercise.trackingMode == .bodyweightReps && set.weight != nil) {
                        let volume = set.recordedWeight.flatMap { load in set.recordedReps.map { load * Double($0) } }
                        day.liftingVolume.record(volume)
                    }
                }
            }
            daily.append(day)
            sum.append(day)
            date = end
        }

        days = daily
        total = sum
        let muscles: [MuscleTotal] = setsByMuscle.map { muscle, byExercise in
            let contributions = byExercise.map { MuscleTotal.Contribution(name: $0.key, sets: $0.value) }
            let entries = contributions.sorted { a, b in
                a.sets == b.sets ? a.name < b.name : a.sets > b.sets
            }
            return MuscleTotal(muscle: muscle, exercises: entries)
        }
        muscleTotals = muscles.sorted { a, b in
            a.sets == b.sets ? a.name < b.name : a.sets > b.sets
        }
    }

    func buckets(for period: Period) -> [Bucket] {
        if period.daysPerBucket == 1 { return days }
        return stride(from: 0, to: days.count, by: period.daysPerBucket).map { start in
            let end = min(start + period.daysPerBucket, days.count)
            let week = DateInterval(start: days[start].date, end: days[end - 1].interval.end)
            var bucket = Bucket(interval: week)
            for day in days[start..<end] { bucket.append(day) }
            return bucket
        }
    }
}
