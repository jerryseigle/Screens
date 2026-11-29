import SwiftUI

struct AudienceView: View {
    @ObservedObject var store: StudioStore
    let outputID: String

    var body: some View {
        ZStack {
            Color.black
            if let output = store.outputs.first(where: { $0.id == outputID }) {
                LiveProgramView(output: output)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}
