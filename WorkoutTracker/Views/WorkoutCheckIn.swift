import SwiftData
import SwiftUI

enum WorkoutCheckInSettings {
    static let readinessKey = "offersReadinessCheckIn"
}

/// Shared start flow for Today, Calendar and the template editor.
struct StartWorkoutButton<Title: View>: View {
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @AppStorage(WorkoutCheckInSettings.readinessKey) private var offersCheckIn = true
    @State private var prompt: Prompt?
    @State private var confirmedStart: (date: Date, checkIn: ReadinessCheckIn?)?

    let template: WorkoutTemplate
    var date: () -> Date = { .now }
    var quickStart = false
    let onStart: (WorkoutSession) -> Void
    @ViewBuilder let label: () -> Title

    var body: some View {
        Button {
            let start = date()
            if offersCheckIn && !quickStart {
                prompt = Prompt(date: start, sleepHours: lastSleep(before: start))
            } else {
                startWorkout(on: start, checkIn: nil)
            }
        } label: {
            label()
        }
        .sheet(item: $prompt, onDismiss: {
            guard let start = confirmedStart else { return }
            confirmedStart = nil
            startWorkout(on: start.date, checkIn: start.checkIn)
        }) { prompt in
            ReadinessCheckInSheet(sleepHours: prompt.sleepHours) { checkIn in
                confirmedStart = (prompt.date, checkIn)
                self.prompt = nil
            }
        }
    }

    private func lastSleep(before date: Date) -> Double {
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.startedAt < date && $0.sleepHours != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let hours = (try? context.fetch(descriptor))?.first?.sleepHours,
              ReadinessCheckIn.sleepRange.contains(hours) else { return ReadinessCheckIn.defaultSleepHours }
        return hours
    }

    private func startWorkout(on date: Date, checkIn: ReadinessCheckIn?) {
        if let open = (try? context.fetch(WorkoutSession.openWorkout))?.first {
            onStart(open)
            return
        }
        let session = WorkoutSessionService.start(template, in: context, now: date, readiness: checkIn, calendar: calendar)
        try? context.save()
        onStart(session)
    }

    private struct Prompt: Identifiable {
        let id = UUID()
        let date: Date
        let sleepHours: Double
    }
}

private struct ReadinessCheckInSheet: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State var sleepHours: Double
    @State private var energy = 3
    @State private var soreness = 1
    let onStart: (ReadinessCheckIn?) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $sleepHours, in: ReadinessCheckIn.sleepRange, step: 0.5) {
                        LabeledContent("Sleep", value: "\(sleepHours.formatted()) h")
                    }
                    QuickRatingRow(title: "Energy", options: Array(ReadinessCheckIn.ratingRange), selected: energy,
                                   label: { $0.formatted() }, onSelect: { energy = $0 })
                    QuickRatingRow(title: "Soreness", options: Array(ReadinessCheckIn.ratingRange), selected: soreness,
                                   label: { $0.formatted() }, onSelect: { soreness = $0 })
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Readiness check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { onStart(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        onStart(ReadinessCheckIn(sleepHours: sleepHours, energy: energy, soreness: soreness))
                    }
                    .bold()
                }
            }
        }
        .presentationDetents(textSize >= .xxLarge ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct QuickRatingRow<Option: Hashable>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let title: String
    let options: [Option]
    let selected: Option?
    let label: (Option) -> String
    let onSelect: (Option) -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.small),
                            count: textSize >= .xxLarge ? 2 : options.count)
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text(title).font(.subheadline.weight(.semibold))
            LazyVGrid(columns: columns, spacing: Theme.Spacing.small) {
                ForEach(options, id: \.self) { option in
                    let isSelected = selected == option
                    Button { onSelect(option) } label: {
                        Text(label(option))
                            .font(.subheadline)
                            .padding(.horizontal, Theme.Spacing.xSmall)
                            .frame(maxWidth: .infinity, minHeight: Theme.tapTarget)
                            .foregroundStyle(isSelected ? Theme.onAccent : Theme.text)
                            .background(isSelected ? Theme.accent : Theme.control,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title), \(label(option))")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}
