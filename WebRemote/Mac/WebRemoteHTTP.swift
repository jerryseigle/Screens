#if os(macOS)
import Foundation

struct WebRemoteRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    var clientId: UUID? { headers["x-screens-client"].flatMap(UUID.init(uuidString:)) }

    enum ParseResult {
        case incomplete, invalid, tooLarge
        case ready(WebRemoteRequest)
    }

    /// The remote uses one small, length-delimited request per connection.
    static func parse(_ bytes: Data) -> ParseResult {
        let headerLimit = 16_384
        let bodyLimit = 8_192
        guard let split = bytes.range(of: Data("\r\n\r\n".utf8)) else {
            return bytes.count <= headerLimit ? .incomplete : .tooLarge
        }
        guard split.lowerBound <= headerLimit else { return .tooLarge }
        guard let head = String(data: bytes[..<split.lowerBound], encoding: .ascii) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { return .invalid }
        let start = first.split(separator: " ")
        guard start.count == 3, start[2] == "HTTP/1.1",
              start[1].first == "/", !start[1].hasPrefix("//"), !start[1].contains("#") else { return .invalid }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return .invalid }
            let name = line[..<colon].lowercased()
            guard name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
                  fields[name] == nil else { return .invalid }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.utf8.contains(where: { $0 < 32 || $0 == 127 }) else { return .invalid }
            fields[name] = value
        }
        guard fields["host"] != nil, fields["transfer-encoding"] == nil else { return .invalid }
        let size = fields["content-length"] ?? "0"
        guard !size.isEmpty, size.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(size) else { return .invalid }
        guard length <= bodyLimit else { return .tooLarge }
        let available = bytes.count - split.upperBound
        guard available >= length else { return .incomplete }
        guard available == length else { return .invalid }
        let path = start[1].prefix(while: { $0 != "?" })
        return .ready(WebRemoteRequest(method: String(start[0]), path: String(path), headers: fields,
                                       body: Data(bytes[split.upperBound...])))
    }
}

struct WebRemoteResponse {
    var status: Int = 200
    var contentType: String = "application/json"
    var body: Data
    var cacheControl: String = "no-store"

    static func error(_ status: Int, _ message: String) -> Self {
        Self(status: status, body: (try? JSONEncoder().encode(["error": message])) ?? Data())
    }

    var wireData: Data {
        let reason = HTTPURLResponse.localizedString(forStatusCode: status)
        let fields = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: \(cacheControl)",
            "Connection: close",
            "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer",
            "X-Frame-Options: DENY",
            "Content-Security-Policy: default-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
        ]
        var response = Data((fields.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        response.append(body)
        return response
    }
}
#endif
