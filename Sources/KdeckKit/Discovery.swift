import Foundation

public struct GoogleProject: Identifiable, Hashable, Sendable {
    public let id, title: String
    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}
public struct ClusterTarget: Codable, Hashable, Sendable, Identifiable {
    public let project, location, name: String
    public var id: String { [project, location, name].joined(separator: "/") }
    public init(project: String, location: String, name: String) {
        self.project = project
        self.location = location
        self.name = name
    }
    public var valid: Bool { [project, location, name].allSatisfy(Discovery.validID) }
}
public struct GKEEndpoint: Sendable {
    public let target: ClusterTarget
    public let server: URL
    public let ca: Data?
}
public struct Discovery: Sendable {
    private let send: Response
    private let token: Token
    public init(token: @escaping Token, transport: Response? = nil) {
        self.token = token
        self.send = transport ?? GoogleHTTP.send
    }
    public static func validID(_ value: String) -> Bool {
        value.count <= 63 && value.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]*[a-z0-9])?/) != nil
    }
    private func get(_ url: URL, projects: Bool = false) async throws -> JSON {
        var request = URLRequest(url: url)
        let value = try await token()
        request.setValue("Bearer " + value, forHTTPHeaderField: "Authorization")
        try Task.checkCancellation()
        do {
            let response = try await send(request)
            try Task.checkCancellation()
            return response
        } catch let error as Issue where error.code == 403 {
            throw Issue(
                projects
                    ? "Project listing denied. Enter a project ID below or check Resource Manager access."
                    : "GKE discovery denied. Check project access and the Kubernetes Engine API.", code: 403)
        }
    }
    public func projects() async throws -> [GoogleProject] {
        let url = URL(string: "https://cloudresourcemanager.googleapis.com/v3/projects:search")!
        var results = [String: GoogleProject]()
        var cursor = ""
        var seen = Set<String>()
        repeat {
            guard seen.insert(cursor).inserted else {
                throw Issue("Project listing repeated a page. Retry or enter a project ID.")
            }
            let page = try await get(
                cursor.isEmpty ? url : url.appending(queryItems: [.init(name: "pageToken", value: cursor)]),
                projects: true)
            for item in page.projects.list where item.state.text == "ACTIVE" && Self.validID(item.projectId.text) {
                let id = item.projectId.text
                results[id] = GoogleProject(id: id, title: item.displayName.text.or(id))
            }
            cursor = page.nextPageToken.text
        } while !cursor.isEmpty
        return results.values.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }
    public func clusters(_ project: String) async throws -> (items: [ClusterTarget], missing: [String]) {
        guard Self.validID(project) else { throw Issue("Enter a valid Google project ID.") }
        let data = try await get(
            URL(string: "https://container.googleapis.com/v1/projects/\(project)/locations/-/clusters")!)
        let items = data.clusters.list.map {
            ClusterTarget(project: project, location: $0.location.text.or($0.zone.text), name: $0.name.text)
        }.filter(\.valid)
        let missing = (data.missingZones.list + data.unreachable.list).map(\.text)
        return (Array(Set(items)).sorted { ($0.name, $0.location) < ($1.name, $1.location) }, missing)
    }
    public func resolve(_ target: ClusterTarget) async throws -> GKEEndpoint {
        guard target.valid else { throw Issue("Invalid GKE target.") }
        let data = try await get(
            URL(
                string:
                    "https://container.googleapis.com/v1/projects/\(target.project)/locations/\(target.location)/clusters/\(target.name)"
            )!)
        guard data.name.text == target.name, data.location.text.or(data.zone.text) == target.location else {
            throw Issue("The cluster identity changed. Choose the cluster again.")
        }
        let host = data.endpoint.text
        let dns = data.controlPlaneEndpointsConfig.dnsEndpointConfig.endpoint.text
        if host.isEmpty || host == dns, dns.hasSuffix(".gke.goog"),
            dns.wholeMatch(of: /[a-z0-9.-]+/) != nil, let server = URL(string: "https://" + dns)
        {
            return GKEEndpoint(target: target, server: server, ca: nil)
        }
        guard !host.isEmpty, host.wholeMatch(of: /[A-Za-z0-9.-]+/) != nil,
            let server = URL(string: "https://" + host),
            let ca = Data(base64Encoded: data.masterAuth.clusterCaCertificate.text),
            !ca.isEmpty
        else { throw Issue("GKE didn’t provide a verified endpoint and cluster CA. Check control plane access.") }
        return GKEEndpoint(target: target, server: server, ca: ca)
    }
}
