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
    /// The share button, where the picker opens. Without one on screen, as when a chatbot opens the picker from another
    /// page, it opens over the middle of the window.
    #if os(macOS)
    weak var anchor: NSView?
    #else
    weak var anchor: UIView?
    #endif
    #if os(macOS)
    private var picker: NSSharingServicePicker?
    #else
    private weak var activity: UIActivityViewController?
    #endif

    func open(_ url: URL) throws {
        #if os(macOS)
        // Pressing the button again while its menu closes opens it again, as any Mac menu button does.
        if file != nil { close() }
        #else
        guard file == nil else { throw StudioError("The recording share picker is already open.") }
        #endif
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("The recording file has moved or is missing.") }
        #if os(macOS)
        guard let view = OperatorInterface.windows.allObjects.first(where: { $0.isVisible })?.contentView else {
            throw StudioError("Open the Screens operator window to share a recording.")
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        self.picker = picker
        file = url
        if let anchor, anchor.window?.isVisible == true, !anchor.visibleRect.isEmpty {
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } else {
            picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .maxY)
        }
        #else
        guard let root = OperatorInterface.windows.allObjects.first(where: { $0.isKeyWindow })?.rootViewController else {
            throw StudioError("Open the Screens operator window to share a recording.")
        }
        var host = root
        while let top = host.presentedViewController { host = top }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            let source: UIView = anchor?.window == nil ? host.view : anchor ?? host.view
            popover.sourceView = source
            popover.sourceRect = source === anchor ? source.bounds : CGRect(x: source.bounds.midX, y: source.bounds.midY, width: 1, height: 1)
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

/// Sits behind the share button so the system picker opens from it.
#if os(macOS)
struct ShareAnchor: NSViewRepresentable {
    let share: RecordingSharePresenter

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { share.anchor = view }
}
#else
struct ShareAnchor: UIViewRepresentable {
    let share: RecordingSharePresenter

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { share.anchor = view }
}
#endif
