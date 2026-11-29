import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Shares one completed file through the system picker on the operator window.
@MainActor
final class RecordingSharePresenter: NSObject {
    private(set) var file: URL?
    #if os(macOS)
    private var picker: NSSharingServicePicker?
    #else
    private weak var activity: UIActivityViewController?
    #endif

    func open(_ url: URL) throws {
        guard file == nil else { throw StudioError("The recording share picker is already open.") }
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("The recording file has moved or is missing.") }
        #if os(macOS)
        guard let view = OperatorInterface.windows.allObjects.first(where: { $0.isVisible })?.contentView else {
            throw StudioError("Open the Screens operator window to share a recording.")
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        self.picker = picker
        file = url
        picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .maxY)
        #else
        guard let root = OperatorInterface.windows.allObjects.first(where: { $0.isKeyWindow })?.rootViewController else {
            throw StudioError("Open the Screens operator window to share a recording.")
        }
        var host = root
        while let top = host.presentedViewController { host = top }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
        }
        file = url
        activity = sheet
        sheet.completionWithItemsHandler = { [weak self, weak sheet] _, _, _, _ in
            Task { @MainActor in
                guard let self, self.activity === sheet else { return }
                self.file = nil
                self.activity = nil
            }
        }
        host.present(sheet, animated: true)
        #endif
    }

    func close() {
        #if os(macOS)
        picker?.close()
        picker = nil
        #else
        activity?.dismiss(animated: true)
        activity = nil
        #endif
        file = nil
    }
}

#if os(macOS)
extension RecordingSharePresenter: @preconcurrency NSSharingServicePickerDelegate {
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard picker === sharingServicePicker else { return }
        file = nil
        picker = nil
    }
}
#endif
