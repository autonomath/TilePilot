import SwiftUI

/// A small number to type, with its unit and arrows that change it.
struct IntegerField: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        formatter.maximum = 100
        return formatter
    }()

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            TextField(title, value: $value, formatter: Self.formatter)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 52)

            Text(unit)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Stepper(title, value: $value, in: range)
                .labelsHidden()
                .controlSize(.small)
        }
    }
}
