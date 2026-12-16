import CryptoKit
import Foundation
import Security

// Public installed-app client. The callback never carries a token.
public struct GoogleAuthorization: Sendable {
    public let clientID, scheme, state, verifier: String
    public var redirect: String { scheme + ":/oauth2redirect" }
    public static let cloudScope = "https://www.googleapis.com/auth/cloud-platform"
    private static func encoded(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func nonce() -> String { encoded(Data((0..<32).map { _ in UInt8.random(in: 0...255) })) }
    public init(clientID: String) throws {
        guard clientID.wholeMatch(of: /[0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com/) != nil else {
            throw Issue("Enter the iOS OAuth client ID for this app. It ends in .apps.googleusercontent.com.")
        }
        self.clientID = clientID
        scheme = clientID.split(separator: ".").reversed().joined(separator: ".")
        state = Self.nonce()
        verifier = Self.nonce()
    }
    public var url: URL {
        let parameters = [
            "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
            "scope": "openid email " + Self.cloudScope, "state": state,
            "code_challenge": Self.encoded(Data(SHA256.hash(data: Data(verifier.utf8)))),
            "code_challenge_method": "S256", "access_type": "offline", "prompt": "select_account consent",
        ]
        return URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            .appending(queryItems: parameters.map { URLQueryItem(name: $0.key, value: $0.value) })
    }
    public func code(_ callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func single(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches.first?.value : nil
        }
        guard callback.absoluteString.hasPrefix(redirect + "?"), callback.fragment == nil, single("state") == state
        else { throw Issue("Google returned an unexpected response. Start sign-in again.") }
        guard !items.contains(where: { $0.name == "error" }), let code = single("code"), !code.isEmpty else {
            throw Issue("Google sign-in wasn’t approved. You can try again.")
        }
        return code
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum GoogleHTTP {
    static func send(_ request: URLRequest) async throws -> JSON {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if (response as? HTTPURLResponse)?.statusCode == 400,
            (try? JSON.parse(data).error.text) == "invalid_grant"
        {
            throw Issue("Google authorization expired or was revoked. Sign out and sign in again.", code: 401)
        }
        try API.check(response)
        return try JSON.parse(data)
    }
}

public struct GoogleIdentity: Sendable, Codable, Equatable {
    public let clientID, subject, email: String
    let refreshToken: String
}

public actor GoogleSession {
    public nonisolated let identity: GoogleIdentity
    private let send: Response
    private var access: String
    private var expiry: Date
    private var revoked = false
    private var inFlight: Task<String, Error>?

    public init(_ identity: GoogleIdentity, send: Response? = nil) {
        self.identity = identity
        self.send = send ?? GoogleHTTP.send
        access = ""
        expiry = .distantPast
    }
    private static func exchange(_ parameters: [String: String], send: Response) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = Data(
            parameters.map { key, value in
                key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
            }.joined(separator: "&").utf8)
        let token = try await send(request)
        guard !token.access_token.text.isEmpty, token.expires_in.int > 0 else {
            throw Issue("Google didn’t issue an access token. Sign in again.")
        }
        if !token.scope.text.isEmpty
            && !token.scope.text.split(separator: " ").contains(Substring(GoogleAuthorization.cloudScope))
        {
            throw Issue("Google Cloud access is required. Sign in and allow access to Google Cloud.")
        }
        return token
    }
    private static func profile(_ value: String, send: Response) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.setValue("Bearer " + value, forHTTPHeaderField: "Authorization")
        let profile = try await send(request)
        guard !profile.sub.text.isEmpty, profile.email_verified.yes, profile.email.text.contains("@") else {
            throw Issue("Google couldn’t verify the account email. Sign in again.")
        }
        return profile
    }
    public static func authorize(
        _ flow: GoogleAuthorization, callback: URL, transport: Response? = nil
    ) async throws -> GoogleSession {
        let send = transport ?? GoogleHTTP.send
        let token = try await exchange(
            [
                "client_id": flow.clientID, "grant_type": "authorization_code",
                "code": try flow.code(callback), "redirect_uri": flow.redirect, "code_verifier": flow.verifier,
            ], send: send)
        guard !token.refresh_token.text.isEmpty else {
            throw Issue("Sign in again to allow kdeck to refresh your session.")
        }
        let profile = try await profile(token.access_token.text, send: send)
        let identity = GoogleIdentity(
            clientID: flow.clientID, subject: profile.sub.text, email: profile.email.text,
            refreshToken: token.refresh_token.text)
        let session = GoogleSession(identity, send: send)
        _ = try await session.install(token)
        return session
    }
    public func invalidate() {
        revoked = true
        inFlight?.cancel()
        access = ""
        expiry = .distantPast
    }
    private func install(_ token: JSON) throws -> String {
        try Task.checkCancellation()
        guard !revoked else { throw CancellationError() }
        access = token.access_token.text
        expiry = Date().addingTimeInterval(Double(token.expires_in.int) - 90)
        return access
    }
    private func renew() async throws -> String {
        let result = try await Self.exchange(
            [
                "client_id": identity.clientID, "grant_type": "refresh_token",
                "refresh_token": identity.refreshToken,
            ], send: send)
        let profile = try await Self.profile(result.access_token.text, send: send)
        guard profile.sub.text == identity.subject, profile.email.text == identity.email else {
            throw Issue("Google account changed. Sign out and sign in again.", code: 401)
        }
        return try install(result)
    }
    public func token() async throws -> String {
        try Task.checkCancellation()
        guard !revoked else { throw Issue("Signed out. Sign in again.", code: 401) }
        if expiry > Date() { return access }
        let refresh: Task<String, Error>
        if let inFlight {
            refresh = inFlight
        } else {
            refresh = Task {
                defer { inFlight = nil }
                return try await renew()
            }
            inFlight = refresh
        }
        let token = try await refresh.value
        try Task.checkCancellation()
        guard !revoked else { throw CancellationError() }
        return token
    }
}

public enum GoogleKeychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.michal.kdeck.google",
            kSecAttrAccount as String: "google-oauth",
        ]
    }
    public static func read() throws -> GoogleIdentity? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Issue("Unlock Keychain and try again.") }
        return try JSONDecoder().decode(GoogleIdentity.self, from: data)
    }
    public static func save(_ value: GoogleIdentity) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(value),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemAdd(query.merging(attributes) { _, v in v } as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw Issue("Unable to save Google sign-in in Keychain. Check app signing and Keychain access.")
        }
    }
    public static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Issue("Unlock Keychain and try signing out again.")
        }
    }
}
