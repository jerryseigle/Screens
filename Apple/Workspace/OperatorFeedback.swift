import SwiftUI

private struct OperatorFeedback<Value: Equatable>: ViewModifier {
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motionEnabled ? .easeOut(duration: 0.16) : nil, value: value)
    }
}

extension View {
    /// Apply to the highlight itself so content, layout and input keep their own timing.
    func operatorFeedback(for value: some Equatable) -> some View {
        modifier(OperatorFeedback(value: value))
    }
}
