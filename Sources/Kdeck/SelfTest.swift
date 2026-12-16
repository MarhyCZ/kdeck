import Foundation
import KdeckKit

@MainActor
enum SelfTest {
    static func run() async throws {
        let space = Workspace()
        try await verifyGoogle()
        try await verifyStatefulSets()
        verifyMixedWorkloads()
        let disconnected = space.commands
        precondition(!disconnected.canChooseNamespaces && !disconnected.canGoBack && !disconnected.canShowLogs)
        space.loading = true
        space.switchScope(.all)
        precondition(space.loading && space.scope == .standard)
        space.showDemo()
        precondition(space.commands.canFind && space.commands.canChooseNamespaces && !space.commands.canFilter)
        let w = space.workloads[0]
        precondition(space.workloads.count == 11 && w.state == .stalled)
        precondition(w.pods.count == 3 && w.restarts == 12 && w.sets.count == 2)
        print("PASS workload, revision and container relationships")
        space.showingNodes = true
        precondition(space.commands.canGoBack && !space.commands.canFind && !space.commands.canChooseNamespaces)
        let nodes = SampleMetrics.snapshot
        precondition(nodes.nodes.count == 6 && nodes.nodes.filter { $0.cpu != nil }.count == 5)
        let provider = try space.metricsProvider(for: Demo.binding)
        let end = Date()
        let nodeHistory = try await provider.history(MetricsQuery(target: .nodes, start: end.addingTimeInterval(-3600), end: end))
        precondition(nodeHistory.reporting[.cpu]?[end] == 6 && nodeHistory.totals[.memory]?.count == 60)
        space.back()
        precondition(!space.showingNodes && space.commands.canChooseNamespaces)
        print("PASS Nodes navigation, partial usage and sample history")
        await verifyRecoveredPod()
        space.switchPage(.events)
        precondition(space.page == .health && space.detailID == nil)
        space.filter = "check"
        space.open(w, tab: .pods, pod: w.pods[0])
        let first = space.logs
        space.revisionID = w.pods[0].owner
        for page in Page.allCases {
            space.switchPage(page)
            precondition(space.page == page && space.detailID == w.id && first === space.logs)
        }
        precondition(space.podID == w.pods[0].id && space.revisionID == nil)
        space.back()
        precondition(space.detailID == nil && space.selected == w.id && space.filter == "check")
        space.filter = ""
        print("PASS tab routing, Pod selection and return to filtered workloads")
        space.open(w, tab: .logs)
        let log = space.logs
        log.sync(w, space: space)
        log.filter = "timeout"
        log.find = "gateway"
        log.refilter()
        await log.filtering?.value
        precondition(log.visible.count == 15 && log.matches.count == 15)
        log.step(-1)
        precondition(log.selection == log.matches.last && log.matchPosition == "15 of 15")
        log.step(1)
        precondition(log.selection == log.matches.first && log.matchPosition == "1 of 15")
        precondition(log.selected?.original.contains("gateway") == true)
        precondition(space.commands.canGoBack && space.commands.canStep && space.commands.canFilter)
        precondition(!space.commands.canScale && !space.commands.canRestart)
        print("PASS live filtering, find and original selection")
        await verifyLogSources(w)
        await verifyLiveIdentity()
        await verifyFilteredTail()
        // Exercise the real filtering path at the maximum row count, independently of rendering.
        let load = LogModel()
        for i in 0..<20_000 {
            load.live.append(
                LogEntry(
                    timestamp: "2026-01-01T10:00:00Z", pod: "worker", container: "api",
                    message: i.isMultiple(of: 4) ? "upstream timeout" : "request complete"))
        }
        let clock = ContinuousClock()
        var timings = [Duration]()
        for _ in 0..<20 {
            let time = await clock.measure {
                load.filter = "timeout"
                load.refilter()
                await load.filtering?.value
            }
            precondition(load.visible.count == 5000)
            timings.append(time)
        }
        print("PASS 20,000 buffered entries, p95 filter computation", timings.sorted()[18])
        let original = load.visible
        load.find = "timeout"
        load.refilter()
        await load.filtering?.value
        var batch = LogBuffer()
        func record(_ time: String, _ message: String) -> LogEntry {
            .live("2026-01-01T10:00:" + time + "Z " + message, pod: "worker", container: "api")
        }
        let newest = record("10", "new timeout")
        let sameTime = record("00", "equal timestamp timeout")
        batch.append(newest)
        batch.append(sameTime)
        load.receive(batch)
        await load.filtering?.value
        // At capacity, the first match has aged out. The new equal timestamp follows all older ties.
        precondition(load.visible == Array(original.dropFirst()) + [sameTime, newest])
        precondition(load.matches == load.visible.map(\.id))
        let request = load.scrollRequest
        var noise = LogBuffer()
        noise.append(record("11", "ok"))
        load.receive(noise)
        await load.filtering?.value
        precondition(load.scrollRequest == request && load.visible.last == newest)
        load.find = ""
        load.refilter()
        await load.filtering?.value
        timings = []
        for i in 0..<20 {
            var next = LogBuffer()
            next.append(record("12", "ok \(i)"))
            let time = await clock.measure {
                load.receive(next)
                await load.filtering?.value
            }
            timings.append(time)
        }
        precondition(load.visible == Array(original.dropFirst(6)) + [sameTime, newest])
        print("PASS incremental live filtering, stable ties and eviction at 20,000 entries, p95", timings.sorted()[18])
        let worker = space.workloads[2]
        space.open(worker, tab: .logs)
        let history = space.logs
        precondition(history.history && worker.pods.isEmpty && !worker.restartable)
        history.phrase = "invoice retry"
        history.search(worker, space: space)
        await history.filtering?.value
        precondition(history.visible.count == 45 && history.submitted?.filter.contains("invoice-worker") == true)
        history.resetHistory()
        precondition(history.results.isEmpty && history.next.isEmpty)
        print("PASS zero-replica history and query reset")
        let epoch = space.epoch
        let pair = NamespaceScope(["orders", "inventory"])!
        space.switchScope(pair)
        space.receive(
            CollectionState([worker.raw], version: "1"),
            feed: .init(namespace: "orders", kind: "deployments"), generation: epoch)
        precondition(space.collections.isEmpty && space.logs !== history && space.detailID == nil)
        precondition(space.workloads.count == 13 && !space.workloads.contains { $0.namespace == "web" })
        let duplicate = space.workloads.first { $0.name == w.name && $0.namespace == "inventory" }!
        precondition(duplicate.id != w.id && duplicate.pods.count == 2 && duplicate.restarts == 0)
        space.open(duplicate, tab: .logs)
        space.logs.history = true
        space.logs.search(duplicate, space: space)
        precondition(space.logs.submitted?.filter.contains("namespace_name=\"inventory\"") == true)
        precondition(space.selectedWorkload?.id == duplicate.id)
        space.switchScope(.all)
        precondition(space.workloads.count == 14)
        print("PASS combined namespaces, duplicate names, isolated log queries and stale scope rejection")

        verifyActivityScope(pair)

        let feeds = Workspace()
        feeds.api = try API(
            server: URL(string: "https://example.invalid")!, mock: { _ in throw Issue("No network in tests") })
        feeds.switchScope(pair)
        func publish(_ namespace: String, _ kind: String, _ rows: [JSON], denied: Bool = false) {
            var state = CollectionState(rows, version: "1")
            state.stale = denied
            if denied { state.warning = "Permission denied" }
            feeds.receive(state, feed: .init(namespace: namespace, kind: kind), generation: feeds.epoch)
        }
        publish("orders", "deployments", [w.raw, duplicate.raw])
        publish("web", "deployments", [worker.raw])
        publish("orders", "replicasets", w.sets)
        publish(
            "orders", "pods",
            w.pods.map { pod in
                .object([
                    "metadata": .object([
                        "uid": .string(pod.id), "namespace": .string(w.namespace),
                        "ownerReferences": .array([.object(["controller": .bool(true), "uid": .string(pod.owner)])]),
                    ])
                ])
            })
        publish("inventory", "deployments", [duplicate.raw])
        publish("inventory", "pods", [], denied: true)
        await feeds.rebuilding?.value
        precondition(feeds.collections.count == 5 && feeds.workloads.count == 2)
        precondition(feeds.workloads.first { $0.id == w.id }?.pods.count == 3)
        precondition(!feeds.coverage && feeds.coverage(in: "orders") && !feeds.coverage(in: "inventory"))
        precondition(feeds.warnings == ["inventory · Pods · Permission denied"])
        publish("inventory", "deployments", [duplicate.raw], denied: true)
        await feeds.rebuilding?.value
        precondition(feeds.stale)
        feeds.open(w)
        precondition(!feeds.stale)
        feeds.open(duplicate)
        precondition(feeds.stale)
        publish("inventory", "deployments", [])
        await feeds.rebuilding?.value
        precondition(feeds.selectedWorkload == nil && feeds.workloads.map(\.id) == [w.id])
        precondition(!feeds.commands.canSwitchPage && feeds.commands.canGoBack && !feeds.commands.canShowLogs)
        print("PASS command availability and disconnected scope guard")
        print("PASS independent watches, partial access and per-namespace action freshness")
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = """
            apiVersion: v1
            kind: Config
            clusters:
            - name: local
              cluster:
                server: https://example.invalid:6443
                certificate-authority: cluster.pem
            contexts:
            - name: test
              context:
                namespace: app
                cluster: local
                user: example
            users:
            - name: example
              user:
                token: sample-only
            current-context: test
            """
        let file = dir.appending(path: "config")
        try config.write(to: file, atomically: true, encoding: .utf8)
        let other = dir.appending(path: "other")
        try config.replacingOccurrences(of: "example.invalid", with: "other.invalid").write(
            to: other, atomically: true, encoding: .utf8)
        let contexts = try await Connection.read([file.path, other.path])
        guard let context = contexts.first else { throw Issue("Missing fixture context") }
        let reviewed = try await context.reviewed()
        precondition(
            contexts.count == 1 && reviewed.server == "https://example.invalid:6443" && context.namespace == "app")
        precondition(context.files.first == dir.appending(path: "cluster.pem").path)
        let altered = try await Connection.read([other.path])
        precondition(altered.first?.fingerprint != reviewed.fingerprint)
        let unchanged = try String(contentsOf: file, encoding: .utf8)
        precondition(unchanged == config)
        print("PASS kubeconfig precedence, relative paths and trust invalidation")
        try await verifyActionSession(context)
        let untrusted = Connection(
            name: "untrusted", namespace: "app", userName: "user", clusterID: "example", cluster: context.cluster,
            user: .object(["exec": .object(["command": .string("other-helper")])]), account: "")
        do {
            _ = try await untrusted.reviewed()
            throw CheckFailure.untrusted
        } catch is Issue { print("PASS credential helper rejected before execution") }
        if let folder = ProcessInfo.processInfo.environment["KDECK_TEST_CERT_DIR"] {
            let base = URL(fileURLWithPath: folder)
            for name in ["rsa", "ec"] {
                let cert = try Data(contentsOf: base.appending(path: name + ".pem"))
                let key = try Data(contentsOf: base.appending(path: name + ".key"))
                _ = try API(server: URL(string: "https://example.invalid")!, ca: cert, cert: cert, key: key)
            }
            print("PASS RSA and EC client credential loading")
        }
    }
    private static func verifyActivityScope(_ pair: NamespaceScope) {
        let space = Workspace()
        space.showDemo()
        space.switchScope(pair)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func publish(_ namespace: String, _ kind: String, after seconds: Double, stale: Bool = false) {
            var state = CollectionState([], version: "1")
            state.updated = base.addingTimeInterval(seconds)
            state.stale = stale
            space.collections[.init(namespace: namespace, kind: kind)] = state
        }
        publish("orders", "pods", after: 0)
        publish("orders", "replicasets", after: 10)
        publish("inventory", "pods", after: 30)
        publish("inventory", "deployments", after: 40, stale: true)
        precondition(space.lastActivity(in: "orders", kind: "pods") == base)
        precondition(space.lastActivity(in: "orders") == base.addingTimeInterval(10))
        precondition(space.lastActivity() == base.addingTimeInterval(30))
        precondition(space.lastActivity(in: "inventory", kind: "deployments") == nil)
        space.switchScope(.all)
        publish("", "pods", after: 60)
        precondition(space.lastActivity(in: "orders", kind: "pods") == base.addingTimeInterval(60))
        print("PASS freshness follows selected namespace and resource, excludes stale feeds")
    }

