import Foundation
import Security

public typealias Token = @Sendable () async throws -> String
public typealias Response = @Sendable (URLRequest) async throws -> JSON

private final class TLS: NSObject, URLSessionTaskDelegate {
    let roots: [Data]
    let client: URLCredential?
    init(ca: Data?, cert: Data?, key: Data?) throws {
        roots = ca.map { Self.decode($0) } ?? []
        guard
            ca == nil
                || (!roots.isEmpty && roots.allSatisfy({ SecCertificateCreateWithData(nil, $0 as CFData) != nil }))
        else {
            throw Issue("Invalid cluster CA certificate.")
        }
        if let cert, let key, let first = Self.decode(cert).first,
            let leaf = SecCertificateCreateWithData(nil, first as CFData),
            let der = Self.decode(key).first, let secret = Self.privateKey(der, leaf),
            let identity = SecIdentityCreate(nil, leaf, secret)
        {
            client = URLCredential(identity: identity, certificates: nil, persistence: .none)
        } else if cert != nil || key != nil {
            throw Issue(
                "Cannot load this client certificate and key. Check that the PEM key is unencrypted and matches the certificate."
            )
        } else {
            client = nil
        }
    }
    static func decode(_ data: Data) -> [Data] {
        guard let s = String(data: data, encoding: .utf8), s.contains("-----BEGIN") else { return [data] }
        return s.components(separatedBy: "-----BEGIN ").dropFirst().compactMap {
            let chunk = $0.components(separatedBy: "-----END").first ?? ""
            return Data(
                base64Encoded: chunk.split(separator: "\n").dropFirst().joined(), options: .ignoreUnknownCharacters)
        }
    }
    // Read a length-checked DER element. PKCS#8 wraps the algorithm-specific key in an OCTET STRING.
    static func read(_ bytes: inout ArraySlice<UInt8>, tag: UInt8) -> ArraySlice<UInt8>? {
        guard bytes.popFirst() == tag, let length = bytes.popFirst() else { return nil }
        var n = Int(length)
        if length >= 128 {
            let count = n - 128
            guard (1...4).contains(count), bytes.count >= count else { return nil }
            n = bytes.prefix(count).reduce(0) { $0 * 256 + Int($1) }
            bytes = bytes.dropFirst(count)
        }
        guard n <= bytes.count else { return nil }
        defer { bytes = bytes.dropFirst(n) }
        return bytes.prefix(n)
    }
    static func privateKey(_ data: Data, _ cert: SecCertificate) -> SecKey? {
        var bytes = Array(data)[...]
        guard var fields = read(&bytes, tag: 48), read(&fields, tag: 2) != nil else { return nil }
        var raw = data
        if fields.first == 48 {
            guard read(&fields, tag: 48) != nil, let inner = read(&fields, tag: 4) else { return nil }
            raw = Data(inner)
        }
        var key = Array(raw)[...]
        guard var seq = read(&key, tag: 48), read(&seq, tag: 2) != nil else { return nil }
        var type = kSecAttrKeyTypeRSA
        if let scalar = read(&seq, tag: 4) {
            type = kSecAttrKeyTypeECSECPrimeRandom
            guard let pub = SecCertificateCopyKey(cert), let rep = SecKeyCopyExternalRepresentation(pub, nil) else {
                return nil
            }
            raw = rep as Data + Data(scalar)
        }
        return SecKeyCreateWithData(
            raw as CFData, [kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrKeyType: type] as CFDictionary, nil)
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) { completionHandler(nil) }
    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, !roots.isEmpty,
            let trust = space.serverTrust
        {
            let certs = roots.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
            guard SecTrustSetAnchorCertificates(trust, certs as CFArray) == errSecSuccess,
                SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                SecTrustEvaluateWithError(trust, nil)
            else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else if space.authenticationMethod == NSURLAuthenticationMethodClientCertificate, let client {
            completionHandler(.useCredential, client)
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

public final class API: Sendable {
    private let session: URLSession
    private let base: URL
    private let token: Token
    private let mock: Response?
    public init(
        server: URL, ca: Data? = nil, cert: Data? = nil, key: Data? = nil,
        token: @escaping Token = { "" }, mock: Response? = nil
    ) throws {
        guard server.scheme == "https", server.host != nil, server.user == nil, server.password == nil,
            server.query == nil,
            server.fragment == nil
        else { throw Issue("A valid HTTPS cluster address is required.") }
        base = server
        self.token = token
        self.mock = mock
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 20
        session = URLSession(configuration: config, delegate: try TLS(ca: ca, cert: cert, key: key), delegateQueue: nil)
    }
    // Long-running HTTP/1.1 watches can occupy every connection used by logs and actions.
    // Share credentials and TLS policy, but reserve a separate pool for large selections.
    public func monitoringClient(watchCount: Int) -> API {
        guard watchCount + 10 > session.configuration.httpMaximumConnectionsPerHost else { return self }
        return API(monitoring: self, watchCount: watchCount)
    }
    private init(monitoring client: API, watchCount: Int) {
        base = client.base
        token = client.token
        mock = client.mock
        let config = client.session.configuration
        config.httpMaximumConnectionsPerHost = watchCount
        session = URLSession(configuration: config, delegate: client.session.delegate, delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    public static func path(_ kind: String, _ namespace: String) -> String {
        let root =
            switch kind {
            case "deployments", "replicasets", "statefulsets", "controllerrevisions": "apis/apps/v1"
            case "horizontalpodautoscalers": "apis/autoscaling/v2"
            case "metrics": "apis/metrics.k8s.io/v1beta1"
            default: "api/v1"
            }
        return root + (namespace.isEmpty ? "" : "/namespaces/\(namespace)") + "/" + (kind == "metrics" ? "pods" : kind)
    }
    private func request(_ path: String, _ params: [String: String]) async throws -> URLRequest {
        guard !path.split(separator: "/").contains("..") else { throw Issue("Invalid resource path.") }
        var url = base.appending(path: path)
        if !params.isEmpty {
            url = url.appending(queryItems: params.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        var req = URLRequest(url: url)
        let value = try await token()
        if !value.isEmpty { req.setValue("Bearer " + value, forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = 30
        try Task.checkCancellation()
        return req
    }
    public static func check(_ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(code) else { return }
        let message =
            switch code {
            case 401: "Credentials expired. Sign in again and reconnect."
            case 403: "Permission denied for this resource."
            case 404: "The resource is unavailable or no longer exists."
            case 409: "The target changed. Refresh and review it again."
            case 410: "The resource version expired."
            case 429: "Too many requests. Wait and retry."
            default: "Request failed (HTTP \(code))."
            }
        throw Issue(message, code: code)
    }
    public func get(
        _ path: String, _ params: [String: String] = [:], method: String = "GET", data: Data? = nil,
        beforeDispatch: (@Sendable () async throws -> Void)? = nil
    ) async throws -> JSON {
        var req = try await request(path, params)
        req.httpMethod = method
        if let data {
            req.httpBody = data
            req.setValue(
                method == "PATCH" ? "application/merge-patch+json" : "application/json",
                forHTTPHeaderField: "Content-Type")
        }
        // The token provider can suspend. Verify the review after credential resolution.
        try await beforeDispatch?()
        try Task.checkCancellation()
        if let mock { return try await mock(req) }
        let (body, response) = try await session.data(for: req)
        try Self.check(response)
        return try JSON.parse(body)
    }
    public func list(_ path: String) async throws -> ([JSON], String) {
        var items = [JSON]()
        var query = ["limit": "500"]
        while true {
            let page = try await get(path, query)
            guard case .array(let rows) = page.items else { throw Issue("Unexpected list response.") }
            items += rows
            let next = page.metadata["continue"].text
            if next.isEmpty { return (items, page.metadata.resourceVersion.text) }
            query["continue"] = next
        }
    }
    public func stream(
        _ path: String, _ params: [String: String], receive: @Sendable (String) async throws -> Void
    ) async throws {
        var req = try await request(path, params)
        req.timeoutInterval = 360
        let (bytes, response) = try await session.bytes(for: req)
        defer { bytes.task.cancel() }
        try Self.check(response)
        let task = bytes.task
        try await withTaskCancellationHandler {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                try await receive(line)
            }
        } onCancel: {
            task.cancel()
        }
    }
}
