import SwiftUI

/// Retains the exact target the volunteer is being asked to remove, even if another selection changes.
@MainActor
final class OperatorRemoval: ObservableObject {
    enum Kind: String, CaseIterable {
        case presentation, display
        case themeLayout = "theme_layout", themeGallery = "theme_gallery"
        /// An image, video or audio file in the service's media library.
        case media
        /// An image, video or audio file in a cloud workspace, deleted on every computer.
        case mediaEverywhere = "media_everywhere"
    }
    struct Request {
        let kind: Kind
        let id: String
        let title: String
        let serviceID: String
        let form: FormLocation?
        /// Layouts that go with a theme gallery.
        var layoutIDs: Set<String> = []
        /// Where media being removed is still used.
        var mediaUses = MediaUses()
        /// Where media being deleted on every computer is used, across every service, presentation and layout.
        var libraryUses: DeletedMediaCopy?
        /// Its file is in the cloud, so it waits in Recently Deleted.
        var isStored = false
        /// Asked from the Settings window, so the question shows there and not behind it.
        var inSettings = false
        var layoutCount: Int { layoutIDs.count }
    }

    static let shared = OperatorRemoval()
    @Published private(set) var pending: Request?

    func register(in store: StudioStore) {
        let kind = CommandField("kind", "string", "Thing being removed.", choices: Kind.allCases.map(\.rawValue))
        let id = CommandField("target_id", "string", "Presentation, display, theme layout, theme gallery or media library ID.")
        let form = CommandField("form", "string", "Optional form to close after removal.", required: false, choices: FormLocation.allCases.map(\.rawValue))
        let place = CommandField("place", "string", "The window that asks. Defaults to the operator window.", required: false, choices: ["workspace", "settings"])
        let result = CommandField.structure([
            CommandField("open", "boolean", "A removal confirmation is open."), place,
            CommandField("kind", schema: kind.schema, required: false), CommandField("target_id", schema: id.schema, required: false), form,
            CommandField("title", "string", "Name shown in the confirmation.", required: false),
            CommandField("layout_count", "integer", "Layouts in the theme gallery being deleted.", required: false),
            CommandField("media_uses", "integer", "Places in the service that still use the media being removed. Confirming takes it out of them.", required: false),
            CommandField("media_usage", schema: MediaUses.schema, required: false),
            CommandField("question", "string", "Question shown to the operator.", required: false),
            CommandField("confirm_label", "string", "Title of the confirmation button.", required: false),
            CommandField("message", "string", "Warning shown in the confirmation.", required: false)
        ])
        func state() -> JSONRecord {
            guard let pending else { return ["open": false] }
            var value: JSONRecord = ["open": true, "kind": pending.kind.rawValue, "target_id": pending.id, "title": pending.title,
                                     "message": pending.message, "question": pending.question, "confirm_label": pending.confirmation]
            if let form = pending.form { value["form"] = form.rawValue }
            value["place"] = pending.inSettings ? "settings" : "workspace"
            if pending.kind == .themeGallery { value["layout_count"] = pending.layoutCount }
            if pending.kind == .media {
                value["media_uses"] = pending.mediaUses.total
                value["media_usage"] = pending.mediaUses.record
            }
            if pending.kind == .mediaEverywhere { value["media_uses"] = pending.libraryUses?.uses.count ?? 0 }
            return value
        }
        store.registerNativeTool(name: "get_operator_removal", description: "Read the open confirmation for removing a presentation, display, theme layout, theme gallery or media library item.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "request_operator_removal", description: "Show a confirmation for deleting a presentation, removing a display, deleting a theme layout or a theme gallery with its layouts, removing an image, video or audio file from the media library, or in a cloud workspace deleting one on every computer (media_everywhere). Nothing is deleted until it is confirmed.",
                                 inputs: CommandField.structure([kind, id, form, place]), outputSchema: result) { [weak store, self] args in
            guard let store, let kind = Kind(rawValue: args["kind"] as? String ?? ""), let id = args["target_id"] as? String else {
                throw StudioError("Choose what to remove.")
            }
            guard pending == nil else { throw StudioError("Finish the current removal confirmation first.") }
            let title: String
            var layoutIDs: Set<String> = []
            var mediaUses = MediaUses()
            var libraryUses: DeletedMediaCopy?
            switch kind {
            case .mediaEverywhere:
                guard CloudMedia.shared.deletesEverywhere else { throw StudioError("Open a cloud workspace first, or use media to remove it from this service.") }
                guard let copy = store.session.libraryUses(ofMedia: id) else { throw StudioError("Choose something in the media library.") }
                title = copy.asset.name
                libraryUses = copy
            case .media:
                guard let asset = store.service.media.first(where: { $0.id == id }) else { throw StudioError("Choose something in the media library.") }
                title = asset.name
                mediaUses = store.service.uses(ofMedia: id)
            case .presentation:
                guard let item = store.service.items.first(where: { $0.id == id }) else { throw StudioError("Choose an existing presentation.") }
                title = item.title
            case .display:
                guard store.ownOutputs.count > 1, let output = store.ownOutputs.first(where: { $0.id == id }) else { throw StudioError("Choose a display. Keep at least one configured display.") }
                title = output.name
            case .themeLayout:
                guard let theme = store.presentationThemes.first(where: { $0.id == id }) else { throw StudioError("Choose a layout from the theme library.") }
                guard !store.usesPresentationTheme(id) else {
                    throw StudioError("This theme is assigned to a display or saved Look. Choose another theme there first.")
                }
                title = theme.name
            case .themeGallery:
                guard let gallery = store.presentationThemeGalleries.first(where: { $0.id == id }) else { throw StudioError("Choose a gallery from the theme library.") }
                guard id != PresentationThemeGallery.defaultID else { throw StudioError("Keep the default gallery for layouts without another gallery.") }
                title = gallery.name
                layoutIDs = Set(store.presentationThemes(in: id).map(\.id))
            }
            let form = (args["form"] as? String).flatMap(FormLocation.init(rawValue:))
            if let form, OperatorFormDrafts.shared.drafts[form]?.target["item_id"] as? String != id {
                throw StudioError("The form does not edit this presentation.")
            }
            pending = Request(kind: kind, id: id, title: title, serviceID: store.service.id, form: form, layoutIDs: layoutIDs, mediaUses: mediaUses,
                              libraryUses: libraryUses, isStored: kind == .mediaEverywhere && CloudMedia.shared.isStored(id), inSettings: args["place"] as? String == "settings")
            return state()
        }
        store.registerNativeTool(name: "resolve_operator_removal", description: "Confirm or cancel the visible removal. Supply its target ID to protect against changes by another operator.",
                                 inputs: CommandField.structure([id, CommandField("confirm", "boolean", "True removes the target; false closes the dialog."),
                                                                 CommandField("keep_layouts", "boolean", "When confirming a theme gallery, move its layouts to the default gallery instead of deleting them.", required: false)]),
                                 outputSchema: result) { [weak store, self] args in
            guard let store, let pending, pending.id == args["target_id"] as? String else { throw StudioError("That confirmation is no longer open.") }
            if args["confirm"] as? Bool == true {
                switch pending.kind {
                case .presentation:
                    guard store.service.id == pending.serviceID else { throw StudioError("The service changed. Cancel this confirmation and choose the presentation again.") }
                    try store.perform("delete_presentation", ["item_id": pending.id])
                    if let form = pending.form, OperatorFormDrafts.shared.drafts[form]?.target["item_id"] as? String == pending.id {
                        if form == .sidebar { try store.perform("set_service_sidebar", ["tab": "service"]) }
                        else { try store.perform("open_workspace_view", ["view": "run"]) }
                    }
                case .display:
                    try store.perform("remove_output", ["output_id": pending.id])
                case .media:
                    self.pending = nil
                    guard store.service.id == pending.serviceID,
                          Set(store.service.uses(ofMedia: pending.id).locations) == Set(pending.mediaUses.locations) else {
                        throw StudioError("The service or the slides using this media changed. Review its uses and request removal again.")
                    }
                    try store.perform("remove_media", ["media_id": pending.id, "clear_uses": true])
                case .mediaEverywhere:
                    self.pending = nil
                    guard store.session.libraryUses(ofMedia: pending.id)?.uses == pending.libraryUses?.uses else {
                        throw StudioError("The slides using this media changed. Review its uses and delete it again.")
                    }
                    try store.perform("delete_media", ["media_id": pending.id])
                case .themeLayout, .themeGallery:
                    // The dialog has already left the screen, so a refused deletion must not bring it back.
                    self.pending = nil
                    if pending.kind == .themeLayout {
                        try store.perform("delete_presentation_theme", ["theme_id": pending.id])
                    } else {
                        let current = Set(store.presentationThemes(in: pending.id).map(\.id))
                        guard current == pending.layoutIDs else {
                            throw StudioError("The layouts in this gallery changed. Review the gallery and request removal again.")
                        }
                        try store.perform("delete_theme_gallery", ["gallery_id": pending.id, "delete_layouts": args["keep_layouts"] as? Bool != true])
                    }
                }
            }
            self.pending = nil
            return state()
        }
    }
}

