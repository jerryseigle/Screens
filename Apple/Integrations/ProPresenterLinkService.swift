import Foundation

/// Works beside ProPresenter through its published network API, read only: follows the slide it has live,
/// so a stream or stage output can run from Screens. ProPresenterMove brings a church's library over.
/// Endpoints are the ones ProPresenter documents at openapi.propresenter.com.
@MainActor
final class ProPresenterLinkService: ObservableObject {
    static let shared = ProPresenterLinkService()

    @Published private(set) var connected = false
    @Published private(set) var presentation: String?
    @Published private(set) var slideIndex: Int?
    @Published private(set) var slideText: String?
    @Published private(set) var issue: String?
    private var task: Task<Void, Never>?
    private var lastShown: String?
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        let statusSchema = CommandField.structure([
            CommandField("following", "boolean", "Screens is following ProPresenter."), CommandField("connected", "boolean", "ProPresenter answered."),
            CommandField("presentation", "string", "ProPresenter's live presentation.", required: false),
            CommandField("slide_index", "integer", "Its live slide.", required: false), CommandField("slide_text", "string", "The slide's words.", required: false),
            CommandField("issue", "string", "Why following is not working.", required: false)
        ])
        store.registerNativeTool(name: "get_propresenter_status", description: "Read whether Screens is following ProPresenter, whether ProPresenter answers, and what it has live.",
                                 inputs: CommandField.structure([]), outputSchema: statusSchema, readOnly: true) { [self] _ in status() }
        store.registerNativeAsyncTool(name: "test_propresenter_connection", description: "Ask ProPresenter for its version to check the address and port in set_propresenter_link. Turn on Network in ProPresenter's settings first.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("ok", "boolean", "ProPresenter answered."), CommandField("version", "string", "What it reported.", required: false)])) { [self] _ in
            let version = try await get("version")
            return ["ok": true, "version": ((version as? JSONRecord)?["host_description"] as? String) ?? "ProPresenter"]
        }
    }

    func status() -> JSONRecord {
        var result: JSONRecord = ["following": store?.showSetup.proPresenter.followEnabled ?? false, "connected": connected]
        result["presentation"] = presentation
        result["slide_index"] = slideIndex
        result["slide_text"] = slideText
        result["issue"] = issue
        return result
    }

    /// Starts or stops following to match the settings.
    func apply(_ link: ProPresenterLink) {
        if link.followEnabled, task == nil {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.poll()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        } else if !link.followEnabled, let running = task {
            running.cancel()
            task = nil
            connected = false
        }
    }

    private var base: URL? {
        guard let link = store?.showSetup.proPresenter else { return nil }
        return URL(string: "http://\(link.host):\(link.port)/")
    }

    private func get(_ path: String) async throws -> Any {
        guard let base, let url = URL(string: path, relativeTo: base) else { throw StudioError("Set ProPresenter's address with set_propresenter_link.") }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "GET"
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioError("ProPresenter answered \( (response as? HTTPURLResponse)?.statusCode ?? 0) for \(path).") }
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch let error as StudioError { throw error }
        catch { throw StudioError("ProPresenter did not answer at \(base.host ?? ""):\(base.port ?? 0). Turn on Network in ProPresenter's settings and check the port.") }
    }

    private func poll() async {
        guard let store else { return }
        do {
            let index = try await get("v1/presentation/slide_index") as? JSONRecord
            let active = try await get("v1/presentation/active") as? JSONRecord
            let status = try await get("v1/status/slide") as? JSONRecord
            connected = true
            issue = nil
            let presentationRecord = active?["presentation"] as? JSONRecord
            let name = ((presentationRecord?["id"] as? JSONRecord)?["name"] as? String)
            let slide = ((index?["presentation_index"] as? JSONRecord)?["index"] as? NSNumber)?.intValue
            let text = ((status?["current"] as? JSONRecord)?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            presentation = name
            slideIndex = slide
            slideText = text
            let key = "\(name ?? "")#\(slide ?? -1)#\(text ?? "")"
            guard key != lastShown else { return }
            lastShown = key
            try ThisMac.$only.withValue(true) { try follow(name: name, index: slide, text: text, store: store) }
        } catch {
            connected = false
            issue = error.localizedDescription
        }
    }

    /// Puts the same song and slide up here when the library has the song, or its words in this app's theme.
    private func follow(name: String?, index: Int?, text: String?, store: StudioStore) throws {
        let link = store.showSetup.proPresenter
        let outputs = link.outputIDs.isEmpty ? store.session.serviceFollowerIDs : link.outputIDs
        guard let text, !text.isEmpty else {
            for id in outputs { _ = try? store.perform("clear_output_channel", ["output_id": id, "channel": "slide"]) }
            return
        }
        let items = store.service.items + store.savedPresentations.map(\.item)
        if let name, let item = items.first(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }),
           store.service.items.contains(where: { $0.id == item.id }), let index, item.slides.indices.contains(index) {
            for id in outputs { _ = try? store.perform("show_slide", ["slide_id": item.slides[index].id, "output_id": id]) }
            return
        }
        guard link.showUnmatchedText else { return }
        try store.perform("show_text_slide", ["text": text, "output_ids": outputs, "title": name ?? "ProPresenter"])
    }
}
