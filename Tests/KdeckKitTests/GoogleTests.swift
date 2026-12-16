import CryptoKit
import Foundation
import Testing

@testable import KdeckKit

private let client = "123-kdeck.apps.googleusercontent.com"
private let fixture = GoogleIdentity(
    clientID: client, subject: "123", email: "sample@example.com", refreshToken: "fixture")

@Test func authorizationUsesPKCEAndValidatesCallback() throws {
    let a = try GoogleAuthorization(clientID: client)
    let b = try GoogleAuthorization(clientID: client)
    #expect(a.state != b.state && a.verifier != b.verifier)
    let query = URLComponents(url: a.url, resolvingAgainstBaseURL: false)!.queryItems!
    let challenge = Data(SHA256.hash(data: Data(a.verifier.utf8))).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(
            of: "=", with: "")
    #expect(query.contains(URLQueryItem(name: "code_challenge", value: challenge)))
    #expect(query.contains(URLQueryItem(name: "code_challenge_method", value: "S256")))
    #expect(!a.url.absoluteString.contains(a.verifier))
    #expect(a.redirect == "com.googleusercontent.apps.123-kdeck:/oauth2redirect")
    #expect(try a.code(URL(string: a.redirect + "?code=ok&state=" + a.state)!) == "ok")
    for bad in [
        "?code=ok&state=" + b.state, "?state=" + a.state + "&error=access_denied",
        "?code=abc&state=" + a.state + "&state=other", "/extra?code=a&state=" + a.state,
    ] {
        #expect(throws: Issue.self) { try a.code(URL(string: a.redirect + bad)!) }
    }
    #expect(throws: Issue.self) { try GoogleAuthorization(clientID: "other") }
}

private actor OAuthFixture {
    var count = 0
    var swapped = false
    func swap() { swapped = true }
    func send(_ request: URLRequest) async throws -> JSON {
        if request.url?.host == "oauth2.googleapis.com" {
            count += 1
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body.contains("client_id=" + client))
            #expect(body.contains("refresh_token=fixture") || body.contains("code_verifier="))
            #expect(!body.contains("client_secret"))
            try await Task.sleep(for: .milliseconds(15))
            return try json(#"{"refresh_token":"fixture","access_token":"sample","expires_in":3600}"#)
        }
        #expect(request.url?.host == "openidconnect.googleapis.com")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sample")
        return .object([
            "sub": .string(swapped ? "wrong" : "123"), "email": .string(fixture.email), "email_verified": .bool(true),
        ])
    }
}
@Test func oneRefreshPerSessionAndSignOut() async throws {
    let server = OAuthFixture()
    let flow = try GoogleAuthorization(clientID: client)
    let session = try await GoogleSession.authorize(
        flow, callback: URL(string: flow.redirect + "?state=" + flow.state + "&code=ok")!, transport: server.send)
    #expect(session.identity == fixture)
    #expect(try await session.token() == "sample")
    let restored = GoogleSession(session.identity, send: server.send)
    try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<12 { group.addTask { try await restored.token() } }
        for try await value in group { #expect(value == "sample") }
    }
    #expect(await server.count == 2)
    await restored.invalidate()
    await #expect(throws: Issue.self) { try await restored.token() }
    await server.swap()
    await #expect(throws: Issue.self) { try await GoogleSession(fixture, send: server.send).token() }
}
@Test func discoveryPagesAndPartialRegions() async throws {
    let api = Discovery(token: { "fixture" }) { req in
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let url = try #require(req.url)
        switch url.path {
        case "/v3/projects:search":
            if url.query == nil {
                return try json(
                    #"{"projects":[{"projectId":"shop","displayName":"Shop","state":"ACTIVE"}],"nextPageToken":"next"}"#
                )
            }
            #expect(url.query == "pageToken=next")
            return try json(
                #"{"projects":[{"projectId":"archived","state":"DELETE_REQUESTED"},{"projectId":"shop2","state":"ACTIVE","displayName":"Shop"}]}"#
            )
        case "/v1/projects/shop/locations/-/clusters":
            return try json(
                #"{"clusters":[{"name":"web","location":"us-east1"},{"name":"web","location":"us-east1-b"}],"missingZones":["us-east1-c"]}"#
            )
        case "/v1/projects/shop/locations/us-east1/clusters/web":
            return try json(
                #"{"location":"us-east1","name":"web","endpoint":"10.12.0.2","masterAuth":{"clusterCaCertificate":"Y2E="}}"#
            )
        default: throw Issue("unexpected route")
        }
    }
    #expect(try await api.projects().map(\.id) == ["shop", "shop2"])
    let batch = try await api.clusters("shop")
    #expect(batch.missing == ["us-east1-c"])
    #expect(batch.items.map(\.id) == ["shop/us-east1/web", "shop/us-east1-b/web"])
    let endpoint = try await api.resolve(batch.items[0])
    #expect(endpoint.server.absoluteString == "https://10.12.0.2")
    #expect(endpoint.ca == Data("ca".utf8))
    #expect(throws: Issue.self) { try API(server: endpoint.server, ca: endpoint.ca) }
}
@Test func manualDiscoveryAndBadEndpoints() async throws {
    let api = Discovery(token: { "fake" }) { request in
        if request.url?.host == "cloudresourcemanager.googleapis.com" { throw Issue("Forbidden", code: 403) }
        if request.url?.path.hasSuffix("/clusters") == true { return .object([:]) }
        return try json(#"{"name":"web","location":"europe-west1","endpoint":"evil.invalid/path"}"#)
    }
    await #expect(throws: Issue.self) { try await api.projects() }
    #expect(try await api.clusters("known").items.isEmpty)
    await #expect(throws: Issue.self) { try await api.clusters("../other") }
    await #expect(throws: Issue.self) {
        try await api.resolve(.init(project: "known", location: "europe-west1", name: "web"))
    }
}
@Test func canceledDiscoveryDoesNotReturnOldProjects() async throws {
    let api = Discovery(token: { "fake" }) { _ in
        try? await Task.sleep(for: .milliseconds(100))
        return .object([:])
    }
    let job = Task { try await api.projects() }
    job.cancel()
    await #expect(throws: CancellationError.self) { try await job.value }
}

