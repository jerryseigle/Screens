import AuthenticationServices
import CryptoKit
import Foundation
#if os(macOS)
import AppKit
#endif

/// Signs an owner in to Google so a cloud setup can keep its media in their Drive. Screens asks only for
/// Drive's hidden app area (drive.appdata): it can't see the person's own files, and its files don't show among them.
/// The sign-in goes straight to the setup's own cloud services and isn't kept on this computer.
@MainActor
final class GoogleDriveSignIn: NSObject {
    static let shared = GoogleDriveSignIn()
    static let scope = "https://www.googleapis.com/auth/drive.appdata"

    /// The ChurchSimply Screens client in Google Cloud, of Google's iOS kind, which Mac apps use too and which needs no
    /// secret. Its ID comes from the SCREENS_GOOGLE_CLIENT_ID build setting.
    static var clientID: String { (Bundle.main.object(forInfoDictionaryKey: "ScreensGoogleClientID") as? String ?? "").trimmingCharacters(in: .whitespaces) }
    static var available: Bool { !clientID.isEmpty }
    /// Google returns to the client ID written backwards, such as com.googleusercontent.apps.123-abc.
    private static var callbackScheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }

    /// Opens Google's sign-in page and returns the sign-in for the cloud services to keep. Choosing the account and
    /// allowing Screens stay the person's decision on Google's own page.
    func signIn() async throws -> String {
        guard Self.available else { throw StudioError("Google sign-in isn't set up in this copy of Screens yet. Choose Cloudflare instead.") }
        let verifier = CloudflareSetup.randomString()
        let stateValue = CloudflareSetup.randomString()
        let scheme = Self.callbackScheme
        let redirect = scheme + ":/oauth2redirect"
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: Self.clientID), .init(name: "redirect_uri", value: redirect),
            .init(name: "scope", value: Self.scope), .init(name: "state", value: stateValue),
            .init(name: "code_challenge", value: Data(SHA256.hash(data: Data(verifier.utf8))).base64URL), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent select_account"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: scheme) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: StudioError((error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? "Sign-in was cancelled." : "Google sign-in did not finish. Try again.")) }
            }
            session.presentationContextProvider = self
            session.start()
        }
        let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if let error = value("error") {
            throw StudioError(error == "access_denied" ? "Google Drive wasn't allowed. Sign in again and allow Screens to keep its files there." : "Google did not finish the sign-in. Try again.")
        }
        guard value("state") == stateValue, let code = value("code") else { throw StudioError("Google did not finish the sign-in. Try again.") }

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
        let form = ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": Self.clientID, "code_verifier": verifier]
        request.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&").data(using: .utf8)
        let data: Data
        do { (data, _) = try await URLSession.shared.data(for: request) } catch { throw StudioError("Screens could not reach Google. Check the internet connection and try again.") }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:]
        guard let refresh = body["refresh_token"] as? String else { throw StudioError("Google did not finish the sign-in. Try again.") }
        // Google lets a person untick a permission on its page.
        guard (body["scope"] as? String ?? "").split(separator: " ").contains(where: { $0 == Self.scope }) else {
            throw StudioError("Google Drive wasn't allowed. Sign in again and allow Screens to keep its files there.")
        }
        return refresh
    }
}

extension GoogleDriveSignIn: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { CloudflareSetup.shared.presentationAnchor(for: session) }
    }
}
