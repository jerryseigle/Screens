import Foundation

#if canImport(Screens)
@testable import Screens
#endif

final class PlanningFixture: URLProtocol {
    static var mode = "normal"
    static var requestCount = 0
    static let root = "https://api.planningcenteronline.com/services/v2/service_types"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        let url = request.url!
        precondition(request.httpMethod == "GET")
        precondition(url.host == "api.planningcenteronline.com")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("fixture:offline".utf8).base64EncodedString())
        let status = Self.mode == "forbidden" ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        let payload: JSONRecord
        if Self.mode == "foreign" {
            payload = ["data": [], "links": ["next": "https://unsafe.example/services/v2/service_types"]]
        } else if url.path.hasSuffix("/items") && url.query?.contains("offset=") == true {
            payload = ["data": [
                Self.record("Item", "5", ["item_type":"item","title":"Benediction","sequence":0,"service_position":"post"]),
                Self.record("Item", "2", ["item_type":"song","title":"Hymn","sequence":2,"service_position":"during"])
            ]]
        } else if url.path.hasSuffix("/items") {
            payload = ["data": [
                Self.record("Item", "3", ["item_type":"item","title":"Reading","sequence":3,"service_position":"during"]),
                Self.record("Item", "1", ["item_type":"header","title":"Worship","sequence":1,"service_position":"during"])
            ], "links":["next": Self.root + "/42/plans/10/items?offset=2"]]
        } else if url.path.hasSuffix("/plans") {
            payload = ["data":[Self.record("Plan","10",["title":"Sunday Service","dates":"December 6"])],
                       "links":["next":Self.root + "/42/plans?offset=50"]]
        } else {
            payload = ["data":[Self.record("ServiceType","42",["name":"Sunday"])], "links": ["next":NSNull()]]
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func record(_ type: String, _ id: String, _ attributes: JSONRecord) -> JSONRecord {
        ["type":type, "id":id, "attributes":attributes]
    }

    override func stopLoading() {}
}

/// Stands in for Planning Center's sign-in: a code gives r1, r1 renews to r2, and anything else is refused.
final class SignInFixture: URLProtocol {
    static var renewals = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var payload: JSONRecord = ["data": [PlanningFixture.record("ServiceType", "42", ["name": "Sunday"])], "links": ["next": NSNull()]]
        if url.path == "/oauth/token" {
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable { let read = stream.read(&buffer, maxLength: buffer.count); if read <= 0 { break }; body.append(buffer, count: read) }
            }
            let fields = (try? JSONSerialization.jsonObject(with: body) as? [String: String]) ?? [:]
            precondition(fields["client_id"] == "public" && fields["client_secret"] == nil)
            switch (fields["grant_type"], fields["refresh_token"]) {
            case ("authorization_code", _): payload = ["access_token": "a1", "refresh_token": "r1", "expires_in": 7200, "token_type": "bearer"]
            case ("refresh_token", "r1"?): Self.renewals += 1; payload = ["access_token": "a2", "refresh_token": "r2", "expires_in": 7200, "token_type": "bearer"]
            default: status = 401; payload = ["error": "invalid_grant"]
            }
        } else {
            precondition(["Bearer a1", "Bearer a2"].contains(request.value(forHTTPHeaderField: "Authorization") ?? ""))
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Signing in is saved, comes back after a restart with a renewed pass, and is forgotten when Planning Center refuses it.
@MainActor func checkSavedSignIn() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SignInFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel(); PlanningCenterSavedSignIn.forget() }
    let request = try PlanningCenterAuthorization(clientID: "public")
    let answer = URL(string: PlanningCenterAuthorization.callback + "?code=one&state=" + request.state)!
    let signedIn = try await request.complete(callbackURL: answer, session: session)
    precondition(PlanningCenterSavedSignIn.refreshToken(for: "public") == "r1", "A new sign-in must be saved.")
    let first = try await signedIn.serviceTypes()
    precondition(first.count == 1 && SignInFixture.renewals == 0)
    precondition(PlanningCenterAuthorization.savedClient(clientID: "another", session: session) == nil, "A sign-in belongs to its own app.")
    // Screens opens again: the saved sign-in gets a new pass, and the renewed token replaces the old one.
    let restored = PlanningCenterAuthorization.savedClient(clientID: "public", session: session)!
    let again = try await restored.serviceTypes()
    precondition(again.count == 1 && SignInFixture.renewals == 1)
    precondition(PlanningCenterSavedSignIn.refreshToken(for: "public") == "r2", "A renewed sign-in must be saved.")
    // Planning Center ends the sign-in: Screens forgets it and says to sign in again.
    let ended = PlanningCenterAuthorization.savedClient(clientID: "public", session: session)!
    do { _ = try await ended.serviceTypes(); preconditionFailure("An ended sign-in must not work.") }
    catch let error as StudioError { precondition(error.message.contains("Sign in again")) }
    precondition(!PlanningCenterSavedSignIn.exists, "An ended sign-in must be forgotten.")
    PlanningCenterSavedSignIn.save(clientID: "public", refreshToken: "r1")
    PlanningCenterSavedSignIn.forget()
    precondition(PlanningCenterAuthorization.savedClient(clientID: "public", session: session) == nil, "Disconnect must forget the sign-in.")
}

