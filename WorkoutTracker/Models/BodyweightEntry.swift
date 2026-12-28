import Foundation
import SwiftData

@Model
final class BodyweightEntry {
    var id: UUID = UUID()
    var day: String
    var kilograms: Double

    init(day: String, kilograms: Double) {
        self.day = day
        self.kilograms = kilograms
    }
}