    private static func verifyFilteredTail() async {
        let log = LogModel()
        let inbox = Inbox()
        func line(_ time: String, _ pod: String, _ message: String) -> LogEntry {
            .live("2026-12-15T13:\(time)Z " + message, pod: pod, container: "worker")
        }
        func flush(_ rows: [LogEntry]) async {
            for row in rows { await inbox.push(row) }
            guard let batch = await inbox.drain() else { preconditionFailure("Missing batch") }
            log.receive(batch)
            await log.filtering?.value
        }
        let older = line("28:44", "a", "161 items/min")
        let newer = line("34:17.002", "b", "215 ITEMS/min")
        let unrelated = line("34:18", "b", "request complete")
        log.filter = "items/min"
        log.filterChanged()
        await flush([unrelated])
        precondition(log.visible.isEmpty && log.tail == .following)
        await flush([newer, older])
        precondition(log.visible == [older, newer] && log.scrollRequest?.row == newer.id)
        let first = log.scrollRequest
        log.scrolled(start: 30, end: 100, distanceToBottom: 0)
        log.scrolled(start: 100, end: 100, distanceToBottom: 8)
        precondition(log.tail == .following)
        log.pause()
        await flush([line("34:19", "a", "waiting")])
        precondition(log.tail == .paused && log.unseen == 1)
        log.resume()
        await log.filtering?.value
        precondition(log.scrollRequest != first && log.scrollRequest?.row == newer.id)
        precondition(log.tail == .following && log.unseen == 0)
        let next = line("34:20", "a", "221 items/min")
        await flush([next])
        precondition(log.visible.last == next && log.scrollRequest?.row == next.id)
        log.scrolled(start: 100, end: 40, distanceToBottom: 60)
        let held = log.scrollRequest
        let latest = line("34:21", "b", "241 items/min")
        await flush([latest])
        precondition(log.tail == .reading && log.visible.last == latest && log.scrollRequest == held)
        log.resume()
        await log.filtering?.value
        precondition(log.scrollRequest?.row == latest.id && log.tail == .following)
        log.pause()
        let pending = line("34:22", "a", "198 items/min")
        await flush([pending])
        precondition(log.visible.last == latest)
        log.resume()
        await log.filtering?.value
        precondition(log.visible.last == pending && log.filter == "items/min")
        log.filter = ""
        log.filterChanged()
        await log.filtering?.value
        precondition(log.visible.count == 7 && log.visible.contains(unrelated))
        log.history = true
        log.results = [newer, older]
        log.refilter()
        await log.filtering?.value
        precondition(log.visible == [newer, older])
        print("PASS interleaved filtered batches, manual pause, same-line Resume, scrollback and history order")
    }

