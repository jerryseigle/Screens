import Foundation
@testable import Screens

/// Checks that a library survives being split into cloud workspace records and put back together, that photo bytes
/// stay out of the records, and that an edit made elsewhere, such as in the browser version, comes back in.
/// Run with Scripts/check-cloud-records.sh after building the Mac app. Pass a records file from the cloud services'
/// changes endpoint to check records from a running workspace too.
@main
struct WorkspaceRecordsChecks {
    @MainActor static func main() throws {
        let session = StudioSession.sample
        let records = try WorkspaceRecords.make(from: session)
        precondition(records.keys.contains { $0.hasPrefix("service:") }, "The open service becomes a record.")
        precondition(!records.values.contains { $0.contains("\"data\":\"iVBOR") || $0.contains("\"data\":\"/9j/") }, "Photo bytes stay out of records.")
        let rebuilt = try WorkspaceRecords.apply(records, to: session)
        let again = try WorkspaceRecords.make(from: rebuilt)
        precondition(again == records, "Records put back together read the same.")

        // An edit made elsewhere arrives as JSON written by another program, with its own spacing and key order.
        guard let key = records.keys.first(where: { $0.hasPrefix("service:") }),
              var service = try JSONSerialization.jsonObject(with: Data(records[key]!.utf8)) as? JSONRecord else { fatalError("No service record.") }
        service["title"] = "Edited in the browser"
        var edited = records
        edited[key] = String(decoding: try JSONSerialization.data(withJSONObject: service, options: .prettyPrinted), as: UTF8.self)
        let changed = try WorkspaceRecords.apply(edited, to: session)
        precondition(changed.service.title == "Edited in the browser", "An edit from elsewhere comes back in.")
        precondition(changed.service.media.map(\.data) == session.service.media.map(\.data), "Photos keep their pictures from this computer.")

        // A computer that never had a photo knows its name but not its picture.
        var bare = session
        bare.service.media = []
        let elsewhere = try WorkspaceRecords.apply(records, to: bare)
        precondition(elsewhere.service.media.allSatisfy { $0.cloudMissing == true || $0.isLinked }, "Photos from another computer are marked as elsewhere.")
        try elsewhere.service.validate()

        try checkDeleting(session)
        try checkMusicAndLogo(session)
        try checkComputers(session)

        if CommandLine.arguments.count > 1 {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let changes = try JSONSerialization.jsonObject(with: data) as? JSONRecord ?? [:]
            var live = WorkspaceRecords.Records()
            for record in changes["records"] as? [JSONRecord] ?? [] {
                if let key = record["key"] as? String, let text = record["data"] as? String { live[key] = text }
            }
            do { _ = try WorkspaceRecords.apply(live, to: session); print("The workspace's \(live.count) records apply.") }
            catch { print("The workspace's records do not apply: \(error)"); exit(1) }
        }
        print("Verified cloud workspace records: round trip, media bytes left out and restored, edits from elsewhere, media from another computer, music and the logo, setting up each computer from anywhere, and deleting and restoring media everywhere.")
    }

    /// Runs a command on a library, as the app and Screens Cloud do.
    private static func run(_ name: String, _ args: JSONRecord, in session: inout StudioSession) throws -> JSONRecord {
        let command = PresentationCommands.named[name]!
        var state = CommandState(session: session)
        let result = try command.handle(&state, command.validate(args))
        try state.session.showSetup.validate()
        session = state.session
        return result
    }

