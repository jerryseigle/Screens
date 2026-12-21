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
    private weak var sheet: UIActivityViewController?
    #endif
    #if os(macOS)
    private var picker: NSSharingServicePicker?
    #endif

    func open(_ url: URL) throws {
        #if os(macOS)
        // Pressing the button again while its menu closes opens it again, as any Mac menu button does.
        if file != nil { close() }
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
        if file != nil { close() }
        guard let window = OperatorInterface.activeWindow, var host = window.rootViewController else {
            throw StudioError("Open the Screens operator window to share a recording.")
        }
        while let shown = host.presentedViewController { host = shown }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in self?.file = nil }
        // On iPad the share sheet opens from the share button, or the middle of the window without one on screen.
        if let anchor, anchor.window != nil {
            sheet.popoverPresentationController?.sourceView = anchor
            sheet.popoverPresentationController?.sourceRect = anchor.bounds
        } else {
            sheet.popoverPresentationController?.sourceView = window
            sheet.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1)
        }
        self.sheet = sheet
        file = url
        host.present(sheet, animated: true)
        #endif
    }

    func close() {
        #if os(macOS)
        picker?.close()
        picker = nil
        #else
        sheet?.dismiss(animated: true)
        sheet = nil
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
#endif

#if os(iOS)
/// Sits behind the share button so the share sheet opens from it.
struct ShareAnchor: UIViewRepresentable {
    let share: RecordingSharePresenter

    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) { share.anchor = view }
}
#endif
