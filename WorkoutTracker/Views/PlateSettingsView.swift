import SwiftUI

struct PlateSettings: DynamicProperty {
    @AppStorage("barWeightKg") var barWeight = PlateCalculator.defaultBarWeight
    @AppStorage("platePairsKg") private var encodedPairs = Data()

    var platePairs: [Double] {
        get { (try? JSONDecoder().decode([Double].self, from: encodedPairs)) ?? PlateCalculator.defaultPlatePairs }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { encodedPairs = data }
        }
    }

    var calculator: PlateCalculator { PlateCalculator(barWeight: barWeight, platePairs: platePairs) }

    static func kilogramsPerUnit(_ unit: String) -> Double { unit == "lb" ? 0.45359237 : 1 }

    static func weightText(_ weight: Double, unit: String = "kg") -> String {
        "\(weight.formatted(.number.precision(.fractionLength(0...3)))) \(unit)"
    }
}

struct PlateSettingsView: View {
    private var settings = PlateSettings()
    @State private var newPlate: Double?

    var body: some View {
        let pairs = settings.platePairs
        let weights = Set(PlateCalculator.defaultPlatePairs + pairs).sorted(by: >)
        Form {
            Section("Bar") {
                DoubleField("Bar weight (kg)", value: Binding(
                    get: { settings.barWeight },
                    set: { if let weight = $0, weight.isFinite, weight > 0 { settings.barWeight = weight } }
                ))
            }
            .listRowBackground(Theme.card)

            Section("Available plate pairs") {
                ForEach(weights, id: \.self) { weight in
                    let count = pairs.filter { $0 == weight }.count
                    Stepper(value: Binding(get: { count }, set: { setPairCount($0, weight: weight) }), in: 0...Int.max) {
                        LabeledContent(PlateSettings.weightText(weight), value: count == 1 ? "1 pair" : "\(count) pairs")
                    }
                }
                DoubleField("Custom plate weight (kg)", value: $newPlate)
                Button("Add pair") {
                    guard let weight = newPlate.flatMap(PlateCalculator.normalizedPlateWeight) else { return }
                    settings.platePairs.append(weight)
                    newPlate = nil
                }
                .disabled(newPlate.flatMap(PlateCalculator.normalizedPlateWeight) == nil)
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Bar & plates")
        .navigationBarTitleDisplayMode(.inline)
        .numberPadDoneButton()
    }

    private func setPairCount(_ count: Int, weight: Double) {
        var pairs = settings.platePairs.filter { $0 != weight }
        pairs.append(contentsOf: repeatElement(weight, count: count))
        settings.platePairs = pairs
    }
}

struct PlateCalculatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let target: Double
    let unit: String
    let calculator: PlateCalculator
    let onUseWeight: (Double) -> Void

    var body: some View {
        let conversion = PlateSettings.kilogramsPerUnit(unit)
        let loading = calculator.closest(to: target * conversion)
        NavigationStack {
            List {
                Section {
                    LabeledContent("Target", value: PlateSettings.weightText(target, unit: unit))
                    LabeledContent("Bar", value: PlateSettings.weightText(calculator.barWeight))
                    if let loading {
                        let load = loading.totalWeight / conversion
                        LabeledContent("Loadable total", value: PlateSettings.weightText(load, unit: unit))
                        if abs(load - target) > 0.000_001 {
                            Button("Use \(PlateSettings.weightText(load, unit: unit))") {
                                onUseWeight(load)
                                dismiss()
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)

                if let loading {
                    Section("Plates per side") {
                        if loading.platesPerSide.isEmpty {
                            Text("Empty bar").foregroundStyle(Theme.secondaryText)
                        } else {
                            let platesByWeight = Dictionary(grouping: loading.platesPerSide, by: { $0 })
                            ForEach(platesByWeight.keys.sorted(by: >), id: \.self) { weight in
                                LabeledContent(PlateSettings.weightText(weight), value: "× \(platesByWeight[weight]?.count ?? 0)")
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .themedList()
            .navigationTitle("Plate calculator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
