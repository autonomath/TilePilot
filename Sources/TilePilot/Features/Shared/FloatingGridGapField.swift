import SwiftUI

/// The room between windows that Floating Grid leaves. It has no page of its own, so it goes with the
/// other layouts.
struct FloatingGridGapField: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text("Gap in Floating Grid")
                .font(.callout)
                .foregroundStyle(.secondary)
            IntegerField(title: "Gap in Floating Grid", unit: "pt", value: $model.floatingGridGap, range: 0 ... 100)
        }
        .help("How much room the Floating Grid action leaves between windows")
    }
}
