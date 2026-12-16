import KdeckKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case health = "Health"
    case pods = "Pods"
    case logs = "Logs"
    case rollouts = "Rollouts"
    case events = "Events"
    var id: String { rawValue }
}

@Observable final class Workspace {
    var showGoogle = false
    var googleSession: GoogleSession?
    var connections = [Connection]()
    var active: Connection?
    var pending: Connection?
    var demo = false
    var namespaces = [String]()
    var allAllowed = false
    private(set) var scope = NamespaceScope.standard
    var api: API?
    var problem = ""
    var loading = false
    var workloads = [Workload]()
    nonisolated struct Feed: Hashable, Sendable {
        let namespace: String
        let kind: String
    }
    var collections = [Feed: CollectionState]()
    var workloadSort = [
        KeyPathComparator(\Workload.rank), KeyPathComparator(\Workload.name), KeyPathComparator(\Workload.namespace),
    ]
    var selected: String?
    var detailID: String?
    var page = Page.health
    var podID: String?
    var revisionID: String?
    var filter = ""
    var status = "All rollouts"
    var showContext = false
    var showNamespace = false
    var showCluster = false
    var showingNodes = false
    private(set) var reviewID = UUID()
    var action: Change? {
        didSet { if oldValue != action { reviewID = UUID() } }
    }
    var outcome = ""
    var logs = LogModel()
    var epoch = UUID()
    var focusFind = UUID()
    var focusFilter = UUID()
    var lastSync: Date? { collections.values.map(\.updated).max() }

    /// The latest successful list or watch update for the relevant feed(s).
    /// With all namespaces selected Kubernetes supplies one cluster-wide feed per kind.
    func lastActivity(in namespace: String? = nil, kind: String? = nil) -> Date? {
        let target = scope.isAll ? "" : namespace
        return collections.compactMap { feed, state -> Date? in
            guard !state.stale, target == nil || feed.namespace == target, kind == nil || feed.kind == kind else {
                return nil
            }
            return state.updated
        }.max()
    }

    var selectedWorkload: Workload? { workloads.first { $0.id == (detailID ?? selected) } }
    // Read these values in App.body so SwiftUI refreshes the command menu along with the toolbar.
    struct Commands {
        let canChooseContext, canChooseNamespaces, canRefresh, canGoBack, canSwitchPage, canShowLogs: Bool
        let canFind, canFilter, canStep, canRestart, canScale: Bool

        func allows(_ change: Change) -> Bool {
            change == .restart ? canRestart : canScale
        }
    }

