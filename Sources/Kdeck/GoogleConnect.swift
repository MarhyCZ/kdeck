import AuthenticationServices
import KdeckKit
import SwiftUI

struct GoogleConnect: View {
    @Bindable var space: Workspace
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @AppStorage("google.clientID") private var savedID = ""
    @State private var clientID = ""
    @State private var project = ""
    @State private var manual = ""
    @State private var search = ""
    @State private var projects = [GoogleProject]()
    @State private var clusters = [ClusterTarget]()
    @State private var missing = [String]()
    @State private var message = ""
    @State private var keychainFailure = false
    private enum Request: Equatable {
        case restore, login, logout, projects
        case clusters(String)
        case connect(ClusterTarget)
    }
    @State private var request: Request? = .restore
    init(space: Workspace, previewProjects: [GoogleProject]? = nil, previewClusters: [ClusterTarget] = []) {
        self.space = space
        if let previewProjects {
            _request = State(initialValue: nil)
            _projects = State(initialValue: previewProjects)
            _clusters = State(initialValue: previewClusters)
            _project = State(initialValue: previewClusters.first?.project ?? "")
        }
    }

    private var busy: Bool { request != nil }
    private var recent: ClusterTarget? {
        guard let session = space.googleSession,
            let data = UserDefaults.standard.data(forKey: "google.last." + session.identity.subject)
        else { return nil }
        return try? JSONDecoder().decode(ClusterTarget.self, from: data)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(
                    project.isEmpty
                        ? (space.googleSession == nil ? "Connect to GKE" : "Google Projects") : "GKE Clusters",
                    systemImage: "cloud"
                ).font(.title2.bold())
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let session = space.googleSession {
                HStack {
                    Text(session.identity.email).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button("Sign Out") { request = .logout }.disabled(request == .logout)
                }
                Divider()
            }
            if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary)
                }
            }
            if !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if space.googleSession == nil {
                if request != .restore { login }
            } else if project.isEmpty {
                projectList
            } else {
                clusterList
            }
        }
        .padding(20)
        #if os(macOS)
            .frame(width: 544, height: space.googleSession == nil ? 412 : 548, alignment: .topLeading)
        #else
            .onChange(of: scenePhase) { _, phase in
                if phase == .background, busy, request != .login && request != .logout {
                    request = nil
                    message = "Connection paused. Refresh or choose a project to continue."
                }
            }
        #endif
        .task(id: request) {
            guard let job = request else { return }
            message = ""
            defer { if !Task.isCancelled, request == job { request = nil } }
            do { try await run(job) } catch {
                guard !Task.isCancelled else { return }
                if job == .restore && space.googleSession == nil { keychainFailure = true }
                message =
                    (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    ? "Sign-in canceled. You can try again." : error.localizedDescription
            }
        }
    }
    private var progress: String {
        switch request {
        case .restore: "Checking saved account…"
        case .login: "Waiting for Google…"
        case .logout: "Signing out…"
        case .projects: "Loading projects…"
        case .clusters: "Finding clusters…"
        case .connect: "Checking the cluster endpoint…"
        case nil: ""
        }
    }
    private var login: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sign in to browse projects and clusters, follow live Pods and search Cloud Logging.")
                Divider()
                Text("Google OAuth client ID").font(.headline)
                TextField("…apps.googleusercontent.com", text: $clientID).textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                VStack(alignment: .leading, spacing: 4) {
                    Text("Use the public ID of an iOS client registered for this bundle ID.").foregroundStyle(
                        .secondary)
                    Text(Bundle.main.bundleIdentifier ?? "com.michal.kdeck").font(.body.monospaced()).textSelection(
                        .enabled)
                    Link(
                        "Open Google Auth Platform",
                        destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
                }
                Divider()
                Text(
                    "Google will request your email and Google Cloud access. kdeck keeps your sign-in in Keychain on this device."
                ).foregroundStyle(.secondary)
                if keychainFailure {
                    Button("Retry Keychain") { request = .restore }
                    Button("Remove Saved Sign-In", role: .destructive) { request = .logout }
                } else {
                    Button("Sign in with Google") { request = .login }
                        .controlSize(.large).buttonStyle(.borderedProminent).disabled(clientID.isEmpty || busy)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        }
    }
    private var projectList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let recent {
                Button {
                    request = .connect(recent)
                } label: {
                    Label("Reconnect to " + recent.id, systemImage: "arrow.clockwise")
                }.disabled(busy && request != .projects)
            }
            HStack {
                TextField("Search by name or ID", text: $search).textFieldStyle(.roundedBorder)
                Button("Refresh", systemImage: "arrow.clockwise") { request = .projects }
                    .labelStyle(.iconOnly).help("Refresh projects").disabled(busy)
            }
            let matches = projects.filter { self.matches($0.title + " " + $0.id) }
            List(matches) { item in
                choice(item.title, item.id, "folder") { request = .clusters(item.id) }
            }.listStyle(.plain).disabled(busy)
                .overlay {
                    if matches.isEmpty && !busy {
                        Text(search.isEmpty ? "No projects listed" : "No matching projects").foregroundStyle(.secondary)
                    }
                }
            HStack {
                TextField("Enter a project ID", text: $manual).textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                Button("Find Clusters") { request = .clusters(manual) }.disabled(
                    !Discovery.validID(manual) || (busy && request != .projects))
            }
        }
    }
    private func matches(_ text: String) -> Bool { search.isEmpty || text.localizedCaseInsensitiveContains(search) }
    private var clusterList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Projects", systemImage: "chevron.left") {
                    project = ""
                    search = ""
                    message = ""
                    request = projects.isEmpty ? .projects : nil
                }.disabled(request == .logout)
                Text(project).font(.headline).textSelection(.enabled)
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { request = .clusters(project) }
                    .labelStyle(.iconOnly).help("Refresh clusters").disabled(busy)
            }
            if !missing.isEmpty {
                Text("Unavailable locations · " + missing.joined(separator: ", ")).foregroundStyle(.secondary)
            }
            TextField("Search clusters or locations", text: $search).textFieldStyle(.roundedBorder)
            let items = clusters.filter { matches($0.name + " " + $0.location) }
            List(items) { item in
                choice(item.name, item.location, "square.3.layers.3d") { request = .connect(item) }
            }.listStyle(.plain).disabled(busy)
                .overlay {
                    if items.isEmpty && !busy && message.isEmpty {
                        Text("No matching clusters").foregroundStyle(.secondary)
                    }
                }
            Text(
                "Private endpoints may require a VPN. Kubernetes and Cloud Logging permissions are checked separately."
            )
            .font(.callout).foregroundStyle(.secondary)
        }
    }
    private func choice(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func run(_ job: Request) async throws {
        switch job {
        case .restore:
            clientID = savedID.or(Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String ?? "")
            keychainFailure = false
            if space.googleSession == nil, let record = try await Self.savedAccount() {
                try Task.checkCancellation()
                space.googleSession = GoogleSession(record)
            }
            if space.googleSession != nil { request = .projects }
        case .login:
            let flow = try GoogleAuthorization(clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines))
            let callback = try await browser.authenticate(using: flow.url, callbackURLScheme: flow.scheme)
            let session = try await GoogleSession.authorize(flow, callback: callback)
            try Task.checkCancellation()
            try GoogleKeychain.save(session.identity)
            savedID = flow.clientID
            space.googleSession = session
            request = .projects
        case .logout:
            try await space.signOutGoogle()
            keychainFailure = false
            projects = []
            clusters = []
            project = ""
            manual = ""
            search = ""
        default:
            guard let session = space.googleSession else { return }
            let api = Discovery(token: { try await session.token() })
            switch job {
            case .projects:
                let items = try await api.projects()
                guard space.googleSession === session, !Task.isCancelled else { return }
                projects = items
            case .clusters(let id):
                project = id
                clusters = []
                missing = []
                search = ""
                let result = try await api.clusters(id)
                guard space.googleSession === session, !Task.isCancelled else { return }
                clusters = result.items
                missing = result.missing
            case .connect(let target):
                let endpoint = try await api.resolve(target)
                try Task.checkCancellation()
                try space.useGoogle(session, endpoint: endpoint)
            default: break
            }
        }
    }
    @concurrent nonisolated static func savedAccount() async throws -> GoogleIdentity? {
        try GoogleKeychain.read()
    }
}
