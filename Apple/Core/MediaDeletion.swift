import Foundation

/// What a deleted image, video or audio track looked like in the library: the media lists it was in, and each slide,
/// layout and playlist that used it. Recently Deleted keeps it so Restore can put the media back everywhere, on any computer.
struct DeletedMediaCopy: Codable, Equatable {
    /// A service, a saved presentation or a theme layout.
    enum Home: Codable, Hashable { case service(String), presentation(String), layout(String) }
    enum Role: Codable, Equatable {
        /// The slide's Media cue, with whether its design also started.
        case slideMedia(startsDesign: Bool?)
        /// An image or video object, whole, at its place in the slide.
        case object(SlideObject, index: Int)
        /// A shape or text box filled with it.
        case fill(objectID: String, style: String?)
        /// A layout's media action.
        case layoutAction
    }
    struct Use: Codable, Equatable {
        var home: Home
        /// The slide, or the layout itself.
        var slideID: String
        var role: Role
    }

    /// A playlist that had the track, and its place there.
    struct PlaylistPlace: Codable, Equatable { var playlistID: String; var index: Int }

    /// The file without its bytes, which are in the cloud.
    var asset: MediaAsset
    /// The music library's track, for audio.
    var track: MusicTrack?
    var playlists: [PlaylistPlace]?
    /// It was the logo.
    var isLogo: Bool?
    var homes: [Home] = []
    var uses: [Use] = []

    /// Plain words for where it is used, such as "3 slides in 2 presentations".
    var summary: String {
        func count(_ value: Int, _ one: String, _ many: String) -> String? { value == 0 ? nil : "\(value) " + (value == 1 ? one : many) }
        let slides = Set(uses.compactMap { use -> String? in if case .layout = use.home { nil } else { use.slideID } })
        let layouts = Set(uses.compactMap { use -> String? in if case .layout(let id) = use.home { id } else { nil } })
        let lists = Set((playlists ?? []).map(\.playlistID)).count
        return [count(slides.count, "slide", "slides"), count(layouts.count, "theme layout", "theme layouts"), count(lists, "playlist", "playlists"),
                isLogo == true ? "the logo" : nil].compactMap { $0 }.joined(separator: " and ")
    }
}

extension StudioSession {
    /// Where an image, video or audio file is used in every service, saved presentation and theme layout. Nil when the library
    /// doesn't have it.
    func libraryUses(ofMedia id: String) -> DeletedMediaCopy? {
        var copy = self
        return copy.takeOutMedia(id)
    }

    /// Takes an image, video or audio file out of the whole library: every media list, and every slide and layout that uses it.
    /// Displays keep showing it until they change. Returns what putBack needs, or nil when the library doesn't have it.
    mutating func takeOutMedia(_ id: String) -> DeletedMediaCopy? {
        var found: MediaAsset?
        var homes: [DeletedMediaCopy.Home] = []
        var uses: [DeletedMediaCopy.Use] = []

        func list(_ media: inout [MediaAsset], _ home: DeletedMediaCopy.Home) {
            guard let asset = media.first(where: { $0.id == id }) else { return }
            if found == nil || (found?.path == nil && asset.path != nil) { found = asset }
            homes.append(home)
            media.removeAll { $0.id == id }
        }
        func objects(_ objects: inout [SlideObject], _ home: DeletedMediaCopy.Home, _ slideID: String) {
            // Whole objects first, so a removed object's own fill isn't recorded twice.
            for (index, object) in objects.enumerated() where object.mediaID == id {
                uses.append(.init(home: home, slideID: slideID, role: .object(object, index: index)))
            }
            objects.removeAll { $0.mediaID == id }
            for index in objects.indices where objects[index].style?.text("fill_media_id") == id {
                uses.append(.init(home: home, slideID: slideID, role: .fill(objectID: objects[index].id, style: objects[index].style?.text("fill_style"))))
                objects[index].style?.set("fill_media_id", nil)
                if objects[index].style?.text("fill_style") == ObjectFillKind.media.rawValue {
                    objects[index].style?.set("fill_style", .text(ObjectFillKind.none.rawValue))
                }
            }
        }
        func slides(_ slides: inout [StudioSlide], _ home: DeletedMediaCopy.Home) {
            for index in slides.indices {
                if slides[index].backgroundMediaID == id {
                    uses.append(.init(home: home, slideID: slides[index].id, role: .slideMedia(startsDesign: slides[index].triggersTheme)))
                    slides[index].backgroundMediaID = nil
                    slides[index].triggersTheme = false
                }
                objects(&slides[index].objects, home, slides[index].id)
            }
        }
        func plan(_ plan: inout ServicePlan) {
            let home = DeletedMediaCopy.Home.service(plan.id)
            for item in plan.items.indices { slides(&plan.items[item].slides, home) }
            list(&plan.media, home)
        }

        plan(&service)
        for index in (archivedServices ?? []).indices { plan(&archivedServices![index]) }
        for index in (savedPresentations ?? []).indices {
            let home = DeletedMediaCopy.Home.presentation(savedPresentations![index].id)
            slides(&savedPresentations![index].item.slides, home)
            list(&savedPresentations![index].media, home)
        }
        for index in (presentationThemeLibrary ?? []).indices {
            let layout = presentationThemeLibrary![index].id
            let home = DeletedMediaCopy.Home.layout(layout)
            if presentationThemeLibrary![index].mediaAction == id {
                uses.append(.init(home: home, slideID: layout, role: .layoutAction))
                presentationThemeLibrary![index].mediaAction = nil
            }
            objects(&presentationThemeLibrary![index].elements, home, layout)
            list(&presentationThemeLibrary![index].media, home)
        }
        var isLogo: Bool?
        if let logo = show?.logo, logo.id == id {
            if found == nil { found = logo }
            isLogo = true
            show?.logo = nil
        }
        if let track = show?.audio.tracks.first(where: { $0.id == id }) { return takeOut(track) }
        guard var asset = found else { return nil }
        asset.data = Data()
        asset.cloudMissing = nil
        return DeletedMediaCopy(asset: asset, isLogo: isLogo, homes: homes, uses: uses)
    }

