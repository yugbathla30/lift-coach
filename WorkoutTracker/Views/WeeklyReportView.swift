import Charts
import SwiftData
import SwiftUI

struct WeeklyReportView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedDate: Date
    @State private var referenceDate = Date.now

    init(initialDate: Date) {
        _selectedDate = State(initialValue: initialDate)
    }

    var body: some View {
        let calendar = TrainingWeek.calendar
        let weeks = VolumeCalculator.Weeks(containing: selectedDate, calendar: calendar)
        let currentWeek = VolumeCalculator.Weeks(containing: referenceDate, calendar: calendar).thisWeek

        List {
            Section {
                HStack(spacing: Theme.Spacing.small) {
                    weekButton(-1, label: "Previous week", icon: "chevron.left")
                    VStack(spacing: Theme.Spacing.tight) {
                        Text(TrainingWeek.label(for: weeks.thisWeek)).font(.subheadline.weight(.semibold))
                        if weeks.thisWeek == currentWeek {
                            Text("This week so far").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    weekButton(1, label: "Next week", icon: "chevron.right")
                        .disabled(weeks.thisWeek.start >= currentWeek.start)
                }
            } footer: {
                Text("Monday–Sunday · Asia/Kolkata")
            }
            .listRowBackground(Theme.card)

            WeeklyReportSections(weeks: weeks, asOf: referenceDate)
                .id(weeks)
        }
        .themedList()
        .navigationTitle("Weekly report")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { referenceDate = .now }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { referenceDate = .now }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in referenceDate = .now }
    }

    private func weekButton(_ offset: Int, label: String, icon: String) -> some View {
        Button {
            selectedDate = TrainingWeek.addingWeeks(offset, to: selectedDate)
        } label: {
            Image(systemName: icon)
                .frame(minWidth: Theme.tapTarget, minHeight: Theme.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

private struct WeeklyReportSections: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("weightUnit") private var unit = "kg"
    @AppStorage(DeloadSettings.intervalKey) private var deloadIntervalWeeks = FatigueMonitor.defaultIntervalWeeks
    @Query(sort: \WorkoutProgram.createdAt) private var programs: [WorkoutProgram]
    @Query private var sessions: [WorkoutSession]
    @Query private var plans: [PlannedWorkout]
    private var targets = VolumeTargets()
    let weeks: VolumeCalculator.Weeks
    let asOf: Date

    init(weeks: VolumeCalculator.Weeks, asOf: Date) {
        self.weeks = weeks
        self.asOf = asOf
        let start = weeks.lastWeek.start
        let end = weeks.thisWeek.end
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.completedAt != nil && $0.startedAt >= start && $0.startedAt < end
        }, sort: \WorkoutSession.startedAt)
        let firstDay = PlanDay.key(for: weeks.thisWeek.start, calendar: TrainingWeek.calendar)
        let nextMonday = PlanDay.key(for: end, calendar: TrainingWeek.calendar)
        _plans = Query(filter: #Predicate<PlannedWorkout> { $0.day >= firstDay && $0.day < nextMonday })
    }

    var body: some View {
        let program = programs.first(where: \.isActive) ?? programs.first
        let report = WeeklyReport(weeks: weeks, asOf: asOf, sessions: sessions, plans: plans,
                                  program: program, bands: targets.bands, deloadIntervalWeeks: deloadIntervalWeeks)
        attendanceSection(report.attendance, program: program)
        Section("Next week") {
            if report.recommendations.isEmpty {
                Text("No changes suggested for next week.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(report.recommendations.indices, id: \.self) { index in
                Text(report.recommendations[index])
            }
        }
        .listRowBackground(Theme.card)
        volumeSection(report.volume)
        recordsSection(report.records)
        readinessSection(report)
        plateauSection(report.plateaus)
    }

    private func attendanceSection(_ attendance: WeeklyReport.Attendance, program: WorkoutProgram?) -> some View {
        Section {
            LabeledContent("Completed", value: attendance.completed.formatted())
            LabeledContent("Planned", value: attendance.planned.formatted())
            if attendance.planned > 0 {
                LabeledContent("Completed as planned", value: attendance.completedAsPlanned.formatted())
            }
        } header: {
            Text(program.map { "Sessions · \($0.name)" } ?? "Sessions")
        } footer: {
            if attendance.planned == 0 {
                Text("No workouts were scheduled for this week.")
            }
        }
        .listRowBackground(Theme.card)
    }

    private func volumeSection(_ volume: [WeeklyReport.MuscleVolume]) -> some View {
        Section("Volume vs targets") {
            if volume.isEmpty {
                Text("No muscle volume to report").foregroundStyle(Theme.secondaryText)
            }
            ForEach(volume) { row in
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    LabeledContent(row.muscle.displayName, value: "\(TrainingChartText.number(row.sets)) sets")
                    Text("Target \(VolumeTargets.label(for: row.target)) · \(statusText(row.status))")
                        .font(.caption)
                        .foregroundStyle(row.status == .within ? Theme.success : Theme.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .listRowBackground(Theme.card)
    }

    private func statusText(_ status: VolumeCalculator.TargetStatus) -> String {
        switch status {
        case .below: return "Below target"
        case .within: return "Within target"
        case .above: return "Above target"
        }
    }

    private func recordsSection(_ records: [WeeklyReport.LiftRecord]) -> some View {
        Section("Personal records") {
            if records.isEmpty {
                Text("No personal records this week").foregroundStyle(Theme.secondaryText)
            }
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Label(record.name, systemImage: "trophy.fill").foregroundStyle(Theme.record)
                    Text("\(record.id.kind.title) · \(recordValue(record)) · \(TrainingWeek.label(for: record.date))")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .listRowBackground(Theme.card)
    }

    private func recordValue(_ record: WeeklyReport.LiftRecord) -> String {
        let value = record.value.formatted(.number.precision(.fractionLength(0...2)))
        return "\(value) \(record.id.kind == .volume ? "\(unit) × reps" : unit)"
    }

    private func readinessSection(_ report: WeeklyReport) -> some View {
        Section {
            if let average = report.readinessAverage {
                let prior = report.priorReadinessAverage
                LabeledContent("Average sleep", value: averageText(average.sleepHours, prior: prior?.sleepHours, unit: " h"))
                LabeledContent("Average energy", value: averageText(average.energy, prior: prior?.energy, unit: "/5"))
                LabeledContent("Average soreness", value: averageText(average.soreness, prior: prior?.soreness, unit: "/5"))
                if !textSize.isAccessibilitySize { readinessChart(report.readiness) }
                DisclosureGroup("Check-ins") {
                    ForEach(report.readiness) { reading in
                        let checkIn = reading.checkIn
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text(TrainingWeek.label(for: reading.date)).font(.subheadline.weight(.semibold))
                            Text("\(checkIn.sleepHours.formatted()) h sleep · \(checkIn.energy)/5 energy · \(checkIn.soreness)/5 soreness")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text("No readiness check-ins this week").foregroundStyle(Theme.secondaryText)
            }
        } header: {
            Text("Readiness trend")
        } footer: {
            if report.readinessAverage != nil && report.priorReadinessAverage != nil {
                Text("Changes are compared with the previous week.")
            }
        }
        .listRowBackground(Theme.card)
    }

    private func readinessChart(_ readings: [WeeklyReport.Readiness]) -> some View {
        Chart {
            ForEach(readings) { reading in
                LineMark(x: .value("Date", reading.date), y: .value("Rating", reading.checkIn.energy),
                         series: .value("Measure", "Energy"))
                    .foregroundStyle(by: .value("Measure", "Energy"))
                    .symbol(.circle)
                    .accessibilityLabel("Energy on \(TrainingWeek.label(for: reading.date))")
                    .accessibilityValue("\(reading.checkIn.energy) out of 5")
                LineMark(x: .value("Date", reading.date), y: .value("Rating", reading.checkIn.soreness),
                         series: .value("Measure", "Soreness"))
                    .foregroundStyle(by: .value("Measure", "Soreness"))
                    .symbol(.diamond)
                    .accessibilityLabel("Soreness on \(TrainingWeek.label(for: reading.date))")
                    .accessibilityValue("\(reading.checkIn.soreness) out of 5")
            }
        }
        .chartForegroundStyleScale(["Energy": Theme.accent, "Soreness": Theme.chartSecondary])
        .chartXScale(domain: weeks.thisWeek.start...weeks.thisWeek.end)
        .chartYScale(domain: 1...5)
        .chartYAxis { AxisMarks(values: [1, 3, 5]) }
        .chartXAxis {
            let dates = [0, 2, 4, 6].compactMap {
                TrainingWeek.calendar.date(byAdding: .day, value: $0, to: weeks.thisWeek.start)
            }
            AxisMarks(values: dates) { tick in
                AxisGridLine()
                AxisValueLabel {
                    if let date = tick.as(Date.self) { Text(TrainingWeek.label(for: date)) }
                }
            }
        }
        .frame(height: 150)
        .accessibilityLabel("Energy and soreness during the week")
    }

    private func averageText(_ average: Double, prior: Double?, unit: String) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        let current = "\(average.formatted(format))\(unit)"
        guard let prior else { return current }
        let difference = average - prior
        let change = difference.formatted(format.sign(strategy: .always(includingZero: false)))
        return "\(current) (\(change))"
    }

    private func plateauSection(_ plateaus: [WeeklyReport.Plateau]) -> some View {
        Section("Plateaus") {
            if plateaus.isEmpty {
                Text("No plateaus detected this week").foregroundStyle(Theme.secondaryText)
            }
            ForEach(plateaus) { plateau in
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(plateau.name).font(.subheadline.weight(.semibold))
                    Text("Estimated 1RM held steady or fell over the last three workouts.")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .listRowBackground(Theme.card)
    }
}
