import Combine
import Foundation

/// Starts every show service and keeps each in step with its settings: listening ports, MIDI, NDI outputs,
/// following ProPresenter, the band-following inputs and the sound routing.
@MainActor
enum ShowServices {
    private static var observations: [AnyCancellable] = []

    static func register(in store: StudioStore) {
        ShowAutomation.shared.register(in: store)
        ChangesCommands.register(in: store)
        AudioDevices.register(in: store)
        MusicPlayer.shared.register(in: store)
        Outbound.register(in: store)
        ControlInbox.shared.register(in: store)
        MIDIControl.shared.register(in: store)
        NetworkControl.shared.register(in: store)
        ProPresenterLinkService.shared.register(in: store)
        LiveSources.shared.register(in: store)
        NDIOutputs.shared.register(in: store)
        SDIOutputs.shared.register(in: store)
        BandFollowing.shared.register(in: store)
        ImportCommands.register(in: store)
        PraiseChartsConnection.shared.register(in: store)
        DocumentReader.register(in: store)
        MediaFolders.register(in: store)
        Graphics.register(in: store)
        LibraryManager.shared.register(in: store)
        ShowWorkspaceCommands.register(in: store)
    }

    /// Starts the services that touch devices and the network. Not used by tests or the command list.
    static func start(_ store: StudioStore) {
        let setup = store.sessionChanges.map(\.showSetup).removeDuplicates()
        observations = [
            setup.map(\.control).removeDuplicates().sink { _ in MIDIControl.shared.refresh() },
            setup.sink { NetworkControl.shared.apply($0) },
            setup.map(\.outputSettings).removeDuplicates().sink { _ in NDIOutputs.shared.apply(store.showSetup); SDIOutputs.shared.apply(store.showSetup) },
            setup.map(\.proPresenter).removeDuplicates().sink { ProPresenterLinkService.shared.apply($0) },
            setup.map(\.band).removeDuplicates().sink { BandFollowing.shared.apply($0); MIDIControl.shared.refresh() },
            setup.map(\.audio).removeDuplicates().sink { _ in MovieFrames.shared.refreshSound() },
            store.sessionChanges.sink { BandFollowing.shared.observe($0) }
        ]
        LibraryManager.shared.start()
        // TEMPORARY (branch remote-control-temp-dec6th): the local web remote.
        WebRemote.shared.restore()
    }
}
