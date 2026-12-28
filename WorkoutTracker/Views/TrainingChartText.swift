import Charts
import SwiftUI

enum TrainingChartText {
    static func dates(_ interval: DateInterval, calendar: Calendar) -> String {
        let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
        let start = interval.start.formatted(date: .abbreviated, time: .omitted)
        if calendar.isDate(interval.start, inSameDayAs: lastDay) { return start }
        return "\(start) – \(lastDay.formatted(date: .abbreviated, time: .omitted))"
    }

    static func workouts(_ count: Int) -> String {
        count == 1 ? "1 workout" : "\(count) workouts"
    }

    static func sets(_ count: Int) -> String {
        count == 1 ? "1 set" : "\(count) sets"
    }

    static func number(_ value: Double) -> String {
        rounded(value).formatted(.number.precision(.fractionLength(0...2)))
    }

    private static func rounded(_ value: Double) -> Double {
        let result = (value * 100).rounded() / 100
        return result == 0 ? 0 : result   // never "-0"
    }

    static func value(_ value: Double?, unit: String) -> String {
        guard let value else { return "No measurement" }
        return "\(number(value)) \(unit)"
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = (seconds / 60).rounded(.down)
        let remainder = seconds.truncatingRemainder(dividingBy: 60)
        if minutes == 0 { return "\(number(remainder)) s" }
        if remainder == 0 { return "\(number(minutes)) min" }
        return "\(number(minutes)) min \(number(remainder)) s"
    }

    static func change(_ current: Double?, from previous: Double?, unit: String) -> String {
        guard let current, let previous else { return "Comparison unavailable" }
        let difference = rounded(current - previous)
        let sign = difference > 0 ? "+" : ""
        return "\(sign)\(number(difference)) \(unit) vs previous period"
    }

    static func activity(_ metric: WeeklyTrainingSummary.Metric, bucket: WeeklyTrainingSummary.Bucket,
                         weightUnit: String) -> String {
        switch metric {
        case .workouts: return workouts(bucket.workouts)
        case .sets: return sets(bucket.workingSets)
        case .volume: return value(bucket.volume, unit: "\(weightUnit) × reps")
        case .cardio: return bucket.cardioSeconds.map(duration) ?? "No measurement"
        }
    }
}

struct TrainingChartTap: View {
    let proxy: ChartProxy
    let onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(Theme.clear)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    guard let anchor = proxy.plotFrame else { return }
                    let plot = geometry[anchor]
                    let x = tap.location.x - plot.minX
                    guard (0...plot.width).contains(x),
                          let key: String = proxy.value(atX: x), let index = Int(key) else { return }
                    onSelect(index)
                })
                .accessibilityHidden(true)
        }
    }
}
