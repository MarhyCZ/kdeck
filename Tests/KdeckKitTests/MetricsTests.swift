import Foundation
import Testing

@testable import KdeckKit

private let binding = CloudBinding(
    account: "a@example.com", project: "example-project", location: "us-west1", cluster: "cluster-a")
private let finish = Date(timeIntervalSince1970: 1_800_000_000)
private func query(_ target: MetricsTarget = .nodes) throws -> MetricsQuery {
    try MetricsQuery(target: target, start: finish.addingTimeInterval(-3600), end: finish)
}

@Test func nodeSnapshotUsesIndependentClusterWideReads() async throws {
    let api = try API(
        server: URL(string: "https://fixture.invalid")!,
        mock: { request in
            let path = request.url?.path
            if path == "/api/v1/nodes" {
                return try json(
                    #"{"items":[{"metadata":{"name":"n1","labels":{"cloud.google.com/gke-nodepool":"pool-a"}},"status":{"capacity":{"cpu":"4000m","memory":"8Gi"},"conditions":[{"type":"Ready","status":"True"}]}},{"metadata":{"name":"n2"}}]}"#
                )
            }
            #expect(path == "/apis/metrics.k8s.io/v1beta1/nodes")
            return try json(
                #"{"items":[{"metadata":{"name":"n1"},"timestamp":"2026-04-04T20:00:00.123456Z","usage":{"cpu":"300000000n","memory":"256Mi"}},{"metadata":{"name":"old"},"usage":{"cpu":"2"}}]}"#
            )
        })
    let live = try await NodeSnapshot.read(from: api)
    #expect(live.nodes.map(\.id) == ["n1", "n2"])
    let first = try #require(live.nodes.first)
    #expect(first.pool == "pool-a" && first.status == "Ready")
    #expect(first.capacityCPU == 4 && first.capacityMemory == 8 * 1_073_741_824)
    #expect(abs((first.cpu ?? 0) - 0.3) < 0.00001)
    #expect(first.memory == 268_435_456)
    #expect(live.nodes.last?.cpu == nil)
}

@Test func missingNodeAccessKeepsMetrics() async throws {
    let api = try API(
        server: URL(string: "https://fixture.invalid")!,
        mock: { request in
            if request.url?.path == "/api/v1/nodes" { throw KdeckKit.Issue("Forbidden", code: 403) }
            return try json(
                #"{"items":[{"metadata":{"name":"n"},"timestamp":"2026-06-22T00:00:00Z","usage":{"cpu":"nan","memory":"0"}}]}"#
            )
        })
    let snapshot = try await NodeSnapshot.read(from: api)
    #expect(snapshot.warnings.count == 1)
    #expect(snapshot.nodes.first?.cpu == nil)
    #expect(snapshot.nodes.first?.memory == 0)
    #expect(snapshot.nodes.first?.capacityMemory == nil)
}

private func parameters(_ request: URLRequest) throws -> [String: String] {
    let url = try #require(request.url)
    #expect(url.host == "monitoring.googleapis.com")
    #expect(url.path == "/v3/projects/example-project/timeSeries")
    #expect(request.value(forHTTPHeaderField: "X-Goog-User-Project") == binding.project)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    let filter = try #require(values["filter"])
    for value in ["project_id = \"example-project\"", "location = \"us-west1\"", "cluster_name = \"cluster-a\""] {
        #expect(filter.contains(value))
    }
    #expect(values["aggregation.alignmentPeriod"] == "60s")
    #expect(values["aggregation.crossSeriesReducer"] == "REDUCE_SUM")
    #expect(
        values["aggregation.perSeriesAligner"] == (filter.contains("core_usage_time") ? "ALIGN_RATE" : "ALIGN_MEAN"))
    return values
}

@Test func monitoringPaginationAndGaps() async throws {
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { request in
            let args = try parameters(request)
            #expect(args["aggregation.groupByFields"] == "resource.label.node_name")
            let filter = args["filter"] ?? ""
            #expect(filter.contains("k8s_node") && !filter.contains("namespace"))
            let second = args["pageToken"] == "another-page"
            let name = second ? "n2" : "n1"
            let value = filter.contains("cpu/") ? #""doubleValue":1.5"# : #""int64Value":"2048""#
            return try json(
                """
                {"timeSeries":[{"resource":{"labels":{"node_name":"\(name)"}},"points":[
                  {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{\(value)}},
                  {"interval":{"endTime":"\(finish.addingTimeInterval(-180).ISO8601Format())"},"value":{"doubleValue":0}}]}],
                "nextPageToken":"\(second ? "" : "another-page")"}
                """)
        })
    let history = try await provider.history(query())
    #expect(history.sources.count == 2)
    #expect(history.reporting[.cpu]?[finish] == 2)
    #expect(history.totals[.cpu]?[finish] == 3)
    #expect(history.totals[.memory]?[finish] == 4096)
    #expect(history.totals[.memory]?[finish.addingTimeInterval(-60)] == nil)
    #expect(history.totals[.cpu]?[finish.addingTimeInterval(-180)] == 0)
}

