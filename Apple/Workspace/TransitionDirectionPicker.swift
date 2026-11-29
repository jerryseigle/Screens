import SwiftUI

struct TransitionDirectionPicker: View {
    let spec: TransitionSpec
    let onChange: (TransitionDirection) -> Void

    var body: some View {
        Picker("Direction", selection: Binding(get: { spec.effectiveDirection }, set: onChange)) {
            ForEach(TransitionDirection.allCases, id: \.self) { direction in
                Text(direction.title).tag(direction)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("transition-direction")
    }
}

extension TransitionDirection {
    var title: String {
        self == .center ? "Center" : "From " + rawValue.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
