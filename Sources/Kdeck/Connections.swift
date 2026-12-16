import CryptoKit
import Foundation
import KdeckKit

#if os(macOS)
    nonisolated enum CLI {
        static let folders = [
            "/opt/homebrew/bin", "/opt/homebrew/share/google-cloud-sdk/bin", "/usr/local/bin",
            "/usr/local/share/google-cloud-sdk/bin", NSHomeDirectory() + "/google-cloud-sdk/bin", "/usr/bin", "/bin",
        ]
        static func locate(_ name: String) throws -> String {
            guard let path = folders.map({ $0 + "/" + name }).first(where: FileManager.default.isExecutableFile) else {
                throw Issue("Missing \(name). Install it and try again.")
            }
            return path
        }
        @concurrent static func run(_ name: String, _ arguments: [String], config: String? = nil) async throws -> Data {
            try Task.checkCancellation()
            let p = Process()
            let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: try locate(name))
            p.arguments = arguments
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = folders.joined(separator: ":")
            env["KUBECONFIG"] = config
            env["CLOUDSDK_CORE_DISABLE_PROMPTS"] = "1"
            p.environment = env
            try p.run()
            let timer = Task.detached {
                try await Task.sleep(for: .seconds(30))
                if p.isRunning { p.terminate() }
            }
            defer { timer.cancel() }
            let bytes = try await withTaskCancellationHandler {
                try pipe.fileHandleForReading.readToEnd() ?? Data()
            } onCancel: {
                if p.isRunning { p.terminate() }
            }
            p.waitUntilExit()
            try Task.checkCancellation()
            guard p.terminationStatus == 0 else {
                throw Issue(
                    name == "kubectl"
                        ? "Unable to parse the selected kubeconfig. Check the file format."
                        : "\(name) failed. Check your Google Cloud CLI installation and run gcloud auth login.")
            }
            return bytes
        }
        static func account() async throws -> String {
            let data = try await run("gcloud", ["auth", "list", "--filter=status:ACTIVE", "--format=value(account)"])
            let account = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !account.isEmpty else { throw Issue("No active Google account. Run gcloud auth login.") }
            return account
        }
    }

    actor GoogleCredential {
        let account: String
        let cluster: Bool
        var value = "", until = Date.distantPast
        private var refresh: Task<String, Error>?
        init(account: String, cluster: Bool) {
            self.account = account
            self.cluster = cluster
        }
        func token() async throws -> String {
            if until > Date() { return value }
            if let refresh { return try await refresh.value }
            let next = Task { try await self.acquire() }
            refresh = next
            defer { refresh = nil }
            return try await next.value
        }
        private func acquire() async throws -> String {
            if cluster {
                guard try await CLI.account() == account else {
                    throw Issue("The active Google account changed. Reconnect to review it.")
                }
                let response = try JSON.parse(await CLI.run("gke-gcloud-auth-plugin", []))
                value = response.status.token.text
                until =
                    (ISO8601DateFormatter().date(from: response.status.expirationTimestamp.text)
                    ?? Date().addingTimeInterval(60)).addingTimeInterval(-30)
            } else {
                let bytes = try await CLI.run("gcloud", ["auth", "print-access-token", "--account=" + account])
                value = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                until = Date().addingTimeInterval(240)
            }
            guard !value.isEmpty else {
                until = .distantPast
                throw Issue("No Google access token. Sign in again.")
            }
            return value
        }
    }

#endif

nonisolated struct NativeConnection: Sendable {
    let endpoint: GKEEndpoint
    let session: GoogleSession
    func client() throws -> API {
        try API(server: endpoint.server, ca: endpoint.ca, token: { try await session.token() })
    }
    var binding: CloudBinding {
        let target = endpoint.target
        return CloudBinding(
            account: session.identity.email, project: target.project, location: target.location, cluster: target.name)
    }
}

