import SwiftData
import XCTest
@testable import WorkoutTracker

@MainActor
final class WeeklyReportTests: XCTestCase {
    private let calendar = TrainingWeek.calendar
    private let monday = ISO8601DateFormatter().date(from: "2026-12-06T18:30:00Z")!
    private var weeks: VolumeCalculator.Weeks { .init(containing: monday, calendar: calendar) }

    func testKolkataWeekAggregatesAttendanceVolumeRecordsAndReadiness() throws {
        let context = try makeContext()
        let program = WorkoutProgram(name: "Strength", scheduleMode: .weekdays)
        context.insert(program)
        let pull = template("Pull", in: program, context: context)
        let legs = template("Legs", in: program, context: context)
        pull.weekdays = [.monday, .wednesday]
        legs.weekdays = [.sunday]
        let row = pull.addExercise(named: "Row", primary: .upperBack, context: context)
        row.secondaryMuscles = [.biceps]

        let previous = workout(pull, on: monday.addingTimeInterval(-0.5), context: context,
                               readiness: .init(sleepHours: 8, energy: 4, soreness: 2))
        log(row, in: previous, loads: [80], context: context)
        let improvement = workout(pull, on: monday, context: context,
                                  readiness: .init(sleepHours: 7, energy: 3, soreness: 2))
        let improvedLog = log(row, in: improvement, loads: [100, 10, 300], context: context)
        improvedLog.orderedSets[1].rir = 5
        improvedLog.orderedSets[2].setType = .warmup
        let mondayLegs = workout(legs, on: monday.addingTimeInterval(3600), context: context,
                                 readiness: .init(sleepHours: 5, energy: 1, soreness: 4))
        let secondMondayLegs = workout(legs, on: monday.addingTimeInterval(7200), context: context)
        let lateSunday = workout(legs, on: weeks.thisWeek.end.addingTimeInterval(-0.5), context: context)
        let followingMonday = workout(pull, on: weeks.thisWeek.end, context: context,
                                      readiness: .init(sleepHours: 12, energy: 5, soreness: 1))
        log(row, in: followingMonday, loads: [500], context: context)
        let unfinished = workout(pull, on: monday.addingTimeInterval(10800), context: context)
        unfinished.completedAt = nil
        log(row, in: unfinished, loads: [500], context: context)
        let otherProgram = WorkoutProgram(name: "Other")
        context.insert(otherProgram)
        let other = workout(template("Other", in: otherProgram, context: context), on: monday, context: context)

        let plan = PlannedWorkout(day: "2026-12-07", programID: program.id, templateID: legs.id)
        let outsidePlan = PlannedWorkout(day: "2026-12-14", programID: program.id, templateID: pull.id)
        let sessions = [previous, improvement, mondayLegs, secondMondayLegs, lateSunday, followingMonday, unfinished, other]
        try context.save()

        let report = WeeklyReport(weeks: weeks, asOf: weeks.thisWeek.end, sessions: sessions,
                                  plans: [plan, outsidePlan], program: program,
                                  bands: [MuscleGroup.upperBack.rawValue: 1...1], deloadIntervalWeeks: 6)

        XCTAssertEqual(weeks.thisWeek.start, monday)
        XCTAssertEqual(PlanDay.key(for: weeks.thisWeek.end, calendar: calendar), "2026-12-14")
        XCTAssertEqual(report.attendance, .init(completed: 4, planned: 3, completedAsPlanned: 2))
        XCTAssertEqual(report.volume.map(\.muscle), [.upperBack, .biceps])
        XCTAssertEqual(report.volume.map(\.sets), [1, 0.5])
        XCTAssertEqual(report.volume.map(\.status), [.within, .below])
        XCTAssertEqual(report.records.count, 3)
        XCTAssertEqual(report.records.first { $0.id.kind == .estimatedMax }?.value, 120)
        XCTAssertEqual(report.records.first { $0.id.kind == .loadAtReps(6) }?.value, 100)
        XCTAssertEqual(report.records.first { $0.id.kind == .volume }?.value, 660)
        XCTAssertEqual(report.readiness.map(\.id), [improvement.id, mondayLegs.id])
        XCTAssertEqual(report.readinessAverage?.sleepHours, 6)
        XCTAssertEqual(report.readinessAverage?.energy, 2)
        XCTAssertEqual(report.readinessAverage?.soreness, 3)
        XCTAssertEqual(report.priorReadinessAverage?.sleepHours, 8)
        XCTAssertTrue(report.recommendations.contains { $0.contains("hold your compound loads") })

        let weekToDate = WeeklyReport(weeks: weeks, asOf: monday, sessions: sessions, plans: [plan], program: program,
                                      bands: [:], deloadIntervalWeeks: 6)
        XCTAssertEqual(weekToDate.attendance, .init(completed: 1, planned: 3, completedAsPlanned: 0))
    }