extension OperatorRemoval.Request {
    var layoutsPhrase: String { layoutCount == 1 ? "1 layout" : "\(layoutCount) layouts" }

    var question: String {
        switch kind {
        case .display: "Remove this display?"
        case .presentation: "Remove this item and its slides?"
        case .themeLayout: "Delete “\(title)”?"
        case .themeGallery: layoutCount == 0 ? "Delete “\(title)”?" : "Delete “\(title)” and its \(layoutsPhrase)?"
        case .media: "Remove “\(title)” from the media library?"
        case .mediaEverywhere: "Delete “\(title)” from all computers?"
        }
    }

    var message: String {
        switch kind {
        case .display: "This closes the output window for " + title + "."
        case .presentation: title
        case .themeLayout: "Are you sure you want to delete this layout? Slides already formatted with it keep their design."
        case .themeGallery:
            layoutCount == 0 ? "This gallery is empty."
                : "This gallery has \(layoutsPhrase). Deleting it deletes " + (layoutCount == 1 ? "that layout" : "all of them") + " too. Are you sure?"
        case .media:
            mediaUses.total == 0 ? "No slides use it. You can import it again later."
                : "It is still used by " + mediaUses.summary + ". Removing it takes it out of them as well."
        case .mediaEverywhere:
            [(libraryUses?.summary).flatMap { $0.isEmpty ? nil : "It is used in " + $0 + " and leaves there too." } ?? "Nothing uses it.",
             isStored ? "You can restore it from Recently Deleted on the Screens Cloud website for 30 days." : "It isn't in the cloud yet, so only Undo can bring it back."].joined(separator: " ")
        }
    }

