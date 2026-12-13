import SwiftUI

struct AudienceView: View {
    @ObservedObject var store: StudioStore
    let outputID: String

    var body: some View {
        ZStack {
            Color.black
            if let output = store.ownOutputs.first(where: { $0.id == outputID }) {
                OutputSurface(output: output).environment(\.showsThisMac, true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}
