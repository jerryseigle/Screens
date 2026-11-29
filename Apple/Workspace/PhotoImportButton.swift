import SwiftUI

struct PhotoImportButton: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var files = ServiceFiles.shared
    let slideID: String
    let usage: String

    private var isChoosing: Bool {
        guard let request = files.operation, request.kind == .image,
              request.slideID == slideID, request.imageUsage == usage else { return false }
        return request.phase == .choosing || request.phase == .loading
    }

    var body: some View {
        Button {
            do { try store.perform("choose_slide_image", ["slide_id": slideID, "usage": usage]) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        } label: {
            if isChoosing { ProgressView().controlSize(.small) }
            else { Label("Import image", systemImage: "square.and.arrow.down").font(Desk.font(size: 11, weight: .medium)) }
        }
        .buttonStyle(.plain)
        .disabled(isChoosing)
    }
}