    static func verifyLogSources(_ work: Workload) async {
        let space = Workspace()
        space.showDemo()
        space.open(work, tab: .logs)
        let logs = space.logs
        logs.history = true
        logs.scope = "Pod"
        precondition(logs.needsHistoryPod)
        logs.search(work, space: space)
        precondition(logs.submitted == nil && !logs.searching && logs.notice.isEmpty)
        logs.choosePod(work.pods[0])
        precondition(!logs.needsHistoryPod)
        logs.find = "Invoice"
        logs.search(work, space: space)
        await logs.filtering?.value
        logs.next = "old-cursor"
        precondition(!logs.visible.isEmpty && logs.submitted != nil && logs.hasMatches)
        logs.history = false
        logs.choosePod(work.pods[1])
        logs.history = true
        logs.search(work, space: space, older: true)
        precondition(logs.results.isEmpty && logs.submitted == nil && logs.next.isEmpty)
        logs.search(work, space: space)
        await logs.filtering?.value
        precondition(logs.visible.allSatisfy { $0.pod == logs.pod })
        space.switchPage(.pods)
        space.open(work, tab: .logs, pod: work.pods[0], container: "api")
        precondition(logs.results.isEmpty && logs.visible.isEmpty && logs.submitted == nil && !logs.hasMatches)
        logs.previous = true
        space.switchPage(.pods)
        space.open(work, tab: .logs, pod: work.pods[0], container: "api")
        precondition(!logs.previous && !logs.history)
        logs.history = true
        logs.find = "Invoice"
        logs.filter = "Invoice"
        logs.search(work, space: space)
        await logs.filtering?.value
        precondition(!logs.visible.isEmpty && logs.hasMatches)
        space.switchPage(.pods)
        space.open(work, tab: .logs, pod: work.pods[0], container: "api")
        precondition(
            !logs.history && logs.filter.isEmpty && logs.find.isEmpty && !logs.hasMatches && logs.visible.isEmpty)
        logs.container = "missing"
        precondition(logs.submitted == nil && logs.sourceProblem(work, covered: true) != nil)
        logs.choosePod(Demo.workloads[1].pods[0])
        precondition(logs.sourceProblem(work, covered: false)?.contains("ownership") == true)
        precondition(logs.sourceProblem(work, covered: true)?.contains("no longer") == true)
        print("PASS Live and Pod shortcuts invalidate History source, pagination and selection")
    }

