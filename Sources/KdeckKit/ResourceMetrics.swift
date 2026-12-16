import Foundation

public struct NodeResource: Identifiable, Sendable {
    public let id, pool, status: String
    public let capacityCPU, capacityMemory, cpu, memory: Double?
    public let sample: Date?

    public init(node: JSON, metrics: JSON) {
        id = node.title.or(metrics.title)
        let labels = node.metadata.labels
        pool = labels["cloud.google.com/gke-nodepool"].text
            .or(labels["eks.amazonaws.com/nodegroup"].text).or(labels["kubernetes.azure.com/agentpool"].text)
        let ready = node.status.conditions.list.first { $0.type.text == "Ready" }?.status.text
        status = ready == "True" ? "Ready" : ready == "False" ? "Not ready" : "Unknown"
        func positive(_ text: String, allowZero: Bool = false) -> Double? {
            guard let n = Usage.quantity(text), n.isFinite, n > 0 || (allowZero && n == 0) else { return nil }
            return n
        }
        capacityCPU = positive(node.status.capacity.cpu.text)
        capacityMemory = positive(node.status.capacity.memory.text)
        sample = metricDate(metrics.timestamp.text)
        cpu = sample == nil ? nil : positive(metrics.usage.cpu.text, allowZero: true)
        memory = sample == nil ? nil : positive(metrics.usage.memory.text, allowZero: true)
    }
}

func metricDate(_ text: String) -> Date? {
    (try? Date(text, strategy: .iso8601))
        ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
}

public struct NodeSnapshot: Sendable {
    public let nodes: [NodeResource]
    public let warnings: [String]
    public let fetched: Date
    public init(inventory: [JSON], metrics: [JSON], warnings: [String] = []) {
        let samples = Dictionary(
            metrics.filter { !$0.title.isEmpty }.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
        let records = Dictionary(
            inventory.filter { !$0.title.isEmpty }.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
        let names = records.isEmpty ? samples.keys.sorted() : records.keys.sorted()
        nodes = names.map { NodeResource(node: records[$0] ?? .null, metrics: samples[$0] ?? .null) }
        self.warnings = warnings
        fetched = .now
    }

    public static func read(from api: API) async throws -> Self {
        @Sendable func fetch(_ path: String, _ label: String) async -> ([JSON], String?) {
            do { return (try await api.list(path).0, nil) } catch {
                return ([], label + " · " + error.localizedDescription)
            }
        }
        async let inventory = fetch(API.path("nodes", ""), "Node inventory")
        async let usage = fetch("apis/metrics.k8s.io/v1beta1/nodes", "Node metrics")
        let (records, samples) = await (inventory, usage)
        try Task.checkCancellation()
        return Self(inventory: records.0, metrics: samples.0, warnings: [records.1, samples.1].compactMap { $0 })
    }
}

/// Provider-independent units are CPU cores and bytes. A missing bucket is never zero.
public enum ResourceSeries: String, Sendable, CaseIterable {
    case cpu, memory, cpuRequest, memoryRequest, cpuLimit, memoryLimit
}

public enum MetricsTarget: Hashable, Sendable {
    case nodes
    case statefulSet(StatefulHistoryScope)
    case deployment(namespace: String, name: String, uid: String, revisions: [Revision])

    public struct Revision: Hashable, Sendable {
        public let name, number: String
        public let created: Date?
        // The API server trims long generateName prefixes before adding its suffix.
        // Where the revision hash may be lost, only trust observed owner references.
        let longNamePods: [String: Date]
        var podPrefix: String { String((name + "-").prefix(58)) }

        init(name: String, number: String, created: Date?, longNamePods: [String: Date] = [:]) {
            self.name = name
            self.number = number
            self.created = created
            self.longNamePods = longNamePods
        }

        func accepts(_ pod: String) -> Bool {
            if name.count >= 58 { return longNamePods[pod] != nil }
            let prefix = name + "-"
            guard pod.hasPrefix(prefix) else { return false }
            let suffix = pod.dropFirst(prefix.count)
            return suffix.count == 5 && suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }
    public init(_ work: Workload) {
        if let scope = StatefulHistoryScope(work) {
            self = .statefulSet(scope)
            return
        }
        self = .deployment(
            namespace: work.namespace, name: work.name, uid: work.raw.uid,
            revisions: work.sets.map { set in
                var observed = [String: Date]()
                if set.title.count >= 58 {
                    for pod in work.pods where pod.owner == set.uid {
                        observed[pod.name] = metricDate(pod.created) ?? .distantPast
                    }
                }
                return Revision(
                    name: set.title, number: set.revision,
                    created: metricDate(set.metadata.creationTimestamp.text), longNamePods: observed)
            })
    }
    public var revisions: [Revision] {
        if case .deployment(_, _, _, let revisions) = self { return revisions }
        return []
    }
}

public struct MetricsQuery: Hashable, Sendable {
    public let target: MetricsTarget
    public let start, end: Date
    public let step: Int
    public init(target: MetricsTarget, start: Date, end: Date) throws {
        let duration = end.timeIntervalSince(start)
        guard duration >= 60, duration <= 30 * 86400 else {
            throw Issue("Choose a period between one minute and 30 days.")
        }
        self.target = target
        self.start = start
        self.end = end
        // At most 360 buckets, aligned on whole minutes.
        step = max(1, Int(ceil(duration / 21600))) * 60
    }
}

public struct MetricsHistory: Sendable {
    public typealias Buckets = [Date: Double]
    public typealias Series = [ResourceSeries: Buckets]
    public let query: MetricsQuery
    public let sources: [String: Series]
    public let totals: Series
    public let reporting: [ResourceSeries: [Date: Int]]
    public let warnings: [String]
    public init(query: MetricsQuery, sources: [String: Series], warnings: [String] = []) {
        self.query = query
        self.sources = sources
        self.warnings = warnings
        var totals = Series()
        var reporting = [ResourceSeries: [Date: Int]]()
        for series in sources.values {
            for (kind, values) in series {
                for (time, value) in values {
                    totals[kind, default: [:]][time, default: 0] += value
                    reporting[kind, default: [:]][time, default: 0] += 1
                }
            }
        }
        self.totals = totals
        self.reporting = reporting
    }
}

public protocol MetricsHistoryProvider: Sendable {
    func history(_ query: MetricsQuery) async throws -> MetricsHistory
}
