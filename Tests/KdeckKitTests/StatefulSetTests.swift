import Foundation
import Testing

@testable import KdeckKit

private let cloud = CloudBinding(account: "test@example.com", project: "orders", location: "europe", cluster: "demo")
private let created = Date(timeIntervalSince1970: 1_800_000_000)
private let start = created.addingTimeInterval(-3600)
private let end = created.addingTimeInterval(3600)

private func ledger(
    strategy: String = "RollingUpdate", partition: Int = 0, desired: Int = 3, ready: Int = 3,
    updated: Int = 3, generation: Int = 2, pods: [JSON] = []
) throws -> Workload {
    let record = try json(
        """
        {"kind":"StatefulSet","metadata":{"uid":"s","namespace":"orders","name":"pay.db","generation":2,
        "creationTimestamp":"\(created.ISO8601Format())"},
        "spec":{"ordinals":{"start":8},"replicas":\(desired),"serviceName":"pay-internal",
        "updateStrategy":{"type":"\(strategy)","rollingUpdate":{"partition":\(partition)}}},
        "status":{"observedGeneration":\(generation),"replicas":\(desired),"readyReplicas":\(ready),
        "updatedReplicas":\(updated),"currentRevision":"\(updated == desired ? "new" : "old")","updateRevision":"new"}}
        """)
    return Workload.join([], [], pods, statefulSets: [record])[0]
}

private func replica(
    _ number: Int, _ revision: String, owner: String = "s", namespace: String = "orders"
) throws -> JSON {
    try json(
        """
        {"metadata":{"uid":"pod-\(number)","name":"pay.db-\(number)","namespace":"\(namespace)",
        "labels":{"controller-revision-hash":"\(revision)"},"ownerReferences":[{"controller":true,"uid":"\(owner)"}]},
        "spec":{"volumes":[{"persistentVolumeClaim":{"claimName":"data-\(number)"}}]},
        "status":{"conditions":[{"type":"Ready","status":"True"}]}}
        """)
}