    func testHistoricalPlateauAndEngineRecommendationsUseDataThroughTheReportWeek() throws {
        let context = try makeContext()
        let program = WorkoutProgram(name: "Strength")
        context.insert(program)
        let pull = template("Pull", in: program, context: context)
        pull.weekdays = [.monday]
        let row = pull.addExercise(named: "Row", primary: .upperBack, context: context)
        row.prescribedSets = 3
        row.minReps = 6
        row.maxReps = 8
        row.startingWeight = 80

        let sessions = [(-3, 100.0), (-2, 90), (-1, 90), (0, 90), (1, 180)].map { offset, load in
            let session = workout(pull, on: TrainingWeek.addingWeeks(offset, to: monday), context: context)
            let effort = log(row, in: session, loads: [load], context: context)
            if offset == 0 {
                effort.feedback = .init(pump: .low, jointPain: ExerciseFeedback.JointPain.none, workload: .easy)
            }
            return session
        }
        try context.save()

        let report = WeeklyReport(weeks: weeks, asOf: weeks.thisWeek.end.addingTimeInterval(86_400),
                                  sessions: sessions, plans: [], program: program,
                                  bands: [MuscleGroup.upperBack.rawValue: 1...10], deloadIntervalWeeks: 8)

        XCTAssertEqual(report.attendance, .init(completed: 1, planned: 0, completedAsPlanned: 0))
        XCTAssertTrue(report.records.isEmpty)
        XCTAssertEqual(report.plateaus.map(\.id), [row.id])
        XCTAssertEqual(report.plateaus.first?.detail.suggestedRepRange, 10...12)
        XCTAssertEqual(report.recommendations.count, 2)
        XCTAssertTrue(report.recommendations[0].contains("from 3 to 4 working sets"))
        XCTAssertTrue(report.recommendations[1].contains("10–12 reps"))
    }

    func testReminderUsesKolkataSundayEveningAndTargetsThatWeek() {
        let reminder = WeeklyReportNotification.schedule
        XCTAssertEqual(reminder.timeZone?.identifier, "Asia/Kolkata")
        XCTAssertEqual(reminder.weekday, Weekday.sunday.rawValue)
        XCTAssertEqual(reminder.hour, 20)
        let deliveredOnMonday = weeks.thisWeek.end.addingTimeInterval(3600)
        let reportDate = WeeklyReportNotification.reportDate(forDelivery: deliveredOnMonday)
        XCTAssertEqual(reportDate, weeks.thisWeek.end.addingTimeInterval(-4 * 3600))
        XCTAssertEqual(VolumeCalculator.Weeks(containing: reportDate, calendar: calendar).thisWeek, weeks.thisWeek)
    }

    private func makeContext() throws -> ModelContext {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: WorkoutTrackerApp.schema, configurations: configuration))
    }

    private func template(_ name: String, in program: WorkoutProgram, context: ModelContext) -> WorkoutTemplate {
        let template = WorkoutTemplate(name: name, category: "", order: program.templates.count)
        context.insert(template)
        template.program = program
        return template
    }

    private func workout(_ template: WorkoutTemplate, on date: Date, context: ModelContext,
                         readiness: ReadinessCheckIn? = nil) -> WorkoutSession {
        let session = WorkoutSession(template: template)
        session.startedAt = date
        session.completedAt = date.addingTimeInterval(900)
        session.readiness = readiness
        context.insert(session)
        return session
    }

    @discardableResult
    private func log(_ exercise: TemplateExercise, in session: WorkoutSession, loads: [Double],
                     context: ModelContext) -> ExerciseLog {
        let log = ExerciseLog(templateExercise: exercise, order: 0, date: session.startedAt)
        context.insert(log)
        log.session = session
        for (index, load) in loads.enumerated() {
            let set = SetLog(index: index)
            set.weight = load
            set.reps = 6
            set.rir = 2
            set.isCompleted = true
            context.insert(set)
            set.exerciseLog = log
        }
        return log
    }
}