    static func verifyRecoveredPod() async {
        let space = Workspace()
        space.showDemo()
        let catalog = space.workloads.first { $0.name == "catalog" }!
        let recovered = catalog.pods.first { $0.restarts > 0 }!
        let container = recovered.containers[0]
        precondition(catalog.state == .complete && catalog.restarts == 2)
        precondition(recovered.ready && recovered.reason == "Ready" && recovered.restarts == 2)
        precondition(container.ready && container.state == "Running" && container.exit == "OOMKilled (137)")
        space.open(catalog, tab: .logs, pod: recovered, container: container.name)
        let sample = space.logs
        sample.previous = true
        sample.sync(catalog, space: space)
        await sample.filtering?.value
        precondition(sample.visible.count == 1 && sample.visible[0].pod == recovered.name)
        precondition(sample.visible[0].message.contains("memory"))
        sample.previous = false
        sample.sync(catalog, space: space)
        await sample.filtering?.value
        precondition(
            !sample.visible.isEmpty
                && sample.visible.allSatisfy {
                    $0.pod == recovered.name && !$0.message.contains("memory")
                })
        space.back()
        print("PASS Ready Pod retains prior OOM exit and separates previous logs")
    }

    static func verifyLiveIdentity() async {
        let space = Workspace()
        space.showDemo()
        let logs = space.logs
        let busy = Demo.logWorkload(count: 12)
        logs.sync(busy, space: space)
        await logs.filtering?.value
        precondition(logs.limited && logs.included.count == 8 && logs.streamCount == 12)
        precondition(Set(logs.visible.map(\.pod)) == Set(logs.included.map(\.pod)))
        logs.choosePod(busy.pods[0], container: "api")
        logs.previous = true
        logs.sync(busy, space: space)
        await logs.filtering?.value
        let previousInbox = logs.inbox
        let restarted = Demo.logWorkload(count: 12, restarts: 1)
        logs.sync(restarted, space: space)
        precondition(logs.visible.isEmpty && logs.inbox !== previousInbox)
        await logs.filtering?.value
        let replacement = Demo.logWorkload(count: 12, generation: 2)
        logs.sync(replacement, space: space)
        await logs.filtering?.value
        precondition(
            logs.included.isEmpty && logs.visible.isEmpty && logs.sourceProblem(replacement, covered: true) != nil)
        logs.choosePod(replacement.pods[0])
        logs.sync(replacement, space: space)
        precondition(logs.included.first?.uid == replacement.pods[0].id && !logs.previous)
        print("PASS live source cap, previous-instance restart and same-name Pod replacement")
    }