    /// The church's Mac is set up from home and from the cloud, before and after it first opens the workspace, and no
    /// computer ever takes another's settings as its own.
    @MainActor private static func checkComputers(_ sample: StudioSession) throws {
        defer { ComputerSetups.thisComputer = nil; ComputerSetups.known = [] }
        ComputerSetups.known = [.init(id: "HOME", name: "Home Mac"), .init(id: "CHURCH", name: "Church Mac")]
        let mixer: JSONRecord = ["uid": "mixer", "name": "Mixer", "input_channels": 32, "output_channels": 0]
        func on<T>(_ computer: String?, _ body: () throws -> T) rethrows -> T { ComputerSetups.thisComputer = computer; return try body() }

        // At home, before the church's Mac has this version. Home keeps its own.
        var home = sample
        try on("HOME") {
            _ = try run("set_band_sync", ["vocal_channels": [2]], in: &home)
            for (command, args) in [("set_director", ["enabled": true, "wait_seconds": 9, "thinking": "autonomous", "sound_engine": "classic"] as JSONRecord), ("set_band_sync", ["vocal_channels": [5, 6]])] {
                let said = try run("set_up_computer", ["computer_id": "CHURCH", "command": command, "arguments": args], in: &home)
                precondition(said["applied"] as? Bool == false, "It waits for that computer.")
            }
            precondition(!home.showSetup.director.enabled && home.showSetup.band.followedChannels == [2], "Home's own settings stay.")
            let listed = try run("get_computer_setups", ["computer_id": "CHURCH"], in: &home)["computers"] as! [JSONRecord]
            precondition((listed[0]["director"] as! JSONRecord)["enabled"] as? Bool == true, "What waits is shown.")
            for (command, args) in [("create_timer", ["name": "No"] as JSONRecord), ("set_up_computer", [:]), ("set_director", ["wait_seconds": 900])] {
                precondition((try? run("set_up_computer", ["computer_id": "CHURCH", "command": command, "arguments": args], in: &home)) == nil, "\(command) is refused.")
            }
            ComputerSetups.travels = false
            precondition((try? run("set_up_computer", ["computer_id": "CHURCH", "command": "set_director"], in: &home)) == nil, "Not from a workspace that never leaves.")
            ComputerSetups.travels = true
            precondition((try? run("set_up_computer", ["computer_id": "NOBODY", "command": "set_director"], in: &home)) == nil, "Only a computer that exists.")
        }
        let sent = try on("HOME") { try WorkspaceRecords.make(from: home) }

        // The church's Mac opens the workspace and does it, keeping the rest of what it had.
        var church = sample
        church.showSetup.audio.musicLevel = 0.4
        ComputerSetups.devicesHere = ["audio": [mixer], "cameras": [JSONRecord]()]
        try on("CHURCH") {
            church = try WorkspaceRecords.apply(sent, to: church)
            precondition(church.showSetup.director.enabled && church.showSetup.director.waitSeconds == 9 && church.showSetup.director.soundEngine == "classic", "Director is on at church.")
            precondition(church.showSetup.band.followedChannels == [5, 6] && church.showSetup.audio.musicLevel == 0.4, "With its microphones, and its own sound.")
        }
        let back = try on("CHURCH") { try WorkspaceRecords.make(from: church) }
        precondition(back["show:computer/CHURCH/waiting"] == "[]", "Nothing waits any more.")
        precondition(back.keys.contains("show:computer/HOME/director"), "Home's settings pass through.")

        // The cloud, with every computer off, now chooses the microphone by name and changes the settings themselves.
        var cloud = try on(nil) { try WorkspaceRecords.apply(back, to: sample) }
        try on(nil) {
            let listed = try run("get_computer_setups", ["computer_id": "CHURCH"], in: &cloud)["computers"] as! [JSONRecord]
            precondition((listed[0]["audio_devices"] as! [JSONRecord])[0]["name"] as? String == "Mixer", "Its microphones are listed.")
            let said = try run("set_up_computer", ["computer_id": "CHURCH", "command": "set_band_sync", "arguments": ["vocal_device_uid": "mixer", "vocal_channels": [3]]], in: &cloud)
            precondition(said["applied"] as? Bool == true, "It is changed at once.")
        }
        let last = try on(nil) { try WorkspaceRecords.make(from: cloud) }
        try on("CHURCH") {
            church = try WorkspaceRecords.apply(last, to: church)
            precondition(church.showSetup.band.vocalDeviceUID == "mixer" && church.showSetup.band.followedChannels == [3] && church.showSetup.director.enabled, "And reaches the church.")
        }
        try on("HOME") {
            home = try WorkspaceRecords.apply(last, to: home)
            precondition(!home.showSetup.director.enabled && home.showSetup.band.followedChannels == [2] && home.showSetup.band.vocalDeviceUID.isEmpty, "Home is as it was.")
        }
    }

