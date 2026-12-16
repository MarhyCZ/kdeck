import Foundation
import Testing

@testable import KdeckKit

func json(_ text: String) throws -> JSON { try JSON.parse(Data(text.utf8)) }
let deployment = """
    {"metadata":{"name":"pay","uid":"d","resourceVersion":"14","generation":2,"namespace":"orders"},
     "spec":{"replicas":3,"selector":{"matchLabels":{"app":"pay"}}},
     "status":{"observedGeneration":2,"replicas":3,"updatedReplicas":3,"availableReplicas":3,"readyReplicas":3}}
    """
func work(_ changes: (String, String)...) throws -> Workload {
    var raw = deployment
    for (old, new) in changes { raw = raw.replacingOccurrences(of: old, with: new) }
    return Workload.join([try json(raw)], [], [])[0]
}
@Test func namespaceOrdering() {
    let list = [
        "kube-system", "web", "openshift-app", "kube-public", "gmp-system", "gke-system", "my-kube-team", "default",
        "app",
    ]
    #expect(
        Namespaces.sorted(list) == [
            "app", "default", "my-kube-team", "web", "gke-system", "gmp-system", "kube-public", "kube-system",
            "openshift-app",
        ])
    #expect(Namespaces.sorted(list, search: "KUBE") == ["my-kube-team", "kube-public", "kube-system"])
    #expect(Namespaces.valid("default"))
    for name in ["", "orders/demo", "-test", "test-", "a.b", "..", "Production", String(repeating: "x", count: 64)] {
        #expect(!Namespaces.valid(name))
    }
}
@Test func rolloutStates() throws {
    #expect(try work().state == .complete)
    #expect(try work(("observedGeneration\":2", "observedGeneration\":1")).state == .updating)
    #expect(try work(("\"replicas\":3", "\"replicas\":0")).state == .zero)
    #expect(try work(("\"spec\":{", "\"spec\":{\"paused\":true,")).state == .paused)
    #expect(
        try work(("\"status\":{", "\"status\":{\"conditions\":[{\"type\":\"Progressing\",\"status\":\"False\"}],"))
            .state == .stalled)
    #expect(try work(("\"readyReplicas\":3", "\"readyReplicas\":2")).state == .updating)
}
@Test func ownership() throws {
    func child(_ uid: String, _ owner: String, ns: String = "orders") throws -> JSON {
        try json(
            #"{"metadata":{"uid":"\#(uid)","namespace":"\#(ns)","name":"pay-same-prefix","ownerReferences":[{"uid":"\#(owner)","controller":true}]}}"#
        )
    }
    let sets = try [child("a", "d"), child("b", "d"), child("c", "other")]
    let pods = try [child("one", "a"), child("two", "b"), child("three", "c"), child("other", "a", ns: "foreign")]
    let item = Workload.join([try json(deployment)], sets, pods)[0]
    #expect(Set(item.pods.map(\.id)) == ["one", "two"])
}
@Test func watchChanges() throws {
    var state = CollectionState([try json(deployment)], version: "14")
    try state.apply(json(#"{"type":"MODIFIED","object":{"metadata":{"uid":"d","resourceVersion":"16"}}}"#))
    #expect(state.rows.count == 1 && state.version == "16")
    try state.apply(json(#"{"type":"DELETED","object":{"metadata":{"uid":"d","resourceVersion":"17"}}}"#))
    #expect(state.rows.isEmpty)
    #expect(throws: Issue.self) { try state.apply(json(#"{"type":"ERROR","object":{"code":410}}"#)) }
}
@Test func usage() {
    #expect(Usage.quantity("250m") == 0.25)
    #expect(Usage.quantity("256Mi") == 268_435_456)
    #expect(Usage.quantity("25bad") == nil)
}
@Test func historyScope() throws {
    let binding = CloudBinding(account: "ops@example.org", project: "example", location: "eu", cluster: "one")
    let range = Date(timeIntervalSince1970: 60)
    #expect(throws: Issue.self) {
        try HistoryQuery(
            binding, namespace: "orders", labels: [:], phrase: "x", start: Date(timeIntervalSince1970: 0), end: range)
    }
    let query = try HistoryQuery(
        binding, namespace: "orders", labels: ["app": "pay"], phrase: "abc\" OR true\n",
        start: Date(timeIntervalSince1970: 0), end: range)
    #expect(query.filter.contains(#"labels."k8s-pod/app"="pay""#))
    #expect(query.filter.contains(#"textPayload:"abc\" OR true\n""#))
    #expect(query.filter.contains(#"resource.labels.namespace_name="orders""#))
    #expect(query.filter.contains(#"timestamp<"1970-01-01T00:01:00Z""#))
}
@Test func logPayloadsAndBounds() throws {
    let raw = #"{"message":"retry","status":500}"#
    let row = LogEntry.live("2026-12-15T12:23:34.120Z " + raw, pod: "pod", container: "c")
    #expect(row.message == "retry" && row.original == raw && row.clock == "12:23:34")
    let cloud = LogEntry(
        cloud: try json(
            #"{"resource":{"labels":{"pod_name":"gone","container_name":"app"}},"jsonPayload":{"message":"failure"},"severity":"ERROR"}"#
        ))
    #expect(cloud.pod == "gone" && cloud.message == "failure")
    var buffer = LogBuffer()
    for _ in 0..<25_010 { buffer.append(row) }
    #expect(buffer.rows.count == 20_000 && buffer.dropped == 5010)
    let large = LogEntry(timestamp: "", pod: "", container: "", message: String(repeating: "x", count: 1_048_576))
    for _ in 0..<20 { buffer.append(large) }
    #expect(buffer.bytes <= 32 * 1024 * 1024 && buffer.rows.count == 16)
}
@Test func untrustedEndpoint() {
    #expect(throws: Issue.self) { try API(server: URL(string: "http://example.test")!) }
    #expect(throws: Issue.self) { try API(server: URL(string: "https://example.test")!, ca: Data([0, 1])) }
}
@Test func replicaValidation() {
    for s in ["-1", "1.5", "", "2147483648", " 3", "3x"] { #expect(Review.replicas(s) == nil) }
    #expect(Review.replicas("0") == 0)
}

@Test func namespaceDraft() throws {
    let orders = try #require(NamespaceScope(["orders"]))
    var draft = NamespaceDraft(orders)
    draft.toggle("inventory")
    draft.toggle("kube-system")
    #expect(draft.scope?.targets == ["inventory", "orders", "kube-system"])
    #expect(draft.scope?.label == "3 namespaces")
    #expect(draft.scope?.contains("other") == false)
    #expect(orders.targets == ["orders"])
    draft.toggle("orders")
    #expect(draft.scope?.summary == "inventory, kube-system")
    draft.toggle("")
    #expect(draft.all && draft.names.isEmpty && draft.scope == .all)
    draft.toggle("billing")
    #expect(!draft.all && draft.scope?.label == "billing")
    draft.clear()
    #expect(draft.scope == nil)
    draft.toggle("bad/name")
    #expect(draft.scope == nil)
    draft.toggle("orders")
    draft.toggle("orders")
    #expect(draft.scope == nil)
}
@Test func namespacePreferencesAndPaths() throws {
    #expect(NamespaceScope(stored: "orders")?.targets == ["orders"])
    #expect(NamespaceScope(stored: "") == .all)
    #expect(NamespaceScope(stored: NamespaceScope.all.targets) == .all)
    #expect(NamespaceScope(stored: ["orders", ""]) == nil)
    #expect(NamespaceScope(stored: ["orders", "bad/name"]) == nil)
    #expect(NamespaceScope(stored: [String]()) == nil)
    #expect(NamespaceScope([""]) == nil)
    let pair = try #require(NamespaceScope(stored: ["orders", "inventory", "orders"]))
    #expect(NamespaceScope(stored: pair.targets) == pair)
    #expect(
        pair.targets.map { API.path("pods", $0) } == [
            "api/v1/namespaces/inventory/pods", "api/v1/namespaces/orders/pods",
        ])
    #expect(NamespaceScope.all.targets.map { API.path("pods", $0) } == ["api/v1/pods"])
}

@Test func largeNamespaceSelectionKeepsInteractiveConnections() async throws {
    let client = try API(server: URL(string: "https://example.invalid")!, token: { "test-only" }) { request in
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        #expect(request.url?.path == "/api/v1/namespaces/orders/pods")
        return .object(["items": .array([])])
    }
    #expect(client.monitoringClient(watchCount: 6) === client)
    let monitoring = client.monitoringClient(watchCount: 24)
    #expect(monitoring !== client)
    let page = try await monitoring.list(API.path("pods", "orders"))
    #expect(page.0.isEmpty)
}

@Test func kubernetesTimestampOrdering() {
    func key(_ time: String) -> Substring {
        LogEntry.live("2026-12-15T13:34:" + time + "Z message", pod: "a", container: "c").timeKey
    }
    #expect(key("17") < key("17.000000001"))
    #expect(key("17") == key("17.000"))
    #expect(key("17.000123") < key("17.1"))
    #expect(key("17.10000000") == key("17.1"))
    #expect(key("17.999999999") < key("18"))
}

@Test func resourceChartsUseCompleteOwnedPodSamples() throws {
    let pods = try ["web-b", "web-a", "starting", "invalid"].map { name in
        Pod(try json(#"{"metadata":{"name":"\#(name)"}}"#))
    }
    let rows = try json(
        """
        [
          {"metadata":{"name":"web-b"},"timestamp":"2026-01-03T11:50:00Z",
           "containers":[{"usage":{"cpu":"80m","memory":"32Mi"}},{"usage":{"cpu":"20m","memory":"8Mi"}}]},
          {"metadata":{"name":"web-a"},"timestamp":"2026-01-03T11:49:00Z",
           "containers":[{"usage":{"cpu":"250000000n","memory":"1024Ki"}}]},
          {"metadata":{"name":"foreign"},"containers":[{"usage":{"cpu":"9","memory":"2Gi"}}]},
          {"metadata":{"name":"starting"},"containers":[{"usage":{"cpu":"5m","memory":"1Mi"}},{"usage":{}}]},
          {"metadata":{"name":"invalid"},"containers":[{"usage":{"cpu":"NaN","memory":"1Ki"}}]}
        ]
        """
    ).list
    let usage = Usage(rows + rows, pods: pods)
    #expect(usage.samples.map(\.id) == ["web-a", "web-b"])
    let last = try #require(usage.samples.last)
    #expect(last.bytes == 40 * 1_048_576)
    #expect(abs(usage.cores - 0.35) < 0.00001)
    #expect(usage.bytes == 41 * 1_048_576)
    #expect(usage.time == "2026-01-03T11:50:00Z")
    #expect(Usage([], pods: pods).count == 0)
}