nonisolated struct Connection: Identifiable, Sendable {
    let name, namespace, userName, clusterID: String
    let cluster, user: JSON
    let account: String
    var native: NativeConnection?
    var id: String { native.map { "google:" + $0.endpoint.target.id } ?? name }
    var server: String { cluster.server.text }
    var google: Bool { native != nil || user.exec.command.text == "gke-gcloud-auth-plugin" }
    var gkeParts: [String]? {
        let parts = clusterID.components(separatedBy: "_")
        return google && parts.count == 4 && parts[0] == "gke" ? parts : nil
    }
    var displayName: String { name == clusterID ? (gkeParts?.last ?? name) : name }
    var auth: String {
        native != nil
            ? "Sign in with Google"
            : google ? "GKE credential plugin" : user.token.text.isEmpty ? "Client certificate" : "Bearer token"
    }
    var files: [String] {
        [cluster["certificate-authority"], user["client-certificate"], user["client-key"]].map(\.text).filter {
            !$0.isEmpty
        }
    }
    var fingerprint: String {
        if let native { return "google." + native.session.identity.subject + "." + native.endpoint.target.id }
        #if os(macOS)
            let values = [
                name, userName, namespace, clusterID, cluster.pretty, user.pretty, account,
                google ? (try? CLI.locate("gke-gcloud-auth-plugin")) ?? "" : "",
            ]
            return SHA256.hash(data: Data(values.joined(separator: "\0").utf8)).map { String(format: "%02x", $0) }
                .joined()
        #else
            return ""
        #endif
    }
    func historyToken(_ binding: CloudBinding) async throws -> String {
        if let native {
            guard binding == native.binding else { throw Issue("The Google connection changed. Reconnect to load history.") }
            return try await native.session.token()
        }
        #if os(macOS)
            return try await GoogleCredential(account: binding.account, cluster: false).token()
        #else
            throw Issue("Sign in to Google to search History.")
        #endif
    }
    #if os(macOS)
        func reviewed() async throws -> Connection {
            guard !cluster["insecure-skip-tls-verify"].yes, cluster["proxy-url"].text.isEmpty,
                cluster["tls-server-name"].text.isEmpty, server.hasPrefix("https://")
            else {
                throw Issue("Only verified HTTPS endpoints without a custom proxy or server name are supported.")
            }
            guard user["as"].text.isEmpty && user["auth-provider"] == .null && user.tokenFile.text.isEmpty else {
                throw Issue("Unsupported kubeconfig identity. Choose a token, a client certificate or the GKE plugin.")
            }
            if user.exec != .null {
                let exec = user.exec
                guard exec.command.text == "gke-gcloud-auth-plugin", exec.args.list.isEmpty, exec.env.list.isEmpty
                else {
                    throw Issue(
                        "Only the standard gke-gcloud-auth-plugin with no custom arguments or environment is allowed.")
                }
                _ = try CLI.locate("gke-gcloud-auth-plugin")
                return Connection(
                    name: name, namespace: namespace, userName: userName, clusterID: clusterID, cluster: cluster,
                    user: user, account: try await CLI.account())
            }
            return self
        }
        func verifyWriteIdentity(activeAccount: @Sendable () async throws -> String = CLI.account) async throws {
            if let native {
                _ = try await native.session.token()
                return
            }
            if google {
                guard !account.isEmpty, try await activeAccount() == account else {
                    throw Issue("The active Google account changed. Reconnect to review it.")
                }
            }
        }

        @concurrent func connect() async throws -> API {
            if let native {
                return try native.client()
            }
            func material(_ source: JSON, _ key: String) throws -> Data? {
                if !source[key + "-data"].text.isEmpty {
                    guard let data = Data(base64Encoded: source[key + "-data"].text) else {
                        throw Issue("Invalid \(key) data.")
                    }
                    return data
                }
                return source[key].text.isEmpty ? nil : try Data(contentsOf: URL(fileURLWithPath: source[key].text))
            }
            guard let endpoint = URL(string: server) else { throw Issue("Invalid server address.") }
            let ca = try material(cluster, "certificate-authority")
            if google {
                let provider = GoogleCredential(account: account, cluster: true)
                return try API(server: endpoint, ca: ca, token: { try await provider.token() })
            }
            let cert = try material(user, "client-certificate")
            let key = try material(user, "client-key")
            guard cert != nil || !user.token.text.isEmpty else {
                throw Issue("Missing client certificate or bearer token.")
            }
            return try API(server: endpoint, ca: ca, cert: cert, key: key, token: { user.token.text })
        }
        static func read(_ files: [String]) async throws -> [Connection] {
            var users = [String: JSON]()
            var clusters = [String: JSON]()
            var contexts = [String: JSON]()
            for file in files where FileManager.default.fileExists(atPath: file) {
                let config = try JSON.parse(
                    await CLI.run("kubectl", ["config", "view", "--raw", "-o", "json", "--kubeconfig", file]))
                func resolved(_ item: JSON) -> JSON {
                    var fields = item.fields
                    for field in ["certificate-authority", "client-certificate", "client-key"] {
                        let path = item[field].text
                        if !path.isEmpty && !path.hasPrefix("/") {
                            fields[field] = .string(
                                URL(fileURLWithPath: file).deletingLastPathComponent().appending(path: path)
                                    .standardizedFileURL.path)
                        }
                    }
                    return .object(fields)
                }
                for item in config.clusters.list where clusters[item.name.text] == nil {
                    clusters[item.name.text] = resolved(item.cluster)
                }
                for item in config.users.list where users[item.name.text] == nil {
                    users[item.name.text] = resolved(item.user)
                }
                for item in config.contexts.list where contexts[item.name.text] == nil {
                    contexts[item.name.text] = item.context
                }
            }
            return contexts.keys.sorted().compactMap { name in
                guard let c = contexts[name], let cluster = clusters[c.cluster.text] else { return nil }
                return Connection(
                    name: name, namespace: c.namespace.text.or("default"), userName: c.user.text,
                    clusterID: c.cluster.text,
                    cluster: cluster, user: users[c.user.text] ?? .null, account: "")
            }
        }
    #else
        func verifyWriteIdentity() async throws {
            guard let native else { throw Issue("Sign in to Google to review changes.") }
            _ = try await native.session.token()
        }
    #endif
}