    /// The music library travels with its playlists, each computer keeps its own place for a file, and the logo's and
    /// the tracks' files are among the media that syncs.
    @MainActor private static func checkMusicAndLogo(_ sample: StudioSession) throws {
        let song = FileManager.default.temporaryDirectory.appendingPathComponent("Walk in \(UUID().uuidString).mp3")
        try Data([1, 2, 3]).write(to: song)
        defer { try? FileManager.default.removeItem(at: song) }
        let track = MusicTrack(id: "check-track-\(UUID().uuidString)", name: "Walk in", path: song.path, duration: 60)
        var booth = sample
        booth.showSetup.audio.tracks = [track]
        booth.showSetup.musicPlaylists = [MusicPlaylist(id: "list", name: "Before", trackIDs: [track.id])]
        booth.showSetup.logo = MediaAsset(id: "logo", name: "Logo.png", mimeType: "image/png", data: Data([9]))
        let synced = try WorkspaceRecords.mediaAssets(in: booth)
        precondition(synced.contains { $0.id == track.id && $0.mimeType == "audio/mpeg" && $0.isHere }, "Audio files sync.")
        precondition(synced.contains { $0.id == "logo" }, "The logo syncs.")

        let records = try WorkspaceRecords.make(from: booth)
        precondition(!records.values.contains { $0.contains(song.lastPathComponent) }, "Where a file is on one Mac stays there.")
        var laptop = sample
        laptop.showSetup.audio.musicLevel = 0.5
        laptop = try WorkspaceRecords.apply(records, to: laptop)
        let arrived = laptop.showSetup.audio.tracks
        precondition(arrived.count == 1 && arrived[0].path.isEmpty && arrived[0].asset.mimeType == "audio/mpeg", "Another computer gets the track.")
        precondition(arrived[0].file == nil, "Its audio waits for media sync.")
        precondition(laptop.showSetup.audio.musicLevel == 0.5, "Audio settings stay on each computer.")
        let agreed = try WorkspaceRecords.make(from: laptop)
        precondition(agreed.filter { $0.key.contains("track") } == records.filter { $0.key.contains("track") }, "Both computers agree on the track.")
        let copy = CloudMediaCache.file(id: track.id, mimeType: "audio/mpeg")
        try FileManager.default.createDirectory(at: CloudMediaCache.folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        precondition(arrived[0].file == copy, "The downloaded audio plays.")
        let back = try WorkspaceRecords.apply(records, to: booth)
        precondition(back.showSetup.audio.tracks[0].path == song.path, "This Mac keeps playing its own file.")

        // Deleting everywhere, and restoring from what travelled through the cloud.
        guard let taken = booth.takeOutMedia(track.id) else { fatalError("The track was not found.") }
        precondition(booth.showSetup.audio.tracks.isEmpty && booth.showSetup.musicPlaylists[0].trackIDs.isEmpty, "The track leaves its playlist.")
        precondition(taken.summary == "1 playlist" && taken.asset.mimeType == "audio/mpeg", "It says where it was used.")
        let saved = try JSONDecoder().decode(DeletedMediaCopy.self, from: JSONEncoder().encode(taken))
        booth.putBack(saved, asset: saved.asset)
        precondition(booth.showSetup.audio.tracks.map(\.id) == [track.id] && booth.showSetup.musicPlaylists[0].trackIDs == [track.id], "Restore puts it back in its playlist.")
        guard let logo = booth.takeOutMedia("logo") else { fatalError("The logo was not found.") }
        precondition(booth.showSetup.logo == nil && logo.summary == "the logo", "The logo can be deleted.")
        booth.putBack(logo, asset: logo.asset)
        precondition(booth.showSetup.logo?.id == "logo", "The logo comes back.")
    }

    /// A photo used every way Screens uses one leaves the whole library, and Restore puts it back as it was.
    @MainActor private static func checkDeleting(_ sample: StudioSession) throws {
        var session = sample
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        let photo = MediaAsset(id: MediaAsset.identifier(for: pixel), name: "Photo.png", mimeType: "image/png", data: pixel)
        // Bytes after the end of a PNG are ignored, which makes the same picture a different photo.
        let otherPixel = pixel + Data([0])
        let otherPhoto = MediaAsset(id: MediaAsset.identifier(for: otherPixel), name: "Other.png", mimeType: "image/png", data: otherPixel)
        session.service.media += [photo, otherPhoto]
        session.service.items[0].slides[0].backgroundMediaID = photo.id
        session.service.items[0].slides[0].triggersTheme = true
        var picture = SlideObject(text: "")
        picture.kind = .image
        picture.mediaID = photo.id
        session.service.items[0].slides[0].objects.insert(picture, at: 0)
        var saved = session.service.items[0]
        saved.id = "saved-item"
        session.savedPresentations = [LibraryPresentation(id: "saved", sourceServiceID: session.service.id, item: saved, media: session.service.media)]
        var archived = session.service
        archived.id = "archived"
        session.archivedServices = [archived]

        let before = session
        guard let copy = session.takeOutMedia(photo.id) else { fatalError("The photo was not found.") }
        let left = try WorkspaceRecords.mediaAssets(in: session)
        precondition(left.allSatisfy { $0.id != photo.id }, "The photo leaves every list.")
        precondition(session.libraryUses(ofMedia: photo.id) == nil, "Nothing uses it any more.")
        precondition(copy.homes.count == 3 && copy.uses.count == 6, "Each place it was used is remembered.")
        precondition(copy.asset.data.isEmpty, "The remembered copy leaves the picture itself in the cloud.")
        try session.service.validate()
        try session.validateServiceLibrary()

        // It travels through the cloud as text, as it does when another computer restores it.
        let arrived = try JSONDecoder().decode(DeletedMediaCopy.self, from: JSONEncoder().encode(copy))
        session.putBack(arrived, asset: photo)
        precondition(session.service.items == before.service.items, "Its slides are as they were.")
        precondition(session.service.media.contains(photo) && session.savedPresentations?[0].media.contains(photo) == true, "It is listed again.")
        precondition(session.archivedServices?[0].items == before.archivedServices?[0].items, "Other services are as they were.")
        try session.validateServiceLibrary()

        // A slide given other media since then keeps it, and a restore with nowhere to go still lists the photo.
        _ = session.takeOutMedia(photo.id)
        let other = otherPhoto.id
        session.service.items[0].slides[0].backgroundMediaID = other
        session.putBack(arrived, asset: photo)
        precondition(session.service.items[0].slides[0].backgroundMediaID == other, "Newer media on a slide stays.")
        var empty = StudioSession.sample
        empty.service.id = "another-service"
        empty.putBack(arrived, asset: photo)
        precondition(empty.service.media.contains { $0.id == photo.id }, "The open service lists it when its own service is gone.")
    }
}