    private static func verifyStatefulSets() async throws {
        let space = Workspace()
        space.showDemo()
        let ledger = space.workloads.first { $0.name == "ledger" }!
        let archive = space.workloads.first { $0.name == "archive" }!
        precondition(ledger.kind == .statefulSet && ledger.pods.last?.name == "ledger-2")
        precondition(ledger.pods.last?.claims == ["data-ledger-2"] && ledger.needsAttention)
        space.kindFilter = .statefulSet
        precondition(space.scopedWorkloads.count == 3 && space.selectedWorkload == nil && !space.commands.canShowLogs)
        precondition(space.summary.attention == "1" && space.summary.replicas == "5 of 6")
        space.status = Rollout.partitioned.rawValue
        precondition(space.filteredWorkloads.map(\.name) == ["cache"])
        space.status = "All rollouts"
        space.filter = "led"
        space.open(ledger)
        space.back()
        precondition(space.selected == ledger.id && space.filteredWorkloads.map(\.id) == [ledger.id])
        space.clearFilters()
        space.open(archive, tab: .logs)
        let history = space.logs
        history.search(archive, space: space)
        await history.filtering?.value
        precondition(history.submitted?.filter.contains("archive-") == true && history.visible.first?.pod == "archive-0")
        space.open(ledger, tab: .logs)
        let logs = space.logs
        logs.sync(ledger, space: space)
        logs.filter = "timeout"
        logs.pause()
        let raw: JSON = .object(["metadata": .object([
            "name": .string("ledger-2"), "uid": .string("replacement"), "namespace": .string("orders"),
            "ownerReferences": .array([.object(["controller": .bool(true), "uid": .string(ledger.raw.uid)])])
        ]), "spec": .object(["containers": .array([.object(["name": .string("api")])])])])
        let updated = Workload.join([], [], [raw], statefulSets: [ledger.raw])[0]
        logs.sync(Workload.join([], [], [], statefulSets: [ledger.raw])[0], space: space)
        precondition(logs.included.isEmpty && !logs.replacementNotice.isEmpty)
        logs.sync(updated, space: space)
        precondition(logs.included.first?.uid == "replacement" && logs.filter == "timeout" && logs.tail == .paused)
        var late = LogBuffer()
        late.append(.live("timeout", pod: "ledger-2", container: "api", sourceUID: ledger.pods.last!.id))
        let count = logs.live.rows.count
        logs.receive(late)
        precondition(logs.live.rows.count == count)
        logs.choosePod(ledger.pods.last, container: "api")
        logs.previous = true
        logs.sync(ledger, space: space)
        logs.sync(updated, space: space)
        precondition(!logs.previous && logs.included.isEmpty && logs.replacement(in: updated)?.id == "replacement")
        logs.followReplacement(in: updated)
        precondition(logs.container == "api" && logs.podID == "replacement" && !logs.previous)
        logs.choosePod(ledger.pods.last, container: "old-init")
        precondition(logs.sourceProblem(updated, covered: true)?.contains("old-init") == true)
        logs.followReplacement(in: updated)
        precondition(logs.container == "old-init" && logs.podID == ledger.pods.last?.id)
        logs.stop()
        print("PASS StatefulSet filters, historical ordinal, replacement identity and paused stream")

        let feed = Workspace()
        feed.api = try API(server: URL(string: "https://example.invalid")!, mock: { _ in
            throw Issue("No network in tests")
        })
        let dep = space.workloads[0]
        let sameName = try JSON.parse(Data(ledger.raw.pretty.replacingOccurrences(of: "ledger", with: dep.name).utf8))
        func publish(_ kind: String, _ records: [JSON], denied: Bool = false) {
            var state = CollectionState(records, version: "2")
            if denied { state.stale = true; state.warning = "Permission denied" }
            feed.receive(state, feed: .init(namespace: "default", kind: kind), generation: feed.epoch)
        }
        let controller = try JSON.parse(Data(sameName.pretty.replacingOccurrences(of: "orders", with: "default").utf8))
        let deployment = try JSON.parse(Data(dep.raw.pretty.replacingOccurrences(of: "orders", with: "default").utf8))
        publish("statefulsets", [controller])
        publish("deployments", [], denied: true)
        publish("replicasets", [], denied: true)
        publish("pods", [])
        await feed.rebuilding?.value
        precondition(feed.workloads.count == 1 && feed.stale && feed.partial)
        let sync = feed.collections[.init(namespace: "default", kind: "statefulsets")]!.updated
        precondition(feed.lastSync == sync)
        let stateful = feed.workloads[0]
        feed.open(stateful)
        precondition(!feed.stale && feed.coverage(for: stateful) && !feed.commands.canScale && !feed.commands.canRestart)
        publish("deployments", [deployment])
        await feed.rebuilding?.value
        let live = feed.workloads.first { $0.kind == .deployment }!
        precondition(live.name == stateful.name && live.id != stateful.id)
        precondition(!feed.partial && feed.lastSync == sync)
        feed.open(live)
        precondition(feed.commands.canScale)
        feed.action = .scale
        feed.open(stateful)
        precondition(feed.action == nil && !feed.commands.canScale)
        publish("statefulsets", [], denied: true)
        await feed.rebuilding?.value
        feed.open(live)
        precondition(!feed.stale && feed.commands.canRestart)
        print("PASS isolated controller permissions and read-only routing with equal names")
    }