@Test func statefulRoutingAndOwnership() throws {
    #expect(API.path("statefulsets", "orders") == "apis/apps/v1/namespaces/orders/statefulsets")
    #expect(API.path("controllerrevisions", "") == "apis/apps/v1/controllerrevisions")
    let sts = try ledger(pods: [
        replica(10, "new"), replica(9, "old"), replica(8, "old", owner: "other"),
        replica(11, "old", namespace: "web"),
    ])
    let dep = try work(("\"pay\"", "\"pay.db\""))
    let mixed = Workload.join([dep.raw], [], [], statefulSets: [sts.raw])
    #expect(mixed.count == 2 && mixed[0].name == mixed[1].name && mixed[0].id != mixed[1].id)
    #expect(sts.pods.map(\.name) == ["pay.db-9", "pay.db-10"])
    #expect(sts.pods.first?.claims == ["data-9"])
    #expect(sts.missingReplicas == "Missing Pods · pay.db-8")
    #expect(sts.matchingPods(revision: "new").map(\.name) == ["pay.db-10"])
    let events = try ["s", "d", "pod-10", "pod-8"].map { id in
        try json(#"{"metadata":{"uid":"ev-\#(id)"},"involvedObject":{"uid":"\#(id)"}}"#)
    }
    #expect(Set(WorkloadEvent.recent(events, for: sts).map(\.id)) == ["ev-s", "ev-pod-10"])
}

@Test func statefulRejectsEveryWriteBeforeNetwork() async throws {
    let sts = try ledger()
    let api = try API(
        server: URL(string: "https://fixture.invalid")!,
        mock: { _ in
            Testing.Issue.record("Read-only review sent a request")
            return .null
        })
    #expect(!sts.restartable)
    for change in [Change.restart, .scale] {
        await #expect(throws: KdeckKit.Issue.self) { _ = try await Review.prepare(api, sts, change) }
    }
}

@Test func statefulRolloutStrategies() throws {
    #expect(try ledger().state == .complete)
    #expect(try ledger(generation: 1).state == .updating)
    #expect(try ledger(ready: 2).state == .updating)
    #expect(try ledger(updated: 2).state == .updating)
    #expect(try ledger(strategy: "OnDelete", updated: 1).state == .onDelete)
    #expect(try ledger(strategy: "FutureStrategy").state == .unknown)
    #expect(try ledger(desired: 0, ready: 0, updated: 0).state == .zero)
    #expect(try ledger(desired: 0, ready: 0, updated: 0, pods: [replica(8, "old")]).state == .updating)
    let staged = try ledger(partition: 2, updated: 1, pods: [replica(10, "new"), replica(9, "old"), replica(8, "old")])
    #expect(staged.state == .partitioned && !staged.needsAttention && staged.missingReplicas == nil)
    #expect(try ledger(partition: 2, updated: 1, pods: [replica(10, "old")]).state == .updating)
}

@Test func retainedStatefulRevisionsRequireOwnership() throws {
    let sts = try ledger(updated: 1, pods: [replica(8, "old"), replica(10, "new")])
    let records = try ["s", "elsewhere"].map { id in
        try json(
            """
            {"metadata":{"name":"rev-\(id)","namespace":"orders","ownerReferences":[{"controller":true,"uid":"\(id)"}]},
            "revision":4,"data":{"spec":{"template":{"spec":{"containers":[{"image":"old:v1"}]}}}}}
            """)
    }
    let history = sts.statefulRevisions(records)
    #expect(history.map(\.id) == ["new", "old", "rev-s"])
    #expect(history.last?.number == 4 && history.last?.images == "old:v1")
    #expect(sts.statefulRevisions([]).map(\.id) == ["new", "old"])
}

private func historySet() throws -> Workload {
    try ledger(desired: 0, ready: 0, updated: 0, pods: [replica(3, "other", owner: "other")])
}

@Test func retainedOrdinalLogsAtZero() async throws {
    let scope = try #require(StatefulHistoryScope(try historySet()))
    let query = try HistoryQuery(
        cloud, namespace: "orders", labels: [:], phrase: "timeout", start: start, end: end, stateful: scope)
    #expect(query.start == created)
    #expect(query.filter.contains(#"pod_name =~ "^pay\\.db-(0|[1-9][0-9]*)$""#))
    let (page, next) = try await query.page(token: "older", accessToken: "fixture") { req in
        let sent = try JSON.parse(try #require(req.httpBody))
        #expect(sent.pageToken.text == "older" && sent.filter.text == query.filter)
        let rows = ["pay.db-12", "pay.db-3", "pay.db-canary-2", "payXdb-2", "pay.db-2", "pay.db-4"].map { pod in
            """
            {"timestamp":"\((pod == "pay.db-2" ? start : created).ISO8601Format())","resource":{"type":"k8s_container",
            "labels":{"cluster_name":"demo","project_id":"orders","location":"europe",
            "namespace_name":"\(pod == "pay.db-4" ? "other" : "orders")","pod_name":"\(pod)"}}}
            """
        }
        return try json("{\"entries\":[" + rows.joined(separator: ",") + "],\"nextPageToken\":\"more\"}")
    }
    #expect(page.map(\.pod) == ["pay.db-12"] && next == "more")
    for pod in ["pay.db-3", "pay.db-1a", "pay.db-01", "pay.db-2-extra", "pay-db-2"] {
        #expect(throws: KdeckKit.Issue.self) {
            _ = try HistoryQuery(
                cloud, namespace: "orders", labels: [:], pod: pod, phrase: "", start: start, end: end, stateful: scope)
        }
    }
}

@Test func statefulMonitoringFiltersOrdinalsAndLifetime() async throws {
    let set = try historySet()
    let query = try MetricsQuery(target: MetricsTarget(set), start: start, end: end)
    let provider = CloudMonitoring(
        binding: cloud, token: { "fixture" },
        transport: { request in
            let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filter = items.first { $0.name == "filter" }?.value ?? ""
            #expect(filter.contains("starts_with(\"pay.db-\")") && filter.contains("namespace_name = \"orders\""))
            #expect(items.first { $0.name == "interval.startTime" }?.value == created.ISO8601Format())
            let rows = ["pay.db-12", "pay.db-3", "pay.db-canary-2", "pay.db-4"].map { pod in
                """
                {"resource":{"labels":{"namespace_name":"\(pod == "pay.db-4" ? "other" : "orders")","pod_name":"\(pod)"}},
                "points":[{"interval":{"endTime":"\(start.ISO8601Format())"},"value":{"doubleValue":8}},
                {"interval":{"endTime":"\(end.ISO8601Format())"},"value":{"doubleValue":1}}]}
                """
            }
            return try json("{\"timeSeries\":[" + rows.joined(separator: ",") + "]}")
        })
    let result = try await provider.history(query)
    #expect(Array(result.sources.keys) == ["pay.db-12"])
    #expect(result.totals[.cpu] == [end: 1] && result.totals[.memory] == [end: 1])
}

@Test func statefulSummaryCountsControllersOnceAndFlagsIncompleteCoverage() throws {
    let unhealthy = try [8, 9].map { number in
        let pod = try replica(number, "new")
        return try json(pod.pretty.replacingOccurrences(of: "True", with: "False"))
    }
    let set = try ledger(ready: 1, pods: unhealthy + [replica(10, "new")])
    let complete = WorkloadSummary([set], fresh: true, podsAvailable: true)
    #expect(complete.workloads == "1" && complete.replicas == "1 of 3")
    #expect(complete.attention == "1" && complete.unready == "2")
    let stale = WorkloadSummary([set], fresh: false, podsAvailable: true)
    #expect(stale.workloads == "1 visible" && stale.replicas == "—" && stale.unready == "—")
    let partial = WorkloadSummary([try ledger()], fresh: true, podsAvailable: false)
    #expect(partial.replicas == "3 of 3" && partial.attention == "—" && partial.unready == "—")
}

@Test func currentUsageExcludesSamplesFromEarlierPodWithSameName() throws {
    let pod = Pod(
        try json(
            """
            {"metadata":{"uid":"replacement","name":"pay.db-8","creationTimestamp":"\(created.ISO8601Format())"}}
            """))
    func reading(_ time: Date) throws -> JSON {
        try json(
            """
            {"metadata":{"name":"pay.db-8"},"timestamp":"\(time.ISO8601Format())",
            "containers":[{"usage":{"cpu":"1","memory":"32Mi"}}]}
            """)
    }
    let previous = try reading(start)
    #expect(Usage([previous], pods: [pod]).count == 0)
    let current = Usage([previous, try reading(end)], pods: [pod])
    #expect(current.count == 1 && current.time == end.ISO8601Format())
}

@Test func laggingControllerCannotOverrideObservedReadiness() throws {
    let source = try replica(9, "new")
    let unready = try json(source.pretty.replacingOccurrences(of: "True", with: "False"))
    let terminating = try json(
        """
        {"metadata":{"uid":"p","name":"pay.db-10","namespace":"orders","deletionTimestamp":"now",
        "ownerReferences":[{"controller":true,"uid":"s"}]},"status":{"conditions":[{"type":"Ready","status":"True"}]}}
        """)
    let rolling = try ledger(pods: [unready, terminating])
    #expect(rolling.state == .updating && rolling.needsAttention && rolling.unready == 1)
    #expect(rolling.missingReplicas == "Missing Pods · pay.db-8")
    #expect(rolling.reason.contains("pay.db-9"))
    #expect(!rolling.readinessConfirmed)
    #expect(!WorkloadSummary([rolling], fresh: true, podsAvailable: true).allReady)
    let draining = try ledger(partition: 2, pods: [terminating])
    #expect(draining.state == .updating && draining.unready == 0)
    #expect(draining.reason.contains("Terminating"))
    #expect(!draining.readinessConfirmed)
    #expect(!WorkloadSummary([draining], fresh: true, podsAvailable: true).allReady)
    #expect(try ledger(strategy: "OnDelete", pods: [unready]).state == .updating)
}

@Test func usageKeepsOrdinalOrderAndReplacementDropsOldEvents() throws {
    let initial = try ledger(pods: [replica(9, "new"), replica(10, "new")])
    let metrics = try [10, 9].map { n in
        try json(
            """
            {"metadata":{"name":"pay.db-\(n)"},"containers":[{"usage":{"cpu":"1","memory":"32Mi"}}]}
            """)
    }
    #expect(Usage(metrics, pods: initial.pods).samples.map(\.id) == initial.pods.map(\.name))
    let changed = try replica(9, "new").pretty.replacingOccurrences(of: "pod-9", with: "replacement")
    let updated = try ledger(pods: [json(changed), replica(10, "new")])
    #expect(initial.eventUIDs != updated.eventUIDs)
    let old = try json(#"{"metadata":{"uid":"ev"},"involvedObject":{"uid":"pod-9","name":"pay.db-9"}}"#)
    #expect(WorkloadEvent.recent([old], for: initial).count == 1)
    #expect(WorkloadEvent.recent([old], for: updated).isEmpty)
}

@Test func aggregateReadinessRequiresEachControllerToBeReady() throws {
    let pods = try [8, 9, 10].map { try replica($0, "new") }
    let healthy = try ledger(pods: pods)
    #expect(WorkloadSummary([healthy], fresh: true, podsAvailable: true).allReady)
    #expect(!WorkloadSummary([healthy], fresh: true, podsAvailable: false).allReady)
    let mixed = try WorkloadSummary(
        [ledger(ready: 2, pods: pods), ledger(ready: 4, pods: pods)], fresh: true, podsAvailable: true)
    #expect(mixed.replicas == "6 of 6" && !mixed.allReady)
}