@Test func monitoringUsesRetainedReplicaSetsEvenAtZeroReplicas() async throws {
    let deployment = try json(#"{"metadata":{"uid":"d","name":"orders","namespace":"prod"},"spec":{"replicas":0}}"#)
    let rs = try json(
        #"{"metadata":{"uid":"rs","ownerReferences":[{"controller":true,"uid":"d"}],"namespace":"prod","name":"orders-9abc"}}"#
    )
    let work = try #require(Workload.join([deployment], [rs], []).first)
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { request in
            let args = try parameters(request)
            let filter = args["filter"] ?? ""
            #expect(filter.contains("namespace_name = \"prod\"") && filter.contains("starts_with(\"orders-9abc-\")"))
            #expect(args["aggregation.groupByFields"] == "resource.label.pod_name")
            let rows = ["orders-9abc-a5b9c", "orders-9abc-other-aaaaa", "orders-blue-5a5a5"].map { name in
                """
                {"resource":{"labels":{"pod_name":"\(name)"}},"points":[
                  {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":2}}]}
                """
            }
            return try json("{\"timeSeries\":[" + rows.joined(separator: ",") + "]}")
        })
    let history = try await provider.history(query(MetricsTarget(work)))
    #expect(history.sources.keys.sorted() == ["orders-9abc-a5b9c"])
    #expect(history.totals.count == 6)
    #expect(history.totals[.cpuRequest]?[finish] == 2)
    #expect(history.totals[.memoryLimit]?[finish] == 2)
    #expect(history.warnings.isEmpty)
}

@Test func invalidMetricsScopeAndTimeFailBeforeAuthentication() async throws {
    let provider = CloudMonitoring(
        binding: binding,
        token: {
            Testing.Issue.record("Unexpected token request")
            return ""
        })
    await #expect(throws: KdeckKit.Issue.self) {
        try await provider.history(query(.deployment(namespace: "prod", name: "app", uid: "1", revisions: [])))
    }
    #expect(throws: KdeckKit.Issue.self) { try MetricsQuery(target: .nodes, start: finish, end: finish) }
    #expect(throws: KdeckKit.Issue.self) {
        try MetricsQuery(target: .nodes, start: finish.addingTimeInterval(-31 * 86400), end: finish)
    }
    let long = try MetricsQuery(target: .nodes, start: finish.addingTimeInterval(-30 * 86400), end: finish)
    #expect(long.step == 7200)
}

@Test func monitoringHandlesDenialAndInterruptedPaging() async throws {
    let denied = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { _ in
            throw KdeckKit.Issue("Forbidden", code: 403)
        })
    do {
        _ = try await denied.history(query())
        Testing.Issue.record("Expected monitoring access denial")
    } catch let error as KdeckKit.Issue {
        #expect(error.code == 403 && error.message.contains("Monitoring Viewer"))
    }
    let repeated = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { _ in
            .object(["nextPageToken": .string("again")])
        })
    await #expect(throws: KdeckKit.Issue.self) { try await repeated.history(query()) }
}

@Test func conflictingScopeAndMissingResourceDoNotInventUsage() async throws {
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { request in
            let args = try parameters(request)
            if args["filter"]?.contains("memory/") == true { throw KdeckKit.Issue("Memory unavailable") }
            return try json(
                """
                {"timeSeries":[
                  {"resource":{"labels":{"cluster_name":"wrong","node_name":"n1"}},"points":[
                  {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":99}}]},
                  {"resource":{"labels":{"cluster_name":"cluster-a","node_name":"n2"}},"points":[
                  {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":2}}]}]}
                """)
        })
    let history = try await provider.history(query())
    #expect(history.sources.keys.sorted() == ["n2"])
    #expect(history.totals[.cpu]?[finish] == 2)
    #expect(history.totals[.memory] == nil)
    #expect(history.warnings.count == 2)
}