    private actor DelayedServer {
        private let work: Workload
        private let delayWrite: Bool
        private var checks = 0
        private(set) var writes = 0
        let waiting = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        init(_ work: Workload, delayWrite: Bool) {
            self.work = work
            self.delayWrite = delayWrite
        }
        func request(_ request: URLRequest) async -> JSON {
            if request.httpMethod == "POST" { return .object(["status": .object(["allowed": .bool(true)])]) }
            if request.httpMethod == "PATCH" { writes += 1 } else { checks += 1 }
            if delayWrite ? writes == 1 : checks == 2 {
                waiting.continuation.yield()
                for await _ in release.stream { break }
            }
            return work.raw
        }
    }

    static func verifyActionSession(_ context: Connection) async throws {
        for delayWrite in [false, true] {
            let space = Workspace()
            let target = Demo.workloads[0]
            let server = DelayedServer(target, delayWrite: delayWrite)
            let client = try API(server: URL(string: "https://example.invalid")!, mock: { await server.request($0) })
            space.api = client
            space.active = context
            space.collections[.init(namespace: target.namespace, kind: "deployments")] = CollectionState(
                [target.raw], version: "1")
            space.workloads = Demo.workloads
            space.open(target)
            space.action = .restart
            let review = try await Review.prepare(client, target, .restart)
            let submission = Task {
                await space.submit(review, api: client, count: nil, session: space.epoch, id: space.reviewID)
            }
            for await _ in server.waiting.stream { break }
            space.back()
            space.open(Demo.workloads[1])
            server.release.continuation.yield()
            await submission.value
            let writes = await server.writes
            precondition(writes == (delayWrite ? 1 : 0))
            precondition(space.outcome.isEmpty && space.page == .health && space.detailID == Demo.workloads[1].id)
        }
        let gke = Connection(
            name: "gke", namespace: "app", userName: "u", clusterID: "gke", cluster: .null,
            user: .object(["exec": .object(["command": .string("gke-gcloud-auth-plugin")])]),
            account: "reviewed@example.com")
        do {
            try await gke.verifyWriteIdentity { "changed@example.com" }
            throw CheckFailure.untrusted
        } catch is Issue {}
        print("PASS delayed action preflight, stale completion and changed Google account")
    }

