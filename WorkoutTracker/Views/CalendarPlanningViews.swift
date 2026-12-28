import SwiftData
import SwiftUI

struct NextSevenDays: View {
    @Query private var sessions: [WorkoutSession]
    @State private var expanded = false
    let dates: [Date]
    let calendar: Calendar
    let plans: [String: PlannedWorkout]
    let templates: [UUID: WorkoutTemplate]
    let onSelect: (Date) -> Void

    init(today: Date, calendar: Calendar, plans: [String: PlannedWorkout],
         templates: [UUID: WorkoutTemplate], onSelect: @escaping (Date) -> Void) {
        self.calendar = calendar
        self.plans = plans
        self.templates = templates
        self.onSelect = onSelect
        dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let end = calendar.date(byAdding: .day, value: 7, to: today) ?? today
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.startedAt >= today && $0.startedAt < end && $0.completedAt != nil
        })
    }

    var body: some View {
        DisclosureGroup("Next 7 days", isExpanded: $expanded) {
            ForEach(dates, id: \.self) { date in
                let key = PlanDay.key(for: date, calendar: calendar)
                let plan = plans[key]
                let template = plan.flatMap { templates[$0.templateID] }
                let completed = plan?.completedSession(in: sessions, calendar: calendar) != nil
                Button {
                    onSelect(date)
                    expanded = false
                } label: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                        Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                            .font(.subheadline.weight(.semibold))
                        if let template {
                            Label(template.name, systemImage: completed ? "checkmark.circle" : "calendar")
                                .foregroundStyle(completed ? Theme.success : Theme.text)
                                .accessibilityValue(completed ? "Completed" : "Planned")
                        } else {
                            Text("No plan").foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agenda-day-\(key)")
            }
        }
    }
}

struct MoveWorkoutPlanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @State private var date: Date
    @State private var moveError: String?
    let originalDate: Date
    let onMove: (Date) throws -> Void

    init(originalDate: Date, onMove: @escaping (Date) throws -> Void) {
        self.originalDate = originalDate
        self.onMove = onMove
        _date = State(initialValue: originalDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("New date", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Move planned workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        do {
                            try onMove(date)
                            dismiss()
                        } catch {
                            moveError = error.localizedDescription
                        }
                    }
                    .disabled(calendar.isDate(date, inSameDayAs: originalDate))
                }
            }
            .alert("Couldn’t move plan", isPresented: Binding(
                get: { moveError != nil }, set: { if !$0 { moveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(moveError ?? "")
            }
        }
    }
}