    var confirmation: String {
        switch kind {
        case .display, .presentation: "Remove " + title
        case .themeLayout: "Delete Layout"
        case .themeGallery: layoutCount == 0 ? "Delete Gallery" : "Delete Gallery and " + layoutsPhrase.capitalized
        case .media: "Remove from Library"
        case .mediaEverywhere: "Delete from All Computers"
        }
    }
}

/// Asks before something is removed, in the window it was asked from.
struct OperatorRemovalDialog: ViewModifier {
    let store: StudioStore
    var inSettings = false
    @ObservedObject private var removal = OperatorRemoval.shared

    func body(content: Content) -> some View {
        let request = removal.pending.flatMap { $0.inSettings == inSettings ? $0 : nil }
        return content.confirmationDialog(request?.question ?? "", isPresented: Binding(get: { request != nil }, set: { presenting in
            if !presenting, let request {
                // Allow the button to apply its decision before a system dismissal falls back to Cancel.
                Task { @MainActor in if removal.pending?.id == request.id { decide(false, request) } }
            }
        }), presenting: request) { request in
            Button(request.confirmation, role: .destructive) { decide(true, request) }
            if request.kind == .themeGallery, request.layoutCount > 0 {
                let home = store.presentationThemeGalleries.first { $0.id == PresentationThemeGallery.defaultID }?.name ?? "General"
                Button("Keep Layouts in " + home) { decide(true, request, keepingLayouts: true) }
            }
            Button("Cancel", role: .cancel) { decide(false, request) }
        } message: { request in
            Text(request.message)
        }
    }

    private func decide(_ confirm: Bool, _ request: OperatorRemoval.Request, keepingLayouts: Bool = false) {
        var fields: JSONRecord = ["target_id": request.id, "confirm": confirm]
        if keepingLayouts { fields["keep_layouts"] = true }
        do { try store.perform("resolve_operator_removal", fields) }
        catch { ServiceFiles.shared.report(error.localizedDescription, inSettings: inSettings) }
    }
}