    /// Takes a track out of the music library and its playlists. A timeline that plays it shows it as missing until it
    /// is restored.
    private mutating func takeOut(_ track: MusicTrack) -> DeletedMediaCopy {
        var places: [DeletedMediaCopy.PlaylistPlace] = []
        for index in showSetup.musicPlaylists.indices {
            let playlist = showSetup.musicPlaylists[index]
            places += playlist.trackIDs.enumerated().filter { $0.element == track.id }.map { .init(playlistID: playlist.id, index: $0.offset) }
            showSetup.musicPlaylists[index].trackIDs.removeAll { $0 == track.id }
        }
        showSetup.audio.tracks.removeAll { $0.id == track.id }
        var shared = track
        shared.fileType = track.kind
        shared.path = ""
        var asset = track.asset
        asset.path = nil
        return DeletedMediaCopy(asset: asset, track: shared, playlists: places)
    }

    private mutating func putBack(_ track: MusicTrack, in places: [DeletedMediaCopy.PlaylistPlace]) {
        if !showSetup.audio.tracks.contains(where: { $0.id == track.id }) { showSetup.audio.tracks.append(track) }
        for place in places {
            guard let index = showSetup.musicPlaylists.firstIndex(where: { $0.id == place.playlistID }) else { continue }
            let count = showSetup.musicPlaylists[index].trackIDs.count
            showSetup.musicPlaylists[index].trackIDs.insert(track.id, at: min(place.index, count))
        }
    }

