import Charts
import SwiftData
import SwiftUI

struct BodyweightLogView: View {
    @State private var visibleCount = 90

    var body: some View {
        BodyweightHistory(visibleCount: visibleCount, onLoadEarlier: { visibleCount += 90 })
    }
}

private struct BodyweightHistory: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("weightUnit") private var unit = "kg"
    @Query private var entries: [BodyweightEntry]
    @State private var editing: EntryRequest?
    @State private var errorMessage: String?
    let visibleCount: Int
    let onLoadEarlier: () -> Void

    init(visibleCount: Int, onLoadEarlier: @escaping () -> Void) {
        self.visibleCount = visibleCount
        self.onLoadEarlier = onLoadEarlier
        var descriptor = FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.day, order: .reverse)])
        descriptor.fetchLimit = visibleCount + 1
        _entries = Query(descriptor)
    }

    var body: some View {
        let readings = entries.prefix(visibleCount).compactMap { entry -> Reading? in
            let weight = entry.kilograms / PlateSettings.kilogramsPerUnit(unit)
            guard weight.isFinite, weight > 0,
                  let date = PlanDay.date(for: entry.day, calendar: TrainingWeek.calendar) else { return nil }
            return Reading(entry: entry, date: date, weight: weight)
        }

        List {
            if readings.isEmpty {
                ContentUnavailableView {
                    Label("No bodyweight entries", systemImage: "scalemass")
                } actions: {
                    Button("Log bodyweight") { editing = EntryRequest() }
                        .buttonStyle(.bordered)
                }
                .listRowBackground(Theme.card)
            } else {
                Section("Trend") {
                    if let latest = readings.first {
                        LabeledContent("Latest", value: WorkoutSetText.load(latest.weight, unit: unit))
                    }
                    if !textSize.isAccessibilitySize {
                        bodyweightChart(readings.reversed())
                    }
                }
                .listRowBackground(Theme.card)

                Section("Entries") {
                    ForEach(readings) { reading in
                        Button {
                            editing = EntryRequest(entry: reading.entry)
                        } label: {
                            LabeledContent(TrainingWeek.label(for: reading.date, includeYear: true),
                                           value: WorkoutSetText.load(reading.weight, unit: unit))
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edit this entry")
                        .swipeActions {
                            Button(role: .destructive) { remove(reading.entry) } label: {
                                Label("Delete entry", systemImage: "trash")
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            if entries.count > visibleCount {
                Button("Load earlier entries", action: onLoadEarlier)
                    .listRowBackground(Theme.card)
            }
        }
        .themedList()
        .navigationTitle("Bodyweight")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = EntryRequest() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Log bodyweight")
            }
        }
        .sheet(item: $editing) { BodyweightEditor(entry: $0.entry) }
        .alert("Couldn’t delete entry", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func bodyweightChart(_ readings: [Reading]) -> some View {
        Chart(readings) { reading in
            LineMark(x: .value("Date", reading.date), y: .value("Bodyweight", reading.weight))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            PointMark(x: .value("Date", reading.date), y: .value("Bodyweight", reading.weight))
                .foregroundStyle(Theme.accent)
                .accessibilityLabel(TrainingWeek.label(for: reading.date))
                .accessibilityValue(WorkoutSetText.load(reading.weight, unit: unit))
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .chartXAxis { trainingDateAxis() }
        .chartYAxisLabel(unit)
        .frame(height: 175)
        .accessibilityLabel("Bodyweight over time")
    }

    private func remove(_ entry: BodyweightEntry) {
        do {
            if context.hasChanges { try context.save() }
            context.delete(entry)
            do {
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
            AutoBackup.runQuietly(context: context)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private struct Reading: Identifiable {
        let entry: BodyweightEntry
        let date: Date
        let weight: Double
        var id: UUID { entry.id }
    }

    private struct EntryRequest: Identifiable {
        let id = UUID()
        var entry: BodyweightEntry? = nil
    }
}

private struct BodyweightEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("weightUnit") private var unit = "kg"
    @State private var date: Date
    @State private var weight: Double?
    @State private var existing: BodyweightEntry?
    @State private var errorMessage: String?
    let entry: BodyweightEntry?

    init(entry: BodyweightEntry?) {
        self.entry = entry
        _date = State(initialValue: entry.flatMap { PlanDay.date(for: $0.day, calendar: TrainingWeek.calendar) } ?? .now)
    }

    private var day: String { PlanDay.key(for: date, calendar: TrainingWeek.calendar) }
    private var kilograms: Double? {
        weight.map { $0 * PlateSettings.kilogramsPerUnit(unit) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if entry == nil {
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    } else {
                        LabeledContent("Date", value: TrainingWeek.label(for: date, includeYear: true))
                    }
                    DoubleField("Bodyweight (\(unit))", value: $weight)
                } footer: {
                    if entry == nil && existing != nil {
                        Text("Saving updates the entry for this date.")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(existing == nil ? "Log bodyweight" : "Edit bodyweight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(kilograms == nil)
                }
            }
            .numberPadDoneButton()
            .alert("Couldn’t save entry", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .environment(\.calendar, TrainingWeek.calendar)
        .environment(\.timeZone, TrainingWeek.calendar.timeZone)
        .onChange(of: day, initial: true) { _, _ in
            do {
                let found = try entryForSelectedDay()
                if let found {
                    weight = found.kilograms / PlateSettings.kilogramsPerUnit(unit)
                } else if existing != nil {
                    weight = nil   // it belonged to the other date; a newly typed weight is kept
                }
                existing = found
            } catch {
                existing = nil
                weight = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    private func entryForSelectedDay() throws -> BodyweightEntry? {
        if let entry { return entry }
        let key = day
        var descriptor = FetchDescriptor<BodyweightEntry>(predicate: #Predicate { $0.day == key })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func save() {
        guard let kilograms else { return }
        do {
            let existing = try entryForSelectedDay()
            if context.hasChanges { try context.save() }
            if let existing {
                existing.kilograms = kilograms
            } else {
                context.insert(BodyweightEntry(day: day, kilograms: kilograms))
            }
            do {
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
            AutoBackup.runQuietly(context: context)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct RelativeStrengthSection: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("weightUnit") private var unit = "kg"
    @Query private var bodyweights: [BodyweightEntry]
    @Query private var precedingWeights: [BodyweightEntry]
    let progress: LiftProgress
    let usesAddedLoad: Bool

    init(progress: LiftProgress, usesAddedLoad: Bool) {
        self.progress = progress
        self.usesAddedLoad = usesAddedLoad
        let dates = progress.workoutDates
        let first = dates.map { PlanDay.key(for: $0.lowerBound, calendar: TrainingWeek.calendar) } ?? ""
        let last = dates.map { PlanDay.key(for: $0.upperBound, calendar: TrainingWeek.calendar) } ?? ""
        _bodyweights = Query(filter: #Predicate<BodyweightEntry> { $0.day >= first && $0.day <= last })
        var preceding = FetchDescriptor<BodyweightEntry>(predicate: #Predicate { $0.day < first && $0.kilograms > 0 },
                                                        sortBy: [SortDescriptor(\.day, order: .reverse)])
        preceding.fetchLimit = 1
        _precedingWeights = Query(preceding)
    }

    var body: some View {
        let points = progress.relativeStrength(bodyweights: precedingWeights + bodyweights,
                                               kilogramsPerUnit: PlateSettings.kilogramsPerUnit(unit))
        Section {
            if let latest = points.last {
                LabeledContent("Latest", value: ratioText(latest.ratio))
                if !textSize.isAccessibilitySize {
                    Chart(points) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Relative strength", point.ratio))
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                        PointMark(x: .value("Date", point.date), y: .value("Relative strength", point.ratio))
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel(TrainingWeek.label(for: point.date))
                            .accessibilityValue(ratioText(point.ratio))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                    .chartXAxis { trainingDateAxis() }
                    .frame(height: 150)
                    .accessibilityLabel("Relative strength over time")
                }
                DisclosureGroup("Workout measurements") {
                    ForEach(points.reversed()) { point in
                        LabeledContent(TrainingWeek.label(for: point.date, includeYear: true),
                                       value: ratioText(point.ratio))
                    }
                }
            } else {
                Text("Log a working load and a bodyweight on or before the workout date to see relative strength.")
                    .foregroundStyle(Theme.secondaryText)
                if bodyweights.isEmpty && precedingWeights.isEmpty {
                    NavigationLink("Log bodyweight") { BodyweightLogView() }
                }
            }
        } header: {
            Text("Relative strength")
        } footer: {
            Text(usesAddedLoad ? "Heaviest added load divided by your most recent bodyweight."
                 : "Heaviest working load divided by your most recent bodyweight.")
        }
        .listRowBackground(Theme.card)
    }

    private func ratioText(_ ratio: Double) -> String {
        "\(ratio.formatted(.number.precision(.fractionLength(2))))× bodyweight"
    }
}

private func trainingDateAxis() -> some AxisContent {
    AxisMarks(values: .automatic(desiredCount: 4)) { tick in
        AxisGridLine()
        AxisValueLabel {
            if let date = tick.as(Date.self) { Text(TrainingWeek.label(for: date)) }
        }
    }
}
