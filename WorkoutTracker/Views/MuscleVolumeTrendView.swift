import Charts
import SwiftData
import SwiftUI

struct MuscleVolumeTrendView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var referenceDate = Date.now
    @State private var chosenMuscle: MuscleGroup?

    var body: some View {
        let current = VolumeCalculator.Weeks(containing: referenceDate, calendar: TrainingWeek.calendar).thisWeek
        List {
            MuscleVolumeTrendSections(currentWeek: current, chosenMuscle: $chosenMuscle)
                .id(current)
            Section {
                NavigationLink("Weekly volume details") { VolumeView() }
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Weekly muscle volume")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { referenceDate = .now }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { referenceDate = .now }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in referenceDate = .now }
    }
}

private struct MuscleVolumeTrendSections: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Query private var sessions: [WorkoutSession]
    @Binding var chosenMuscle: MuscleGroup?
    private var targets = VolumeTargets()
    private let weeks: [DateInterval]

    init(currentWeek: DateInterval, chosenMuscle: Binding<MuscleGroup?>) {
        _chosenMuscle = chosenMuscle
        let first = TrainingWeek.addingWeeks(-7, to: currentWeek.start)
        let end = currentWeek.end
        weeks = (0..<8).map { offset in
            DateInterval(start: TrainingWeek.addingWeeks(offset, to: first),
                         end: TrainingWeek.addingWeeks(offset + 1, to: first))
        }
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.completedAt != nil && $0.startedAt >= first && $0.startedAt < end
        })
    }

    var body: some View {
        let inputs = sessions.map(\.volumeInput)
        let volumes = weeks.map { VolumeCalculator.summarize(sessions: inputs, in: $0) }
        let muscle = chosenMuscle ?? VolumeCalculator.muscles.first { muscle in
            volumes.contains { $0.sets(for: muscle) > 0 }
        } ?? .chest
        let values = volumes.map { $0.sets(for: muscle) }
        let band = targets.bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget

        Section {
            Picker("Muscle", selection: Binding(get: { muscle }, set: { chosenMuscle = $0 })) {
                ForEach(VolumeCalculator.muscles) { Text($0.displayName).tag($0) }
            }
            LabeledContent("Weekly target", value: "\(VolumeTargets.label(for: band)) sets")
        }
        .listRowBackground(Theme.card)

        Section {
            if values.contains(where: { $0 > 0 }) {
                if !textSize.isAccessibilitySize {
                    volumeChart(values, band: band, muscle: muscle)
                }
                ForEach(weeks.indices.reversed(), id: \.self) { index in
                    LabeledContent(index == weeks.count - 1 ? "This week" : TrainingWeek.label(for: weeks[index].start),
                                   value: "\(TrainingChartText.number(values[index])) sets")
                }
            } else {
                Text("No qualifying sets for \(muscle.displayName) in these eight weeks.")
                    .foregroundStyle(Theme.secondaryText)
            }
        } header: {
            Text("Fractional sets")
        } footer: {
            Text("Weeks start Monday in Asia/Kolkata. This week shows the sets logged so far.")
        }
        .listRowBackground(Theme.card)
    }

    private func volumeChart(_ values: [Double], band: ClosedRange<Int>, muscle: MuscleGroup) -> some View {
        Chart {
            RectangleMark(yStart: .value("Minimum sets", Double(band.lowerBound)),
                          yEnd: .value("Maximum sets", Double(band.upperBound)))
                .foregroundStyle(Theme.accent.opacity(0.15))
                .accessibilityHidden(true)
            ForEach(weeks.indices, id: \.self) { index in
                BarMark(x: .value("Week", String(index)), y: .value("Fractional sets", values[index]))
                    .foregroundStyle(index == weeks.count - 1 ? Theme.accent : Theme.chartSecondary)
                    .accessibilityLabel(TrainingWeek.label(for: weeks[index]))
                    .accessibilityValue("\(TrainingChartText.number(values[index])) sets")
            }
        }
        .chartXScale(domain: weeks.indices.map(String.init))
        .chartXAxis {
            AxisMarks(values: weeks.indices.filter { $0.isMultiple(of: 2) }.map(String.init)) { tick in
                AxisValueLabel {
                    if let key = tick.as(String.self), let index = Int(key), weeks.indices.contains(index) {
                        Text(TrainingWeek.label(for: weeks[index].start))
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .frame(height: 165)
        .accessibilityLabel("Weekly sets for \(muscle.displayName)")
    }
}