    var commands: Commands {
        let selected = selectedWorkload
        let connected = demo || api != nil
        let hasDetail = detailID != nil && selected != nil
        let editable = hasDetail && api != nil && !demo && !stale
        let overview = !showingNodes && connected && detailID == nil && (!loading || !workloads.isEmpty)
        let logFields = hasDetail && page == .logs && (!logs.history || logs.config != nil)
        return Commands(
            canChooseContext: !connections.isEmpty,
            canChooseNamespaces: connected && !showingNodes,
            canRefresh: !demo && !loading,
            canGoBack: showingNodes || detailID != nil,
            canSwitchPage: hasDetail,
            canShowLogs: !showingNodes && selected != nil,
            canFind: overview || logFields,
            canFilter: logFields,
            canStep: logFields && logs.hasMatches,
            canRestart: editable && selected?.restartable == true,
            canScale: editable)
    }
    var connectionName: String { demo ? "prod-eu" : active?.name ?? "" }
    private func fresh(_ kind: String, in namespace: String) -> Bool {
        let feed = Feed(namespace: scope.isAll ? "" : namespace, kind: kind)
        return collections[feed]?.stale == false
    }
    var stale: Bool {
        if demo { return false }
        if detailID != nil {
            guard let work = selectedWorkload else { return true }
            return !fresh("deployments", in: work.namespace)
        }
        return !scope.targets.allSatisfy { fresh("deployments", in: $0) }
    }
    func coverage(in namespace: String) -> Bool {
        demo || (fresh("replicasets", in: namespace) && fresh("pods", in: namespace))
    }
    var coverage: Bool { scope.targets.allSatisfy { coverage(in: $0) } }
    var warnings: [String] {
        collections.compactMap { feed, state -> String? in
            guard !state.warning.isEmpty else { return nil }
            let prefix = feed.namespace.isEmpty ? "" : feed.namespace + " · "
            let hint =
                active?.native != nil && state.warning.contains("Permission denied") ? " Check Kubernetes access." : ""
            return prefix + feed.kind.capitalized + " · " + state.warning + hint
        }.sorted()
    }
    private var bindingKey = "logging.demo"
    var binding: CloudBinding? {
        get {
            access(keyPath: \.binding)
            if demo { return Demo.binding }
            if let native = active?.native { return native.binding }
            guard let data = UserDefaults.standard.data(forKey: bindingKey) else { return nil }
            return try? JSONDecoder().decode(CloudBinding.self, from: data)
        }
        set {
            if !demo && active?.native == nil {
                withMutation(keyPath: \.binding) {
                    UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: bindingKey)
                }
            }
        }
    }
    @ObservationIgnored var jobs = [Task<Void, Never>]()
    @ObservationIgnored var loader: Task<Void, Never>?
    @ObservationIgnored private var collectionRevision = 0
    @ObservationIgnored var rebuilding: Task<Void, Never>?
    @ObservationIgnored var selectionTask: Task<Void, Never>?
    private var preferences: UserDefaults { .standard }

    #if os(macOS)
        func bootstrap() {
            let paths =
                ProcessInfo.processInfo.environment["KUBECONFIG"]?.split(separator: ":").map(String.init) ?? [
                    NSHomeDirectory() + "/.kube/config"
                ]
            load(preferences.stringArray(forKey: "files") ?? paths, restore: true)
        }
        func openFile() {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.showsHiddenFiles = true
            panel.message = "Choose one or more trusted kubeconfig files."
            if panel.runModal() == .OK { load(panel.urls.map(\.path), restore: false) }
        }
        func load(_ files: [String], restore: Bool) {
            loader?.cancel()
            reset()
            connections = []
            active = nil
            demo = false
            api = nil
            loading = true
            loader = Task {
                do {
                    let result = try await Connection.read(files)
                    try Task.checkCancellation()
                    connections = result
                    if !restore && result.isEmpty { problem = "No contexts found. Choose another kubeconfig." }
                    if !result.isEmpty { preferences.set(files, forKey: "files") }
                    loading = false
                    if restore, let saved = preferences.string(forKey: "selectedContext"),
                        let context = result.first(where: { $0.name == saved })
                    {
                        choose(context, restore: true)
                    } else if !restore && result.count == 1 {
                        choose(result[0])
                    }
                } catch {
                    if !Task.isCancelled {
                        problem = error.localizedDescription
                        loading = false
                    }
                }
            }
        }
        func choose(_ connection: Connection, restore: Bool = false) {
            showContext = false
            selectionTask?.cancel()
            selectionTask = Task {
                do {
                    let reviewed = try await connection.reviewed()
                    try Task.checkCancellation()
                    if restore && preferences.string(forKey: "trusted." + connection.name) == reviewed.fingerprint {
                        connect(reviewed)
                    } else {
                        pending = reviewed
                    }
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }
        func connect(_ context: Connection) {
            reset()
            pending = nil
            active = context
            bindingKey = "logging." + context.fingerprint
            demo = false
            api = nil
            loading = true
            jobs.append(
                Task {
                    do {
                        let client = try await context.connect()
                        try Task.checkCancellation()
                        api = client
                        preferences.set(context.fingerprint, forKey: "trusted." + context.name)
                        preferences.set(context.name, forKey: "selectedContext")
                        let stored = preferences.object(forKey: "ns." + context.fingerprint)
                        guard let next = NamespaceScope(stored: stored) ?? NamespaceScope([context.namespace]) else {
                            loading = false
                            problem = "Choose a valid Kubernetes namespace."
                            return
                        }
                        switchScope(next)
                    } catch {
                        if !Task.isCancelled {
                            loading = false
                            problem = error.localizedDescription
                        }
                    }
                })
        }
    #endif

    func useGoogle(_ session: GoogleSession, endpoint: GKEEndpoint) throws {
        guard googleSession === session else { throw CancellationError() }
        let native = NativeConnection(endpoint: endpoint, session: session)
        let client = try native.client()
        let target = endpoint.target
        let name = "gke_" + [target.project, target.location, target.name].joined(separator: "_")
        let context = Connection(
            name: name, namespace: "default", userName: session.identity.email, clusterID: name,
            cluster: .object(["server": .string(endpoint.server.absoluteString)]), user: .null,
            account: session.identity.email,
            native: native)
        demo = false
        active = context
        api = client
        preferences.removeObject(forKey: "selectedContext")
        preferences.set(try JSONEncoder().encode(target), forKey: "google.last." + session.identity.subject)
        switchScope(NamespaceScope(stored: preferences.object(forKey: "ns." + context.fingerprint)) ?? .standard)
        showGoogle = false
    }

    func signOutGoogle(remove: () throws -> Void = GoogleKeychain.remove) async throws {
        let session = googleSession
        try remove()
        if let session {
            preferences.removeObject(forKey: "google.last." + session.identity.subject)
            if active?.native?.session === session {
                reset()
                active = nil
                api = nil
            }
            googleSession = nil
            await session.invalidate()
        }
    }

    func suspend(stopLogs: Bool = true) {
        if action != nil { outcome = "Review interrupted. Check the latest state before trying again." }
        jobs.forEach { $0.cancel() }
        jobs.removeAll()
        rebuilding?.cancel()
        rebuilding = nil
        epoch = UUID()
        if stopLogs { logs.stop() }
        action = nil
        for key in Array(collections.keys) { collections[key]?.stale = true }
    }

    func reset() {
        showingNodes = false
        loader?.cancel()
        loader = nil
        selectionTask?.cancel()
        suspend()
        logs = LogModel()
        detailID = nil
        selected = nil
        action = nil
        outcome = ""
        pending = nil
        podID = nil
        revisionID = nil
        filter = ""
        status = "All rollouts"
        collections = [:]
        workloads = []
        problem = ""
        loading = false
        namespaces = []
        allAllowed = false
        scope = .standard
        showNamespace = false
    }
    func showDemo() {
        loader?.cancel()
        reset()
        demo = true
        active = nil
        api = nil
        switchScope(NamespaceScope(["orders"])!)
    }
    func switchScope(_ next: NamespaceScope) {
        guard demo || api != nil else { return }
        reset()
        scope = next
        if demo {
            namespaces = Demo.namespaces
            allAllowed = true
            workloads = Demo.workloads.filter { next.contains($0.namespace) }
            selected = workloads.first?.id
            return
        }
        guard let api, let active else { return }
        preferences.set(next.targets, forKey: "ns." + active.fingerprint)
        loading = true
        discover(api)
        watch(api)
    }
    func discover(_ client: API) {
        let generation = epoch
        jobs.append(
            Task {
                let result = try? await client.list("api/v1/namespaces")
                guard generation == epoch else { return }
                namespaces = result?.0.map(\.title) ?? []
                let allowed = try? await Review.authorized(client, namespace: "", resource: "deployments", verb: "list")
                if generation == epoch { allAllowed = allowed == true }
            })
    }
    func watch(_ client: API) {
        let generation = epoch
        let kinds = ["deployments", "replicasets", "pods"]
        let monitoring = client.monitoringClient(watchCount: scope.targets.count * kinds.count)
        for namespace in scope.targets {
            for kind in kinds {
                let feed = Feed(namespace: namespace, kind: kind)
                let monitor = Monitor(api: monitoring, path: API.path(kind, namespace)) { [weak self] value in
                    await self?.receive(value, feed: feed, generation: generation)
                }
                jobs.append(Task { await monitor.run() })
            }
        }
    }
    func receive(_ state: CollectionState, feed: Feed, generation: UUID) {
        guard epoch == generation, scope.targets.contains(feed.namespace) else { return }
        collections[feed] = state
        if state.stale && action != nil && stale {
            action = nil
            outcome = "The connection changed. Review the latest Deployment before trying again."
        }
        collectionRevision += 1
        // Batch concurrent list/watch updates, without postponing a rebuild on every event.
        guard rebuilding == nil else { return }
        rebuilding = Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled, epoch == generation else { return }
            var revision = collectionRevision
            while true {
                let input = collections
                let targets = scope.targets
                let results = await Task.detached {
                    func rows(_ kind: String) -> [JSON] {
                        targets.flatMap { namespace -> [JSON] in
                            guard let state = input[Feed(namespace: namespace, kind: kind)] else { return [] }
                            return state.rows.values.filter { namespace.isEmpty || $0.ns == namespace }
                        }
                    }
                    return Workload.join(rows("deployments"), rows("replicasets"), rows("pods"))
                }.value
                guard !Task.isCancelled && epoch == generation else { return }
                workloads = results
                if targets.allSatisfy({ input[Feed(namespace: $0, kind: "deployments")] != nil }) {
                    loading = false
                }
                if detailID == nil, let selected, !results.contains(where: { $0.id == selected }) {
                    self.selected = nil
                }
                if detailID != nil && selectedWorkload == nil {
                    logs.stop()
                    action = nil
                }
                if revision == collectionRevision { break }
                revision = collectionRevision
            }
            rebuilding = nil
        }
    }
    func refresh() {
        if demo { return }
        #if os(macOS)
            if active?.native == nil {
                if let active, collections.values.contains(where: { $0.warning.contains("Credentials expired") }) {
                    choose(active)
                    return
                }
                if api == nil {
                    if let active { choose(active) } else { bootstrap() }
                    return
                }
            }
        #endif
        guard let api else { return }
        suspend(stopLogs: false)
        discover(api)
        watch(api)
    }
    func open(_ item: Workload, tab: Page = .health, pod: Pod? = nil, container: String = "") {
        if detailID != item.id {
            action = nil
            logs.stop()
            logs = LogModel()
            outcome = ""
        }
        detailID = item.id
        selected = item.id
        page = tab
        revisionID = nil
        podID = pod?.id
        if tab == .logs { logs.select(item, pod: pod, container: container, binding: binding) }
    }
    func switchPage(_ next: Page) {
        guard detailID != nil, selectedWorkload != nil, page != next else { return }
        if next == .pods { revisionID = nil }
        page = next
    }
    func validReview(_ review: Review, api client: API, session: UUID, id: UUID) -> Bool {
        guard api === client, epoch == session, reviewID == id, action == review.operation, !demo,
            detailID == review.target.id, let work = selectedWorkload
        else { return false }
        return !stale && work.raw.metadata.resourceVersion.text == review.version
    }

    // Owned by the sheet's .task so closing the sheet cancels a suspended preflight.
    func submit(_ review: Review, api client: API, count: Int?, session: UUID, id: UUID) async {
        guard validReview(review, api: client, session: session, id: id), let context = active else { return }
        let message: String
        do {
            _ = try await review.submit(client, count: count) { @MainActor [weak self] in
                try Task.checkCancellation()
                try await context.verifyWriteIdentity()
                guard let self, self.validReview(review, api: client, session: session, id: id) else {
                    throw Issue("Review expired. Check the current Deployment and try again.")
                }
            }
            message =
                review.operation == .restart
                ? "Restart accepted. Watch the new revision below."
                : "Scale to \(count ?? 0) accepted. Watch readiness below."
        } catch {
            message =
                "Change could not be confirmed. " + error.localizedDescription
                + " Check current state before retrying."
        }
        // A watch may already have published the new resourceVersion after a successful write.
        guard !Task.isCancelled, epoch == session, api === client, reviewID == id,
            detailID == review.target.id, action == review.operation
        else { return }
        action = nil
        outcome = message
        page = .rollouts
        refresh()
    }

    func back() {
        if showingNodes { showingNodes = false; return }
        logs.stop()
        logs = LogModel()
        detailID = nil
        action = nil
        outcome = ""
    }
}
