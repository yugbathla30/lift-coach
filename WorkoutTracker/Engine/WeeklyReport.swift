import Foundation

struct WeeklyReport {
    struct Attendance: Equatable {
        let completed: Int
        let planned: Int
        let completedAsPlanned: Int
    }

    struct MuscleVolume: Identifiable {
        let muscle: MuscleGroup
        let sets: Double
        let target: ClosedRange<Int>
        let status: VolumeCalculator.TargetStatus
        var id: MuscleGroup { muscle }
    }

    struct Readiness: Identifiable {
        let id: UUID
        let date: Date
        let checkIn: ReadinessCheckIn
    }

    struct ReadinessAverage {
        let sleepHours: Double
        let energy: Double
        let soreness: Double

        init?(_ readings: [Readiness]) {
            guard !readings.isEmpty else { return nil }
            let count = Double(readings.count)
            sleepHours = readings.reduce(0) { $0 + $1.checkIn.sleepHours } / count
            energy = readings.reduce(0) { $0 + Double($1.checkIn.energy) } / count
            soreness = readings.reduce(0) { $0 + Double($1.checkIn.soreness) } / count
        }
    }

    struct LiftRecord: Identifiable {
        struct Key: Hashable {
            let exerciseID: UUID
            let movement: String?
            let mode: TrackingMode
            let kind: PersonalRecords.Kind
        }

        let id: Key
        let name: String
        let date: Date
        let value: Double
    }

    struct Plateau: Identifiable {
        let id: UUID
        let name: String
        let detail: PlateauDetector.Plateau
    }

    let attendance: Attendance
    let volume: [MuscleVolume]
    let records: [LiftRecord]
    let readiness: [Readiness]
    let readinessAverage: ReadinessAverage?
    let priorReadinessAverage: ReadinessAverage?
    let plateaus: [Plateau]
    let recommendations: [String]

    @MainActor
    init(weeks: VolumeCalculator.Weeks, asOf date: Date, sessions: [WorkoutSession], plans: [PlannedWorkout],
         program: WorkoutProgram?, bands: [String: ClosedRange<Int>], deloadIntervalWeeks: Int) {
        let week = weeks.thisWeek
        let cutoff = min(date, Date(timeIntervalSinceReferenceDate: week.end.timeIntervalSinceReferenceDate.nextDown))
        let completed = sessions.filter {
            $0.isCompleted && $0.startedAt >= weeks.lastWeek.start && $0.startedAt <= cutoff
                && (program == nil || $0.template?.program?.id == program?.id)
        }.sorted { $0.startedAt < $1.startedAt }
        let current = completed.filter { $0.startedAt >= week.start }
        let exercises = program?.orderedTemplates.flatMap(\.orderedExercises) ?? []

        let scheduled = Self.scheduledWorkouts(week: week, program: program, plans: plans)
        let performed = current.compactMap { session in
            session.template.map {
                ScheduledWorkout(day: PlanDay.key(for: session.startedAt, calendar: TrainingWeek.calendar),
                                 templateID: $0.id)
            }
        }
        let attendance = Attendance(completed: current.count, planned: scheduled.count,
                                    completedAsPlanned: scheduled.intersection(performed).count)
        self.attendance = attendance

        let weekVolume = VolumeCalculator.summarize(sessions: current.map(\.volumeInput), in: week)
        let plannedMuscles = Set(exercises.filter { $0.trackingMode != .cardio }.flatMap {
            VolumeCalculator.muscleFractions(primary: $0.primaryMuscle, secondary: $0.secondaryMuscles).keys
        })
        let volume = VolumeCalculator.muscles.compactMap { muscle -> MuscleVolume? in
            let sets = weekVolume.sets(for: muscle)
            guard sets > 0 || plannedMuscles.contains(muscle) else { return nil }
            let target = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
            return MuscleVolume(muscle: muscle, sets: sets, target: target,
                                status: weekVolume.targetStatus(for: muscle, target: target))
        }
        self.volume = volume
        records = Self.records(in: current)

        let readiness = Self.readings(in: current)
        self.readiness = readiness
        readinessAverage = ReadinessAverage(readiness)
        priorReadinessAverage = ReadinessAverage(Self.readings(in: completed.filter { $0.startedAt < week.start }))

        let trainedLifts = Set(current.flatMap(\.exerciseLogs).filter {
            $0.participatesInPersonalRecords && $0.sets.contains { $0.isCompleted && !$0.isWarmup && !$0.isSkipped }
        }.compactMap { $0.matchingPlanExercise?.id })
        let plateaus = exercises.compactMap { exercise -> Plateau? in
            guard trainedLifts.contains(exercise.id) else { return nil }
            let history = exercise.liftPerformances(before: cutoff.nextInstant)
            let variation = exercise.libraryEntry.flatMap {
                ExerciseSubstitution.candidates(for: $0, primaryMuscle: exercise.primaryMuscle).first?.name
            }
            guard let detail = PlateauDetector.detect(in: history, repRange: exercise.prescription.repRange,
                                                      variation: variation) else { return nil }
            return Plateau(id: exercise.id, name: exercise.name, detail: detail)
        }
        self.plateaus = plateaus
        recommendations = Self.recommendations(program: program, sessions: completed, current: current,
                                               date: cutoff, weeks: weeks, bands: bands,
                                               deloadIntervalWeeks: deloadIntervalWeeks, volume: volume,
                                               plateaus: plateaus, readiness: readiness, attendance: attendance)
    }

    private struct ScheduledWorkout: Hashable {
        let day: String
        let templateID: UUID
    }

