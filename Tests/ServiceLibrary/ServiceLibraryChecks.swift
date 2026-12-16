import Foundation
import CryptoKit

private final class OAuthPlanFixture: URLProtocol {
    static var verifier = ""
    static var exchanges = 0
    static var refreshes = 0
    static var plans = 0
    static var items = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.scheme == "https" && url.host == "api.planningcenteronline.com")
        let response: JSONRecord
        if url.path == "/oauth/token" {
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    precondition(count >= 0)
                    if count == 0 { break }
                    body.append(contentsOf: buffer.prefix(count))
                }
            }
            let fields = try! JSONDecoder().decode([String:String].self, from: body)
            precondition(fields["client_id"] == "public-identifier" && fields["client_secret"] == nil)
            if fields["grant_type"] == "authorization_code" {
                Self.exchanges += 1
                precondition(fields["code"] == "test" && fields["code_verifier"] == Self.verifier && fields["redirect_uri"] == PlanningCenterAuthorization.callback)
                response = ["token_type":"bearer","expires_in":1,"access_token":"before","refresh_token":"refresh"]
            } else {
                precondition(fields["grant_type"] == "refresh_token" && fields["refresh_token"] == "refresh")
                Self.refreshes += 1
                response = ["token_type":"bearer","expires_in":3600,"access_token":"fixture-new","refresh_token":"fixture-rotated"]
            }
        } else {
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-new")
            if url.path.hasSuffix("/plans") {
                Self.plans += 1
                response = ["data":[["type":"Plan","id":"31","attributes":["title":"Evening","dates":"Dec 6","sort_date":"2026-12-06T12:00:00Z"]]]]
            } else if url.path.hasSuffix("/items") {
                Self.items += 1
                response = ["data":[["type":"Item","id":"532","attributes":["title":"Opening song","item_type":"song","sequence":1]]]]
            } else {
                response = ["data":[["type":"ServiceType","id":"14","attributes":["name":"Weekend"]]]]
            }
        }
        let data = try! JSONSerialization.data(withJSONObject: response)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self, didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct ServiceLibraryChecks {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw StudioError(message) }
    }

    @MainActor
    static func main() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: file)
        try store.perform("show_slide", ["output_id":"main","slide_id":"amazing-grace-1"])
        let original = store.service, cue = store.outputs
        let save = try store.perform("save_library_presentation", ["item_id":"amazing-grace"])
        let repeated = try store.perform("save_library_presentation", ["item_id":"amazing-grace"])
        try require(save["library_id"] as? String == repeated["library_id"] as? String && store.savedPresentations.count == 1, "Saving the same source should update its library copy.")
        let libraryID = save["library_id"] as! String
        let secondLibraryID = try store.perform("save_library_presentation", ["item_id":"vision"])["library_id"] as! String
        try store.perform("move_library_presentation", ["library_id":secondLibraryID,"to_index":0])
        try require(store.savedPresentations.first?.id == secondLibraryID && store.service == original, "Library reorder changed the service.")
        try store.perform("remove_library_presentation", ["library_id":secondLibraryID])
        try require(store.savedPresentations.count == 1, "Removing a saved copy failed.")
        try store.perform("new_service", ["title":"Sunday evening","scheduled_date":"2026-12-06"])
        let other = store.service.id
        try require(store.scheduledServices.map(\.id) == [original.id, other] && store.outputs == cue, "New service changed the existing plan or live output.")
        try store.perform("reuse_presentation", ["item_id":libraryID])
        let pasted = store.selectedItem!
        let source = original.items.first { $0.id == "amazing-grace" }!
        try require(pasted.title == source.title && pasted.id != source.id && pasted.slides[0].objects[0].id != source.slides[0].objects[0].id, "Copied slide shares editable IDs with its source.")
        try store.perform("open_library_service", ["service_id":original.id])
        try store.perform("move_presentation", ["item_id":"vision","to_index":0,"section":"Prelude"])
        try require(store.service.items.first?.section == "Prelude", "Dropping into a new section lost the section.")
        try store.perform("delete_presentation", ["item_id":"amazing-grace"])
        try require(store.savedPresentations.first?.item.slides.count == source.slides.count, "A saved library item disappeared with its source.")
        try store.perform("reuse_presentation", ["item_id":pasted.id,"source_service_id":other,"before_id":"vision"])
        try require(store.service.items.first?.title == source.title && store.service.items.first?.section == "Prelude", "A cross-service copy landed in the wrong place.")
        do {
            try store.perform("rename_service", ["title":"changed","scheduled_date":"2026-02-31"])
            throw NSError(domain:"Invalid date accepted",code:1)
        } catch let err as StudioError { try require(err.message.contains("date"), "Unexpected validation failure.") }
        try require(store.service.title == original.title && store.outputs == cue, "Draft operation changed on-air pixels or an invalid date committed.")
        let restored = StudioStore(storageURL: file)
        try require(restored.scheduledServices.count == 2 && restored.savedPresentations.count == 1 && restored.service == store.service,
                    "The saved library did not survive restart.")
        var old = try StudioJSON.dictionary(original)
        old.removeValue(forKey: "id")
        old.removeValue(forKey: "scheduledDate")
        try restored.perform("import_service", ["document":old])
        try require(restored.service.title == original.title && restored.scheduledServices.count == 3, "Legacy import overwrote another service.")
        let oauth = try PlanningCenterAuthorization(clientID:"public-identifier")
        let parts = URLComponents(url:oauth.url,resolvingAgainstBaseURL:false)!
        let values = Dictionary(uniqueKeysWithValues: parts.queryItems!.map { ($0.name,$0.value ?? "") })
        let digest = Data(SHA256.hash(data:Data(oauth.verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        try require(values["client_id"] == "public-identifier" && values["scope"] == "services" && values["code_challenge"] == digest && values["code_challenge_method"] == "S256",
                    "The browser sign-in challenge or permissions were incorrect.")
        let callback = URL(string:PlanningCenterAuthorization.callback + "?state=" + oauth.state + "&code=test")!
        try require(try oauth.code(from:callback) == "test", "Legitimate callback rejected.")
        for invalid in [PlanningCenterAuthorization.callback + "?state=other&code=test",
                        "com.churchpolished.screens://other/authorized?state=" + oauth.state + "&code=test",
                        callback.absoluteString + "&code=second"] {
            do {
                _ = try oauth.code(from:URL(string:invalid)!)
                throw NSError(domain:"Unexpected callback acceptance",code:1)
            } catch is StudioError {}
        }
        let http = URLSessionConfiguration.ephemeral
        http.protocolClasses = [OAuthPlanFixture.self]
        let session = URLSession(configuration:http)
        defer { session.invalidateAndCancel() }
        OAuthPlanFixture.verifier = oauth.verifier
        let client = try await oauth.complete(callbackURL: callback, session: session)
        let account = PlanningCenterConnection()
        account.registerCommands(in: store)
        _ = try await account.connect(client, using: store)
        try await store.performAsync("refresh_planning_schedule")
        let calendar = try store.perform("list_scheduled_services")["services"] as! [JSONRecord]
        let remote = calendar.first { $0["available_offline"] as? Bool == false }
        try require(remote?["scheduled_date"] as? String == "2026-12-06" && account.calendar.count == 1, "Connected calendar missed the future service.")
        let remoteID = remote!["service_id"] as! String
        try await store.performAsync("open_scheduled_service", ["service_id":remoteID])
        try require(store.service.id == remoteID && store.selectedItem?.title == "Opening song" && store.outputs == cue, "Opening a remote service lost its contents or changed a live output.")
        try await store.performAsync("open_scheduled_service", ["service_id":original.id])
        try store.perform("disconnect_planning_center")
        try await store.performAsync("open_scheduled_service", ["service_id":remoteID])
        try require(store.service.id == remoteID && account.calendar.isEmpty && store.service.providerName == "Planning Center", "Saved plan stopped working offline.")
        try require(OAuthPlanFixture.exchanges == 1 && OAuthPlanFixture.refreshes == 1 && OAuthPlanFixture.plans == 1 && OAuthPlanFixture.items == 1,
                    "OAuth or remote plan navigation made unexpected repeated network calls.")
        print("Passed service library scheduling, durable reuse, cross-service drops, live isolation, legacy opening, OAuth code exchange and refresh, and opening connected and offline plans.")
    }
}