    /// Puts a deleted media file back in its media lists and on its slides and layouts, as Restore does. Places
    /// that were deleted or given other media since then are left alone. `asset` carries the bytes when this computer
    /// has them.
    mutating func putBack(_ copy: DeletedMediaCopy, asset: MediaAsset) {
        if let track = copy.track { return putBack(track, in: copy.playlists ?? []) }
        if copy.isLogo == true, showSetup.logo == nil { showSetup.logo = asset }
        func list(_ media: inout [MediaAsset], _ home: DeletedMediaCopy.Home) {
            if copy.homes.contains(home), !media.contains(where: { $0.id == asset.id }) { media.append(asset) }
        }
        func objects(_ objects: inout [SlideObject], _ uses: [DeletedMediaCopy.Use]) {
            for use in uses {
                switch use.role {
                case .object(let object, let index):
                    if !objects.contains(where: { $0.id == object.id }) { objects.insert(object, at: min(index, objects.count)) }
                case .fill(let objectID, let style):
                    guard let index = objects.firstIndex(where: { $0.id == objectID }), (objects[index].style?.text("fill_media_id") ?? "").isEmpty else { continue }
                    objects[index].style?.set("fill_media_id", .text(asset.id))
                    if let style { objects[index].style?.set("fill_style", .text(style)) }
                case .slideMedia, .layoutAction: continue
                }
            }
        }
        func slides(_ slides: inout [StudioSlide], _ home: DeletedMediaCopy.Home) {
            for index in slides.indices {
                let uses = copy.uses.filter { $0.home == home && $0.slideID == slides[index].id }
                for use in uses {
                    guard case .slideMedia(let startsDesign) = use.role, slides[index].backgroundMediaID == nil else { continue }
                    slides[index].backgroundMediaID = asset.id
                    slides[index].triggersTheme = startsDesign
                }
                objects(&slides[index].objects, uses)
            }
        }
        func plan(_ plan: inout ServicePlan) {
            let home = DeletedMediaCopy.Home.service(plan.id)
            list(&plan.media, home)
            for item in plan.items.indices { slides(&plan.items[item].slides, home) }
        }

        plan(&service)
        for index in (archivedServices ?? []).indices { plan(&archivedServices![index]) }
        for index in (savedPresentations ?? []).indices {
            let home = DeletedMediaCopy.Home.presentation(savedPresentations![index].id)
            list(&savedPresentations![index].media, home)
            slides(&savedPresentations![index].item.slides, home)
        }
        for index in (presentationThemeLibrary ?? []).indices {
            let layout = presentationThemeLibrary![index].id
            let uses = copy.uses.filter { $0.home == .layout(layout) }
            guard !uses.isEmpty else { continue }
            objects(&presentationThemeLibrary![index].elements, uses)
            if uses.contains(where: { $0.role == .layoutAction }), presentationThemeLibrary![index].mediaAction == nil {
                presentationThemeLibrary![index].mediaAction = asset.id
            }
            // A layout carries only the media it uses, so it goes back only where a use did.
            if presentationThemeLibrary![index].elements.contains(where: { $0.referencedMediaIDs.contains(asset.id) })
                || presentationThemeLibrary![index].mediaAction == asset.id {
                list(&presentationThemeLibrary![index].media, .layout(layout))
            }
        }
        // A service or presentation deleted since then can't take it back, so the open service does.
        let listed = service.media + (archivedServices ?? []).flatMap(\.media) + (savedPresentations ?? []).flatMap(\.media)
        if !listed.contains(where: { $0.id == asset.id }) { service.media.append(asset) }
    }
}

extension PresentationCommands {
    static let mediaDeletionCommands: [CommandDefinition] = [
        CommandDefinition("get_media_library_uses", "Say where an image, video or audio file is used in every service, saved presentation and theme layout, as the question before Delete… in the Media bin does. get_media_uses looks only in the open service.",
                          [mediaID], result: CommandField.structure([
                            CommandField("slides", "integer", "Slides that use it."), CommandField("layouts", "integer", "Theme layouts that use it."),
                            CommandField("summary", "string", "The same in words. Empty when nothing uses it.")
                          ]), readOnly: true) { state, args in
            guard let copy = state.session.libraryUses(ofMedia: args.string("media_id")) else { throw StudioError("Choose media from list_media.") }
            let layouts = Set(copy.uses.compactMap { use -> String? in if case .layout = use.home { use.slideID } else { nil } })
            let slides = Set(copy.uses.map(\.slideID)).subtracting(layouts)
            return ["slides": slides.count, "layouts": layouts.count, "summary": copy.summary]
        },
        CommandDefinition("remove_media_everywhere", "Take an image, video or audio file out of every service, saved presentation and theme layout in this library, and off the slides and layouts that use it. One undo step. Displays showing it keep it until they change. In a cloud workspace use delete_media, which also moves the stored file to Recently Deleted on every computer.",
                          [mediaID], result: CommandField.structure([CommandField("removed", "boolean", "The media left the library."),
                                                                      CommandField("summary", "string", "What used it, in words. Empty when nothing did.")]), draftEdit: true) { state, args in
            guard let copy = state.session.takeOutMedia(args.string("media_id")) else { throw StudioError("Choose media from list_media.") }
            return ["removed": true, "summary": copy.summary]
        },
        CommandDefinition("put_back_media", "Put an image, video or audio file taken out by remove_media_everywhere back in its media lists and on its slides and layouts. restore_deleted_media uses this with the copy Recently Deleted kept; use that command to bring back deleted media. One undo step.",
                          [CommandField("copy", "string", "What the media looked like in the library, as JSON text kept by Recently Deleted.")],
                          result: CommandField.structure([mediaID]), draftEdit: true) { state, args in
            guard let copy = try? JSONDecoder().decode(DeletedMediaCopy.self, from: Data(args.string("copy").utf8)) else {
                throw StudioError("Restore this file with restore_deleted_media.")
            }
            var asset = copy.asset
            // Its bytes come from this computer's downloaded copy, or arrive with media sync.
            if copy.track == nil, asset.path == nil {
                if let data = CloudMediaCache.embeddableData(id: asset.id, mimeType: asset.mimeType) { asset.data = data } else { asset.cloudMissing = true }
            }
            state.session.putBack(copy, asset: asset)
            try state.session.validateServiceLibrary()
            return ["media_id": asset.id]
        }
    ]
}