@Test func historyUsesBoundGoogleAccountAndSeparatesDenials() async throws {
    let identity = GoogleSession(fixture, send: OAuthFixture().send)
    let target = CloudBinding(account: fixture.email, project: "shop", location: "us-east1", cluster: "web")
    let query = try HistoryQuery(
        target, namespace: "orders", labels: ["app": "checkout"], phrase: "",
        start: Date().addingTimeInterval(-3600), end: Date())
    let token = try await identity.token()
    let (_, cursor) = try await query.page(token: "older", accessToken: token) { req in
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sample")
        #expect(req.value(forHTTPHeaderField: "X-Goog-User-Project") == "shop")
        #expect(req.url?.host == "logging.googleapis.com")
        let data = try JSON.parse(req.httpBody ?? Data())
        #expect(data.pageToken.text == "older")
        #expect(data.filter.text.contains("resource.labels.namespace_name=\"orders\""))
        return .object(["nextPageToken": .string("next")])
    }
    #expect(cursor == "next")
    do {
        _ = try await query.page(token: "", accessToken: token) { _ in throw Issue("Denied", code: 403) }
        Testing.Issue.record("Expected a Logging error")
    } catch let error as KdeckKit.Issue {
        #expect(error.message.contains("Cloud Logging denied access"))
    }
    #expect(try await identity.token() == "sample")
}

@Test func signOutDuringRefreshRejectsLateToken() async throws {
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let server = OAuthFixture()
    let session = GoogleSession(fixture) { request in
        started.continuation.yield()
        for await _ in resume.stream { break }
        return try await server.send(request)
    }
    let pending = Task { try await session.token() }
    for await _ in started.stream { break }
    await session.invalidate()
    resume.continuation.finish()
    await #expect(throws: CancellationError.self) { try await pending.value }
    await #expect(throws: KdeckKit.Issue.self) { try await session.token() }
}