#if !SCREENS_COVERAGE_CHECK
@main struct PlanningCenterChecks {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlanningFixture.self]
        let fixture = URLSession(configuration: config)
        let client = try PlanningCenterClient(applicationID:"fixture", secret:"offline", session:fixture)
        let types = try await client.serviceTypes()
        let plans = try await client.plans(serviceType:types[0].id)
        precondition(plans.links?.next != nil)
        let items = try await client.planItems(serviceType:types[0].id, plan:plans.data[0].id)
        precondition(PlanningFixture.requestCount == 4 && items.count == 4)
        let store = StudioStore(storageURL:nil)
        try store.perform("show_slide", ["slide_id":"amazing-grace-1","output_id":"main"])
        let live = store.outputs
        let result = try PlanningCenterDraft.make(serviceType:types[0], plan:plans.data[0], records:items, matching:store.service)
        precondition(result.items.map(\.title) == ["Hymn","Reading","Benediction"])
        precondition(result.items.map(\.section) == ["Worship","Worship","After service"])
        precondition(result.items[0].kind == .song && result.items[0].slides[0].text == "Hymn")
        try store.perform("import_service", ["document": try StudioJSON.dictionary(result)])
        precondition(store.outputs == live)
        try store.perform("edit_text", ["object_id":result.items[0].slides[0].objects[0].id,"text":"Locally prepared lyrics"])
        let refreshed = try PlanningCenterDraft.make(serviceType:types[0], plan:plans.data[0], records:items, matching:store.service)
        precondition(refreshed.items.first?.slides.first?.text == "Locally prepared lyrics")
        try store.perform("undo")
        try store.perform("undo")
        precondition(store.service.title == "Sunday Worship")
        let suite = "screens-test-planning-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = PlanningCenterConnection(defaults: defaults, bundledClientID: "")
        account.registerCommands(in: store)
        let registered = store.tools.compactMap { $0["name"] as? String }
        precondition(registered.contains("preview_planning_plan"))
        store.registerNativeTool(name: "open_workspace_view", description: "Fixture",
                                 inputs: CommandField.structure([CommandField("view", "string", "Destination.")])) { args in
            precondition(args["view"] as? String == "connections")
            return ["ok": true]
        }
        try store.perform("set_planning_setup_form", ["editing_public_id": true, "public_id_draft": " fixture-public ", "show_personal_token": true])
        let form = try store.perform("get_planning_setup_form")
        precondition(form["public_id_draft"] as? String == " fixture-public " && form["show_personal_token"] as? Bool == true)
        precondition(form["can_save_setup"] as? Bool == true && form["can_sign_in"] as? Bool == false)
        precondition(form["callback_url"] as? String == PlanningCenterAuthorization.callback)
        try store.perform("open_planning_account_page", ["page": "applications"])
        precondition(account.takeAccountLink()?.path == "/oauth/applications")
        try store.perform("set_planning_public_client_id", ["public_client_id": form["public_id_draft"]!])
        try store.perform("request_planning_sign_in")
        let requested = try store.perform("get_planning_connection")
        precondition(requested["public_client_id"] as? String == "fixture-public" && requested["browser_sign_in"] as? String == "requested")
        let requestedID = account.beginBrowserSignIn()!
        try store.perform("disconnect_planning_center")
        do {
            _ = try await account.connect(client, using: store, browserRequest: requestedID)
            preconditionFailure("A disconnected authorization attempt must stay disconnected.")
        } catch is CancellationError {}
        account.stageToken(client)
        try await store.performAsync("connect_planning_personal_token")
        let connected = try await store.performAsync("get_planning_connection")
        precondition(connected["connected"] as? Bool == true)
        try await store.performAsync("set_planning_browser", ["page": "service_types"])
        try await store.performAsync("set_planning_browser", ["page": "plans", "service_type_id": "42"])
        try await store.performAsync("set_planning_browser", ["page": "more_plans"])
        var browser = try store.perform("get_planning_browser")
        precondition(browser["has_more"] as? Bool == false && (browser["plans"] as? [JSONRecord])?.count == 1)
        do {
            try await store.performAsync("set_planning_browser", ["page": "more_plans"])
            preconditionFailure("Paging past the final page must not succeed.")
        } catch is StudioError {}
        browser = try store.perform("get_planning_browser")
        precondition(browser["loading"] as? Bool == false && browser["issue"] as? String != nil)
        try await store.performAsync("set_planning_browser", ["page": "preview", "plan_id": "10"])
        browser = try store.perform("get_planning_browser")
        precondition(browser["loading"] as? Bool == false && browser["issue"] == nil)
        precondition((browser["preview"] as? JSONRecord)?["title"] as? String == account.browser.preview?.title && account.browser.preview?.items.count == 3)
        try await store.performAsync("set_planning_browser", ["page": "plans"])
        precondition(account.browser.preview == nil && account.browser.plans.count == 1)
        let listed = try await store.performAsync("list_planning_plans", ["service_type_id":"42"])
        precondition(listed["next_cursor"] != nil)
        let args = ["service_type_id":"42","plan_id":"10"]
        let oldPreview = try await store.performAsync("preview_planning_plan", args)
        try store.perform("rename_service", ["title":"Changed during preview"])
        do {
            try await store.performAsync("import_planning_plan", ["preview_id":oldPreview["preview_id"]!])
            throw NSError(domain:"Unexpected stale preview success", code:1)
        } catch let error as StudioError { precondition(error.message.contains("changed")) }
        let preview = try await store.performAsync("preview_planning_plan", args)
        try await store.performAsync("import_planning_plan", ["preview_id":preview["preview_id"]!])
        precondition(store.service.items.first?.title == "Hymn" && store.outputs == live)
        try await store.performAsync("undo")
        precondition(store.service.title == "Changed during preview")
        try await store.performAsync("disconnect_planning_center")
        do {
            try await store.performAsync("list_planning_service_types")
            throw NSError(domain:"Unexpected anonymous success", code:1)
        } catch let error as StudioError { precondition(error.message.contains("Connect")) }
        PlanningFixture.mode = "foreign"
        let before = PlanningFixture.requestCount
        do { _ = try await client.serviceTypes(); throw NSError(domain:"Unexpected success", code:1) }
        catch let error as StudioError { precondition(error.message.contains("unexpected")) }
        precondition(PlanningFixture.requestCount == before+1)
        PlanningFixture.mode = "forbidden"
        do { _ = try await client.serviceTypes(); throw NSError(domain:"Unexpected success", code:1) }
        catch let error as StudioError { precondition(error.message.contains("access")) }
        fixture.invalidateAndCancel()
        try await checkSavedSignIn()
        print("Passed offline Planning Center checks for authentication, saved sign-in, UI/MCP command dispatch, paging, preview conflicts, import, undo, output isolation and disconnect.")
    }
}
#endif
