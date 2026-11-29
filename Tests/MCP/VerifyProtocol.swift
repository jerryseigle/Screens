import Foundation

/// Standalone parser checks that also run on the iOS simulator, without a desktop transport.
@main
struct VerifyProtocol {
    @MainActor
    static func main() async throws {
        let store = StudioStore(storageURL: nil)
        let client = AssistantSession(store: store)

        func errorCode(_ payload: String) async throws -> Int? {
            let bytes = await client.response(to: Data(payload.utf8))!
            let response = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            return (response?["error"] as? [String: Any])?["code"] as? Int
        }
        let malformed = try await errorCode("{")
        let wrongID = try await errorCode(#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#)
        let wrongParams = try await errorCode(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":[]}"#)
        let noCapabilities = try await errorCode(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#)
        precondition(malformed == -32700)
        precondition(wrongID == -32600 && wrongParams == -32602 && noCapabilities == -32602)

        let ignored = #"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"rename_service","arguments":{"title":"Unrequested edit"}}}"#
        let before = store.service.title
        let ignoredResult = await client.response(to: Data(ignored.utf8))
        precondition(ignoredResult == nil && store.service.title == before)

        let modern = #"{"jsonrpc":"2.0","id":"ios-list","method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#
        let bytes = await client.response(to: Data(modern.utf8))!
        let response = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        let result = response["result"] as! [String: Any]
        precondition(response["id"] as? String == "ios-list" && result["resultType"] as? String == "complete")
        precondition((result["tools"] as? [[String: Any]])?.count == store.tools.count)
        print("Passed native MCP request parsing, discovery, invalid input and ignored notification checks.")
    }
}