@Test func cancelledMetricsQueryCannotPublishLateResponse() async throws {
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { _ in
            try? await Task.sleep(for: .milliseconds(50))
            return .object([:])
        })
    let job = Task { try await provider.history(query()) }
    try await Task.sleep(for: .milliseconds(5))
    job.cancel()
    await #expect(throws: CancellationError.self) { try await job.value }
}

@Test func rolloutHistoryUsesOneSelectorAndKeepsUsageWhenLimitsFail() async throws {
    let names = ["batch-9ff47bc9d", "batch-78695dc86"] + (0..<40).map { "batch-\($0)abc2345" }
    let target = MetricsTarget.deployment(
        namespace: "workers", name: "batch", uid: "current",
        revisions: names.enumerated().map { index, name in
            .init(name: name, number: "\(index)", created: finish.addingTimeInterval(index == 0 ? -90 : -7200))
        })
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { request in
            let args = try parameters(request)
            let filter = try #require(args["filter"])
            #expect(filter.contains("resource.labels.namespace_name = \"workers\""))
            #expect(filter.contains("resource.labels.pod_name = starts_with(\"batch-\")"))
            #expect(!filter.contains(" OR "))
            #expect(filter.utf8.count < 512)
            if filter.contains("limit_") { throw KdeckKit.Issue("Forbidden", code: 403) }
            let rows = [
                "batch-9ff47bc9d-vpm2z", "batch-78695dc86-g4j3w", "batch-ui-9ff47bc9d-vpm2z", "batch-old-4q4r6",
            ].map { name in
                """
                {"resource":{"labels":{"pod_name":"\(name)","namespace_name":"workers"}},"points":[
                {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":1.25}},
                {"interval":{"endTime":"\(finish.addingTimeInterval(-120).ISO8601Format())"},"value":{"doubleValue":4.5}}]}
                """
            }
            return try json("{\"timeSeries\":[" + rows.joined(separator: ",") + "]}")
        })
    let history = try await provider.history(query(target))
    #expect(history.sources.keys.sorted() == ["batch-78695dc86-g4j3w", "batch-9ff47bc9d-vpm2z"])
    #expect(history.totals[.cpu]?[finish] == 2.5)
    #expect(history.totals[.memory]?[finish.addingTimeInterval(-120)] == 4.5)
    #expect(history.totals[.cpuLimit] == nil)
    #expect(history.warnings.first?.contains("CPU limit") == true)
    #expect(history.warnings.first?.contains("memory limit") == true)
    #expect(history.warnings.count == 1)
}

@Test func shortenedPodNamesRequireOwnerAndSampleAfterCreation() async throws {
    let name = String(repeating: "batch-", count: 9) + "work"
    let pod = name + "k9ms7"
    let deployment = try json(
        """
        {"metadata":{"uid":"d","name":"\(name)","namespace":"prod"}}
        """)
    let rs = try json(
        """
        {"metadata":{"uid":"r","name":"\(name)-57dc92b84","namespace":"prod","ownerReferences":[{"controller":true,"uid":"d"}]}}
        """)
    let live = try json(
        """
        {"metadata":{"uid":"p","name":"\(pod)","namespace":"prod","creationTimestamp":"\(finish.addingTimeInterval(-90).ISO8601Format())","ownerReferences":[{"controller":true,"uid":"r"}]}}
        """)
    let work = try #require(Workload.join([deployment], [rs], [live]).first)
    let provider = CloudMonitoring(
        binding: binding, token: { "fixture" },
        transport: { request in
            let args = try parameters(request)
            #expect(args["filter"]?.contains("starts_with(\"\(name)\")") == true)
            return try json(
                """
                {"timeSeries":[
                {"resource":{"labels":{"pod_name":"\(pod)"}},"points":[
                {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":3}},
                {"interval":{"endTime":"\(finish.addingTimeInterval(-120).ISO8601Format())"},"value":{"doubleValue":9}}]},
                {"resource":{"labels":{"pod_name":"\(name)8792d"}},"points":[
                {"interval":{"endTime":"\(finish.ISO8601Format())"},"value":{"doubleValue":4}}]}]}
                """)
        })
    let history = try await provider.history(query(MetricsTarget(work)))
    #expect(history.sources.keys.sorted() == [pod])
    #expect(history.totals[.cpu] == [finish: 3])
    #expect(history.warnings.count == 1)
}