    private static func scheduledWorkouts(week: DateInterval, program: WorkoutProgram?,
                                          plans: [PlannedWorkout]) -> Set<ScheduledWorkout> {
        guard let program else { return [] }
        let calendar = TrainingWeek.calendar
        let templates = program.orderedTemplates
        let templateIDs = Set(templates.map(\.id))
        let overrides = Dictionary(plans.filter { $0.programID == program.id && templateIDs.contains($0.templateID) }
            .map { ($0.day, $0.templateID) }, uniquingKeysWith: { first, _ in first })
        var scheduled: Set<ScheduledWorkout> = []
        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: week.start) else { continue }
            let day = PlanDay.key(for: date, calendar: calendar)
            if let templateID = overrides[day] {
                scheduled.insert(ScheduledWorkout(day: day, templateID: templateID))
            } else if program.scheduleMode == .weekdays {
                let weekday = calendar.component(.weekday, from: date)
                for template in templates where template.assignedWeekdays.contains(weekday) {
                    scheduled.insert(ScheduledWorkout(day: day, templateID: template.id))
                }
            }
        }
        return scheduled
    }

    private static func readings(in sessions: [WorkoutSession]) -> [Readiness] {
        sessions.compactMap { session in
            session.readiness.map { Readiness(id: session.id, date: session.startedAt, checkIn: $0) }
        }
    }

    private static func records(in sessions: [WorkoutSession]) -> [LiftRecord] {
        var best: [LiftRecord.Key: LiftRecord] = [:]
        for session in sessions {
            for log in session.orderedLogs where log.participatesInPersonalRecords {
                guard let exercise = log.templateExercise else { continue }
                let result = PersonalRecords.detect(log.recordAttempts, against: log.recordBaseline(before: session.startedAt))
                for record in result.records {
                    let id = LiftRecord.Key(exerciseID: exercise.id, movement: log.recordMovement,
                                            mode: log.trackingMode, kind: record.kind)
                    let value = record.kind == .volume ? (result.workoutVolume ?? record.value) : record.value
                    if best[id].map({ value > $0.value }) ?? true {
                        best[id] = LiftRecord(id: id, name: log.exerciseNameSnapshot, date: session.startedAt, value: value)
                    }
                }
            }
        }
        return best.values.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.name != $1.name { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return $0.id.kind.title.localizedStandardCompare($1.id.kind.title) == .orderedAscending
        }
    }

    @MainActor
    private static func recommendations(program: WorkoutProgram?, sessions: [WorkoutSession], current: [WorkoutSession],
                                        date: Date, weeks: VolumeCalculator.Weeks, bands: [String: ClosedRange<Int>],
                                        deloadIntervalWeeks: Int, volume: [MuscleVolume], plateaus: [Plateau],
                                        readiness: [Readiness], attendance: Attendance) -> [String] {
        guard let program, !program.templates.isEmpty else {
            return ["Add a workout day in Workouts and put it on the calendar."]
        }
        let calendar = TrainingWeek.calendar
        if program.deloadWeek(at: weeks.nextWeek.start) != nil {
            return ["Follow your scheduled deload next week. Aim for 3–4 reps in reserve on working sets."]
        }
        if !current.isEmpty, program.deloadWeek(at: date) == nil,
           DeloadService.assess(program, on: date, calendar: calendar,
                                intervalWeeks: deloadIntervalWeeks).recommendsDeload {
            return ["Start a deload week from Home. Use the lighter loads and reduced sets it gives you."]
        }

        let exercises = program.orderedTemplates.flatMap(\.orderedExercises)
        let accepted = program.weeklySetTargets[PlanDay.key(for: weeks.nextWeek.start, calendar: calendar)] != nil
        let adjustments = accepted ? []
            : VolumeReviewService.suggest(for: program, from: sessions, weeks: weeks, bands: bands)
        var actions = adjustments.compactMap { change in
            exercises.first { $0.id == change.id }.map { exercise in
                "Next week, change \(exercise.name) from \(change.oldSets) to \(change.newSets) working sets. \(change.reason.label)."
            }
        }
        for plateau in plateaus {
            let range = plateau.detail.suggestedRepRange
            actions.append("Try \(range.lowerBound)–\(range.upperBound) reps on your next \(plateau.name) workout.")
        }
        if !accepted, adjustments.isEmpty, let high = volume.filter({ $0.status == .above }).max(by: { $0.sets < $1.sets }) {
            actions.append("Do one fewer \(high.muscle.displayName.lowercased()) working set next week.")
        }
        if ReadinessAdvisor.reason(for: readiness.last?.checkIn) != nil {
            actions.append("If sleep or energy is low again, hold your compound loads and do one fewer working set where you have more than one.")
        }
        if !actions.isEmpty { return Array(actions.prefix(3)) }

        let next = SplitScheduler.nextTemplate(after: sessions.last?.template, in: program.orderedTemplates)
        guard let next else { return [] }
        if current.isEmpty || attendance.completedAsPlanned < attendance.planned {
            return ["Pick a date for \(next.name) in Calendar next week."]
        }
        if let exercise = next.orderedExercises.first(where: { $0.isConfigured && $0.trackingMode.usesReps }) {
            let recommendation = exercise.snapshot(before: date.nextInstant).recommendation
            return ["For \(exercise.name) on \(next.name), follow your next target. \(recommendation.message)"]
        }
        return ["Follow the current targets for \(next.name) at your next workout."]
    }
}

private extension Date {
    var nextInstant: Date { Date(timeIntervalSinceReferenceDate: timeIntervalSinceReferenceDate.nextUp) }
}