    static func verifyGoogle() async throws {
        let space = Workspace()
        let session = try await Demo.googleSession()
        let discovery = Discovery(token: { try await session.token() }) { _ in
            .object([
                "name": .string("prod-eu"), "location": .string("europe-west1"),
                "controlPlaneEndpointsConfig": .object([
                    "dnsEndpointConfig": .object(["endpoint": .string("fixture.gke.goog")])
                ]),
            ])
        }
        let endpoint = try await discovery.resolve(
            .init(project: "aurora-prod", location: "europe-west1", name: "prod-eu"))
        // No API calls or Keychain writes. Use the same context shape as a discovered cluster.
        let native = NativeConnection(endpoint: endpoint, session: session)
        let context = Connection(
            name: "sample", namespace: "orders", userName: session.identity.email, clusterID: "sample", cluster: .null,
            user: .null, account: session.identity.email, native: native)
        let token = try await context.historyToken(Demo.binding)
        precondition(token == "fixture")
        var wrong = Demo.binding
        wrong.account = "other@example.com"
        do {
            _ = try await context.historyToken(wrong)
            throw CheckFailure.untrusted
        } catch is Issue {}
        space.googleSession = session
        space.active = context
        space.api = try API(server: endpoint.server, mock: { _ in throw CheckFailure.untrusted })
        space.workloads = Demo.workloads
        space.open(Demo.workloads[0], tab: .logs)
        precondition(space.binding == Demo.binding && space.logs.config == Demo.binding)
        space.action = .restart
        let previous = space.epoch
        let job = Task<Void, Never> { try? await Task.sleep(for: .seconds(10)) }
        space.jobs.append(job)
        space.suspend()
        precondition(job.isCancelled && space.action == nil && previous != space.epoch && space.detailID != nil)
        space.action = .scale
        let logJob = Task<Void, Never> { try? await Task.sleep(for: .seconds(10)) }
        space.logs.queryTask = logJob
        try await space.signOutGoogle(remove: {})
        precondition(
            logJob.isCancelled && space.api == nil && space.active == nil && space.detailID == nil
                && space.action == nil)
        do {
            _ = try await session.token()
            throw CheckFailure.untrusted
        } catch is Issue {}
        let other = try await Demo.googleSession()
        space.googleSession = other
        do {
            try space.useGoogle(session, endpoint: endpoint)
            throw CheckFailure.untrusted
        } catch is CancellationError {}
        space.showDemo()
        try await space.signOutGoogle(remove: {})
        precondition(space.demo && !space.workloads.isEmpty)
        print("PASS native Google history identity, background cancellation, sign-out and late discovery")
    }

    enum CheckFailure: Error { case untrusted }
}
