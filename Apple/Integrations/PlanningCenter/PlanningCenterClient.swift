import Foundation

struct PlanningRecord: Decodable, Identifiable {
    let id: String
    let type: String
    let attributes: Attributes

    struct Attributes: Decodable {
        var name: String?
        var title: String?
        var dates: String?
        var sortDate: String?
        var sequence: Int?
        var itemType: String?
        var servicePosition: String?

        enum CodingKeys: String, CodingKey {
            case name, title, dates, sequence
            case sortDate = "sort_date"
            case itemType = "item_type"
            case servicePosition = "service_position"
        }
    }

    var name: String {
        for value in [attributes.title, attributes.name, attributes.dates] {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
        }
        return "\(type) \(id)"
    }
}

struct PlanningPage: Decodable {
    struct Links: Decodable { let next: URL? }
    let data: [PlanningRecord]
    let links: Links?
}

final class RejectPlanningRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Services requests use the operator's browser sign-in or an explicitly entered personal token.
/// Both methods follow the same endpoint, pagination and redirect checks.
struct PlanningCenterClient {
    private let authorization: () async throws -> String
    private let session: URLSession
    private let redirects = RejectPlanningRedirects()
    private static let api = URL(string: "https://api.planningcenteronline.com")!

    init(applicationID: String, secret: String, session: URLSession? = nil) throws {
        let identifier = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty, !token.isEmpty, !identifier.contains(":") else {
            throw StudioError("Enter your Planning Center personal access token's application ID and secret.")
        }
        let header = "Basic " + Data("\(identifier):\(token)".utf8).base64EncodedString()
        self.init(session: session) { header }
    }

    init(session: URLSession? = nil, authorization: @escaping () async throws -> String) {
        self.authorization = authorization
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        self.session = session ?? URLSession(configuration: config)
    }

    func serviceTypes() async throws -> [PlanningRecord] {
        try await fetchAll(path: "/services/v2/service_types", type: "ServiceType")
    }

    func plans(serviceType: String, next: URL? = nil) async throws -> PlanningPage {
        let path = "/services/v2/service_types/\(try checkedID(serviceType))/plans"
        return try await fetch(path: path, type: "Plan", next: next, order: "-sort_date")
    }

    func planItems(serviceType: String, plan: String) async throws -> [PlanningRecord] {
        let path = "/services/v2/service_types/\(try checkedID(serviceType))/plans/\(try checkedID(plan))/items"
        return try await fetchAll(path: path, type: "Item")
    }

    /// One record with related records included, as JSON, for reading a song's arrangement and key.
    func record(path: String, include: String) async throws -> JSONRecord {
        try Task.checkCancellation()
        var components = URLComponents(url: Self.api, resolvingAgainstBaseURL: false)!
        components.path = path
        components.queryItems = [URLQueryItem(name: "include", value: include)]
        guard let url = components.url else { throw StudioError("Planning Center returned an unexpected page link.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(try await authorization(), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Screens by Create It for Church (com.churchsimply.screens)", forHTTPHeaderField: "User-Agent")
        request.setValue("2018-11-01", forHTTPHeaderField: "X-PCO-API-Version")
        let (data, response) = try await session.data(for: request, delegate: redirects)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let json = try JSONSerialization.jsonObject(with: data) as? JSONRecord else {
            throw StudioError("Planning Center could not return this song's details.")
        }
        return json
    }

    private func checkedID(_ id: String) throws -> String {
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw StudioError("Planning Center returned an invalid record identifier.")
        }
        return id
    }

    private func fetchAll(path: String, type: String) async throws -> [PlanningRecord] {
        var all: [PlanningRecord] = []
        var next: URL?
        var visited = Set<URL>()
        repeat {
            let page = try await fetch(path: path, type: type, next: next)
            all.append(contentsOf: page.data)
            next = page.links?.next
            if let next, !visited.insert(next).inserted { throw StudioError("Planning Center repeated a page. Try the import again.") }
        } while next != nil
        return all
    }

    private func fetch(path: String, type: String, next: URL?, order: String? = nil) async throws -> PlanningPage {
        try Task.checkCancellation()
        var components = URLComponents(url: Self.api, resolvingAgainstBaseURL: false)!
        components.path = path
        components.queryItems = [URLQueryItem(name: "per_page", value: "50")]
        if let order { components.queryItems?.append(URLQueryItem(name: "order", value: order)) }
        guard let url = next ?? components.url, valid(url, path: path) else { throw StudioError("Planning Center returned an unexpected page link.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(try await authorization(), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Screens by Create It for Church (com.churchsimply.screens)", forHTTPHeaderField: "User-Agent")
        request.setValue("2018-11-01", forHTTPHeaderField: "X-PCO-API-Version")
        let (data, response) = try await session.data(for: request, delegate: redirects)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw StudioError("Planning Center did not return an HTTP response.") }
        switch http.statusCode {
        case 200: break
        case 401: throw StudioError("Planning Center did not accept these credentials. Sign in again in Connections.")
        case 403: throw StudioError("This Planning Center account does not have access to the requested Services plan.")
        case 404: throw StudioError("This Planning Center plan or service type is no longer available.")
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw StudioError(retry.map { "Planning Center is limiting requests. Try again in \($0) seconds." } ?? "Planning Center is limiting requests. Try again shortly.")
        default: throw StudioError("Planning Center could not complete the request (HTTP \(http.statusCode)).")
        }
        let page = try JSONDecoder().decode(PlanningPage.self, from: data)
        guard page.data.allSatisfy({ $0.type == type }), page.links?.next.map({ valid($0, path: path) }) ?? true else {
            throw StudioError("Planning Center returned an unexpected collection.")
        }
        return page
    }

    private func valid(_ url: URL, path: String) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == Self.api.host &&
        url.user == nil && url.password == nil && (url.port == nil || url.port == 443) &&
        url.path == path && url.fragment == nil
    }
}
