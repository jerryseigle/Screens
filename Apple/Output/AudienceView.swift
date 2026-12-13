import SwiftUI

struct AudienceView: View {
    @ObservedObject var store: StudioStore
    let outputID: String

    var body: some View {
        ZStack {
            Color.black
            if let output = store.ownOutputs.first(where: { $0.id == outputID }) {
                GeometryReader { screen in
                    OutputSurface(output: output, screenAspect: screen.size.height > 0 ? screen.size.width / screen.size.height : nil)
                        .environment(\.showsThisMac, true)
                        .frame(width: screen.size.width, height: screen.size.height)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}
