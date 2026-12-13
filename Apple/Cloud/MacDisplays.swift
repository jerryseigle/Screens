import Combine
import Foundation

/// Which of the open workspace's displays belong to each Mac, so the Display panel shows only those of the Mac chosen at
/// its top. A display belongs to the Mac its screen is connected to (Settings › Displays), and before it has one, to the
/// Mac being run when it was added. One with neither shows on every Mac, so it can't get lost.
@MainActor
final class MacDisplays {
    static let shared = MacDisplays()

    private weak var store: StudioStore?
    private var watching: Set<AnyCancellable> = []
    /// The display last chosen on each Mac, to come back to.
    private var chosen: [String: String] = [:]
    private var shownMac: String?

    private var thisMac: String { CloudAccount.shared.settings.computerID }

    /// Only a cloud workspace is shared with other Macs. In any other, every display is this Mac's.
    var applies: Bool { CloudAccount.shared.isSignedIn && Workspaces.shared.open.isCloud }

    func start(store: StudioStore) {
        self.store = store
        store.newDisplayComputer = { [weak self] in
            guard let self, self.applies else { return nil }
            return OtherMac.shared.mac?.id ?? self.thisMac
        }
        let assignments = store.sessionChanges.map { $0.outputs.map { "\($0.id)=\($0.assignedScreen ?? "") \($0.computer ?? "") \($0.look?.stageLayoutID == nil)" } }.removeDuplicates().map { _ in () }
        let computers = KnownScreens.shared.$computers.removeDuplicates().map { _ in () }
        let routes = OutputRouter.shared.$routes.removeDuplicates().map { _ in () }
        let there = OtherMac.shared.$report.map { $0?.routes }.removeDuplicates().map { _ in () }
        let changes: [AnyPublisher<Void, Never>] = [assignments.eraseToAnyPublisher(), computers.eraseToAnyPublisher(), routes.eraseToAnyPublisher(), there.eraseToAnyPublisher(),
                                                    Workspaces.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(), CloudAccount.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
        Publishers.MergeMany(changes).receive(on: RunLoop.main).sink { [weak self] in self?.update() }.store(in: &watching)
        update()
    }

    // MARK: Whose display it is

    /// The computer a display belongs to, or nil when it has none or that computer was removed.
    func owner(of output: StudioOutput) -> String? {
        guard let id = output.assignedScreen.flatMap({ $0.split(separator: "/").first }).map(String.init) ?? output.computer else { return nil }
        let known = KnownScreens.shared.computers
        return known.isEmpty || id == thisMac || known.contains { $0.id == id } ? id : nil
    }

    private func belongs(_ output: StudioOutput, to computer: String, open: [String: String]) -> Bool {
        guard applies, let owner = owner(of: output), owner != computer else { return true }
        // One filling a screen there is in use there, whatever was chosen for it.
        return open[output.id].map { $0 != "preview" } ?? false
    }

    /// This Mac's displays, in the order and with the numbers its Display panel gives them.
    func ofThisMac(_ outputs: [StudioOutput]) -> [StudioOutput] {
        let own = outputs.filter { belongs($0, to: thisMac, open: OutputRouter.shared.routes) }
        return own.isEmpty ? outputs : own
    }

    /// The number a display has in the Display panel of the Mac it belongs to, or of this one when it shows on every Mac.
    func number(of output: StudioOutput, in outputs: [StudioOutput]) -> Int {
        let mac = owner(of: output) ?? thisMac
        let there = applies ? outputs.filter { owner(of: $0) == nil || owner(of: $0) == mac } : outputs
        return (there.firstIndex { $0.id == output.id } ?? 0) + 1
    }

    /// Every display of the workspace by the Mac it belongs to, this one first and those on every Mac last, for
    /// Settings › Displays.
    func groups(_ outputs: [StudioOutput]) -> [(computer: String, name: String, outputs: [StudioOutput])] {
        let own = outputs.filter { !applies || owner(of: $0) == thisMac }
        let others = applies ? KnownScreens.shared.computers.filter { $0.id != thisMac } : []
        let groups = [(thisMac, "This Mac", own)] + others.map { mac in (mac.id, mac.name, outputs.filter { owner(of: $0) == mac.id }) }
            + [("", "Every Mac", outputs.filter { applies && owner(of: $0) == nil })]
        return groups.filter { !$0.2.isEmpty }.map { (computer: $0.0, name: $0.1, outputs: $0.2) }
    }

    // MARK: What the operator sees

    /// Shows the displays of the chosen Mac and keeps one of them selected.
    func update() {
        guard let store else { return }
        let mac = OtherMac.shared.mac?.id ?? thisMac
        let open = OtherMac.shared.mac == nil ? OutputRouter.shared.routes : OtherMac.shared.report?.routes ?? [:]
        let all = store.ownOutputs
        var hidden = Set(all.filter { !belongs($0, to: mac, open: open) }.map(\.id))
        var standIn: String?
        if hidden.count == all.count {
            // A Mac with no displays of its own gets one to practice and prepare with.
            standIn = (all.first { !$0.isStageScreen && $0.displayLook.followsService } ?? all.first { !$0.isStageScreen } ?? all.first)?.id
            if let standIn { hidden.remove(standIn) }
        }
        if let shownMac, shownMac != mac { chosen[shownMac] = store.session.selectedOutputID }
        store.show(hiding: hidden, standIn: standIn)
        let last = shownMac == mac ? nil : chosen[mac].flatMap { id in store.outputs.first { $0.id == id }?.id }
        shownMac = mac
        if let id = last ?? (store.selectedOutput == nil ? store.outputs.first?.id : nil), id != store.session.selectedOutputID {
            _ = try? store.perform("select_output", ["output_id": id])
        }
    }

    /// What a display's card says about its screen, when there is something to say.
    func note(for output: StudioOutput) -> (text: String, needsScreen: Bool)? {
        guard applies else { return nil }
        if output.id == store?.standInOutputID { return ("This is only a preview. Add a display with + and choose its screen.", false) }
        guard owner(of: output) != nil else { return ("On every Mac", true) }
        guard let id = output.assignedScreen else { return ("No screen chosen", true) }
        let name = KnownScreens.shared.display(id)?.name
        if OtherMac.shared.mac != nil { return name.map { ($0, false) } }
        return KnownScreens.isConnectedHere(id) ? nil : ("\(name ?? "Its screen") isn't connected", false)
    }
}
